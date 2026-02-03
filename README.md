# KEDA External Scaler Demo for Azure Container Apps

[![GitHub Repository](https://img.shields.io/badge/GitHub-simonjj%2Faca--custom--scaler-blue?logo=github)](https://github.com/simonjj/aca-custom-scaler)

This demo shows how to configure a working KEDA external gRPC scaler in Azure Container Apps.

## Background

When using KEDA's external scaler type in Azure Container Apps, there's a known hairpin routing issue when connecting via HTTPS (port 443). This demo shows the **working configuration** using internal ingress with plaintext HTTP/2 on port 80.

## Prerequisites

- Azure CLI installed and authenticated
- Bash or PowerShell terminal

## Quick Start

### 1. Create Resource Group and Deploy Infrastructure

```bash
# Create resource group
az group create --name gh1421-repro-2 --location swedencentral

# Deploy Bicep template
az deployment group create \
  --resource-group gh1421-repro-2 \
  --template-file main.bicep \
  --parameters metricValue=3
```

### 2. Build and Deploy the External Scaler

The Bicep template creates a placeholder container. You need to build the actual gRPC scaler from the `scaler/` directory:

```bash
# Get ACR name from deployment output
ACR_NAME=$(az deployment group show -g gh1421-repro-2 -n main --query properties.outputs.acrName.value -o tsv)

# Build the external scaler image from the scaler directory
az acr build --registry $ACR_NAME --image keda-external-scaler:v1 --file scaler/Dockerfile scaler/

# Update the external-scaler app with the built image
az containerapp update \
  --name external-scaler \
  --resource-group gh1421-repro-2 \
  --image ${ACR_NAME}.azurecr.io/keda-external-scaler:v1

# IMPORTANT: Trigger nginx-app revision update so KEDA re-evaluates the scaler
# This is needed because nginx-app was created before the scaler had the real image
az containerapp update \
  --name nginx-app \
  --resource-group gh1421-repro-2 \
  --set-env-vars SCALER_INIT=complete
```

### 3. Verify the Setup

Wait ~60 seconds for KEDA to poll the scaler, then verify:

```bash
# Check nginx-app replicas (should match METRIC_VALUE=3)
az containerapp replica list --name nginx-app --resource-group gh1421-repro-2 -o table

# Check scale configuration
az containerapp show --name nginx-app --resource-group gh1421-repro-2 \
  --query "properties.template.scale" -o json

# View system logs for scaling events
az containerapp logs show --name nginx-app --resource-group gh1421-repro-2 \
  --type system --tail 30
```

## Testing the Scaler

### Scale Up Test

```bash
# Change metric value to 5
az containerapp update --name external-scaler --resource-group gh1421-repro-2 \
  --set-env-vars METRIC_VALUE=5

# Wait 60 seconds for KEDA to poll, then check replicas
sleep 60
az containerapp replica list --name nginx-app --resource-group gh1421-repro-2 -o table
# Expected: 5 replicas
```

### Scale Down Test

```bash
# Change metric value to 1
az containerapp update --name external-scaler --resource-group gh1421-repro-2 \
  --set-env-vars METRIC_VALUE=1

# Wait for cooldown (default 300s) or check after ~90s for scaling activity
sleep 90
az containerapp replica list --name nginx-app --resource-group gh1421-repro-2 -o table
# Expected: Scaling down towards 1 replica
```

### Scale to Zero Test

```bash
# Change metric value to 0
az containerapp update --name external-scaler --resource-group gh1421-repro-2 \
  --set-env-vars METRIC_VALUE=0

# Wait for cooldown
sleep 120
az containerapp replica list --name nginx-app --resource-group gh1421-repro-2 -o table
# Expected: 0 replicas (scaled to zero)
```

## Key Configuration Points

### Why This Works

1. **Internal Ingress**: The external-scaler uses `external: false` (internal ingress)
2. **HTTP/2 Transport**: Set `transport: http2` for gRPC compatibility
3. **Allow Insecure**: Set `allowInsecure: true` to enable plaintext HTTP/2
4. **Port 80**: Connect via port 80, not 443

### What Doesn't Work

| Configuration | scalerAddress | Result |
|--------------|---------------|--------|
| External ingress, port 443 | `*.azurecontainerapps.io:443` | ❌ Connection reset |
| Internal ingress, port 443 | `*.internal.*.azurecontainerapps.io:443` | ❌ Connection reset |
| **Internal ingress, port 80** | `*.internal.*.azurecontainerapps.io:80` | ✅ Works |

### Scale Rule Configuration

```yaml
scale:
  rules:
    - name: external-scaler-rule
      custom:
        type: external
        metadata:
          # Use internal FQDN on port 80
          scalerAddress: "external-scaler.internal.<env-domain>.azurecontainerapps.io:80"
```

## Debugging Commands

### Check KEDA System Events

```bash
az containerapp logs show --name nginx-app --resource-group gh1421-repro-2 \
  --type system --tail 50
```

### Check External Scaler Logs

```bash
az containerapp logs show --name external-scaler --resource-group gh1421-repro-2 --tail 30
```

### Test gRPC Endpoint Manually

If you have `grpcurl` installed:

```bash
# Get scaler internal FQDN
SCALER_FQDN=$(az containerapp show --name external-scaler --resource-group gh1421-repro-2 \
  --query "properties.configuration.ingress.fqdn" -o tsv)

# Note: You can't call internal endpoints from outside the cluster
# This is for reference if testing from within the cluster
grpcurl -plaintext ${SCALER_FQDN}:80 externalscaler.ExternalScaler/IsActive
```

### Verify Current Metric Value

```bash
az containerapp show --name external-scaler --resource-group gh1421-repro-2 \
  --query "properties.template.containers[0].env[?name=='METRIC_VALUE'].value" -o tsv
```

## Cleanup

```bash
az group delete --name gh1421-repro-2 --yes --no-wait
```

## Files

| File | Description |
|------|-------------|
| `main.bicep` | Infrastructure as Code template |
| `scaler/Dockerfile` | External scaler container build |
| `scaler/server.py` | Python gRPC external scaler implementation |
| `scaler/externalscaler.proto` | KEDA external scaler protobuf definition |
| `README.md` | This file |
| `current-state.md` | Detailed reproduction notes and findings |

## References

- [KEDA External Scalers](https://keda.sh/docs/2.16/scalers/external/)
- [KEDA External Scaler Concepts](https://keda.sh/docs/2.16/concepts/external-scalers/)
- [Azure Container Apps Scaling](https://learn.microsoft.com/azure/container-apps/scale-app)
- [GitHub Issue #1421](https://github.com/microsoft/azure-container-apps/issues/1421)
