# GitHub Issue #1421 Reproduction - Current State

**Issue:** [KEDA External gRPC KEDA scaler type not working](https://github.com/microsoft/azure-container-apps/issues/1421)

**Date:** 2026-02-02

## Environment Details

| Resource | Value |
|----------|-------|
| **Resource Group** | `gh1421-repro` |
| **Location** | Sweden Central |
| **Environment** | `cae-gh1421` |
| **Default Domain** | `redpond-3c8b8381.swedencentral.azurecontainerapps.io` |

### Container Apps

| App | FQDN | Ingress | Purpose |
|-----|------|---------|---------|
| `nginx-app` | https://nginx-app.redpond-3c8b8381.swedencentral.azurecontainerapps.io | External | Target app with external KEDA scaler configured |
| `external-scaler` | https://external-scaler.redpond-3c8b8381.swedencentral.azurecontainerapps.io | External (allow-insecure) | gRPC external scaler service (NOT WORKING) |

### Azure Container Instance

| Resource | IP:Port | Purpose |
|----------|---------|---------|
| `external-scaler-aci` | `9.223.48.139:5050` | gRPC external scaler service (WORKING) |

### Other Resources

| Resource | Purpose |
|----------|---------|
| `acrgh1421repro` | Container Registry hosting the external scaler image |

---

## Reproduction Steps

### 1. Created Resource Group and Environment
```powershell
az group create --name gh1421-repro --location swedencentral
az containerapp env create --name cae-gh1421 --resource-group gh1421-repro --location swedencentral
```

### 2. Deployed nginx App
```powershell
az containerapp create --name nginx-app --resource-group gh1421-repro --environment cae-gh1421 \
  --image nginx:latest --target-port 80 --ingress external --min-replicas 0 --max-replicas 5
```

### 3. Created External Scaler Image

Built a Python gRPC server implementing the KEDA external scaler interface:

**Files created in:** `C:\Users\simonjakesch\tmp\keda-scaler\`

- `externalscaler.proto` - KEDA external scaler proto definition
- `server.py` - Python gRPC server implementation
- `Dockerfile` - Container build file

**Key behavior:** Returns `metricValue: 3` for `custom_metric`, causing KEDA to scale to 3 replicas.

### 4. Built and Pushed to ACR
```powershell
az acr create --name acrgh1421repro --resource-group gh1421-repro --sku Basic
az acr build --registry acrgh1421repro --image keda-external-scaler:v1 --file Dockerfile .
```

### 5. Deployed External Scaler as Container App
```powershell
az containerapp create --name external-scaler --resource-group gh1421-repro --environment cae-gh1421 \
  --image acrgh1421repro.azurecr.io/keda-external-scaler:v1 \
  --target-port 5050 --ingress internal --transport http2 --min-replicas 1 --max-replicas 1 \
  --env-vars METRIC_VALUE=3
```

### 6. Configured KEDA External Scaler on nginx-app

Applied YAML with scale rules:
```yaml
scale:
  minReplicas: 0
  maxReplicas: 5
  rules:
    - name: external-scaler-rule
      custom:
        type: external
        metadata:
          scalerAddress: "external-scaler.internal.redpond-3c8b8381.swedencentral.azurecontainerapps.io:443"
          grpcSecure: "true"
```

---

## Test Results

### Test 1: Container App with Internal Ingress

**Configuration:**
- `scalerAddress: "external-scaler.internal.*.azurecontainerapps.io:443"`
- `grpcSecure: "true"`

**Result:** ❌ **FAILED**

**System Logs:**
```json
{
  "Msg": "unable to get external metric activator for nginx-app: unable to fetch metrics from external metrics api: rpc error: code = unknown desc = error when getting metric values metric:s0-upstream_rq_total encountered error",
  "Reason": "FailedGetExternalMetric",
  "EventSource": "Scaling"
}
```

**Observations:**
- Errors reference internal Envoy metrics (`s0-upstream_rq_total`, `s0-upstream_cx_active`) NOT our custom scaler
- External scaler logs show NO gRPC calls received
- `scalerAddress` appears to be ignored

---

### Test 2: Container App with External Ingress + Allow-Insecure

**Configuration:**
```powershell
az containerapp ingress update --name external-scaler --resource-group gh1421-repro --type external --allow-insecure
```
- `scalerAddress: "external-scaler.*.azurecontainerapps.io:443"`
- `grpcSecure: "true"`

**Result:** ❌ **FAILED**

**System Logs:** Identical errors to Test 1

**Observations:**
- No change in behavior
- External scaler still receives NO gRPC calls

---

### Test 3: gRPC Service Verification

Verified the external scaler gRPC service works correctly using `grpcurl`:

```powershell
# List services
grpcurl external-scaler.redpond-3c8b8381.swedencentral.azurecontainerapps.io:443 list
# Output: externalscaler.ExternalScaler, grpc.reflection.v1alpha.ServerReflection

# Test IsActive
grpcurl -d '{"name":"test","namespace":"default"}' \
  external-scaler.redpond-3c8b8381.swedencentral.azurecontainerapps.io:443 \
  externalscaler.ExternalScaler/IsActive
# Output: {"result": true}

# Test GetMetricSpec
grpcurl -d '{"name":"test","namespace":"default"}' \
  external-scaler.redpond-3c8b8381.swedencentral.azurecontainerapps.io:443 \
  externalscaler.ExternalScaler/GetMetricSpec
# Output: {"metricSpecs": [{"metricName": "custom_metric", "targetSize": "1"}]}

# Test GetMetrics
grpcurl -d '{"scaledObjectRef":{"name":"test","namespace":"default"},"metricName":"custom_metric"}' \
  external-scaler.redpond-3c8b8381.swedencentral.azurecontainerapps.io:443 \
  externalscaler.ExternalScaler/GetMetrics
# Output: {"metricValues": [{"metricName": "custom_metric", "metricValue": "3"}]}
```

**Result:** ✅ All gRPC methods respond correctly

---

### Test 4: Azure Container Instance

**Deployed scaler to ACI:**
```powershell
az container create --name external-scaler-aci --resource-group gh1421-repro \
  --image acrgh1421repro.azurecr.io/keda-external-scaler:v1 \
  --ports 5050 --protocol TCP --ip-address Public --os-type Linux \
  --cpu 1 --memory 1 --environment-variables METRIC_VALUE=3
```

**Updated nginx-app scale config:**
```yaml
scale:
  rules:
    - name: external-scaler-rule
      custom:
        type: external
        metadata:
          scalerAddress: "9.223.48.139:5050"
```

**Result:** ✅ **SUCCESS**

**System Logs:**
```json
{
  "Msg": "nginx-app has been scaled to 3 by the scaler: custom_metric.",
  "Reason": "SuccessfulRescale",
  "EventSource": "Scaling"
}
```

**Observations:**
- nginx-app scaled to 3 replicas as expected
- KEDA correctly called the external scaler's gRPC methods
- `custom_metric` correctly identified in logs

---

## Summary of Findings

| Scaler Host | scalerAddress | Result |
|-------------|---------------|--------|
| Container App (internal ingress) | `external-scaler.internal.*.azurecontainerapps.io:443` | ❌ gRPC methods never invoked |
| Container App (external ingress) | `external-scaler.*.azurecontainerapps.io:443` | ❌ gRPC methods never invoked |
| Azure Container Instance | `9.223.48.139:5050` | ✅ Works - scaled to 3 replicas |

---

## Conclusion

The KEDA external scaler **does work** in Azure Container Apps, but only when the scaler service is hosted **outside** of Container Apps (e.g., on ACI with a public IP).

When the scaler is hosted as another Container App:
1. The `scalerAddress` configuration is ignored
2. KEDA queries internal Envoy metrics instead of the external scaler
3. Errors reference `s0-upstream_*` metrics (Envoy internal) rather than custom metrics

This appears to be a networking/routing bug specific to Container Apps internal communication with external scalers.

**Workaround:** Host the external scaler service on Azure Container Instances or another compute platform with a publicly accessible endpoint.

---

## Kusto Debug Insights

### KedaOperatorEvents Analysis

Queried the `KedaOperatorEvents` table in `cappsswec.swedencentral.kusto.windows.net/capps` for environment `redpond-3c8b8381`.

**Key Finding:** KEDA **IS** attempting to connect to the external scaler, but connections are being reset.

#### Error Pattern (Container App Scaler - FAILED)

```
ERROR external_scaler error
{
  "type": "ScaledObject",
  "namespace": "k8se-apps", 
  "name": "nginx-app--0000002",
  "error": "rpc error: code = Unavailable desc = connection error: desc = \"error reading server preface: read tcp 100.100.0.21:55298->20.240.80.115:443: read: connection reset by peer\""
}
```

**Observations:**
- KEDA is trying to connect to `20.240.80.115:443` (the Container App's external IP)
- From internal IP `100.100.0.21` (KEDA operator pod)
- Connection is being **reset by peer** - suggests a networking/TLS issue at the ingress layer
- Also seeing `external_push_scaler` logs indicating KEDA may be treating this as a push scaler

#### Successful Pattern (ACI Scaler - WORKING)

```
INFO Reconciling ScaledObject {"name":"nginx-app--0000003","namespace":"k8se-apps"}
INFO Creating a new HPA {"HPA.Name": "keda-hpa-nginx-app--0000003"}
INFO Initializing Scaling logic according to ScaledObject Specification
```

No errors when using ACI-hosted scaler at `9.223.48.139:5050`.

### Root Cause Hypothesis

1. **gRPC over HTTPS issue**: KEDA is connecting to port 443 with TLS, but the Container Apps ingress may not properly handle gRPC traffic even with `transport: http2`
2. **Connection reset**: The ingress is resetting the connection before the gRPC handshake completes
3. **Push vs Pull confusion**: KEDA logs show `external_push_scaler` which is a different scaler type - may indicate misconfiguration at the platform level

### Kusto Queries Used

```kql
// KEDA Operator errors for our environment
KedaOperatorEvents 
| where PreciseTimeStamp > ago(2h) 
| where EnvironmentName has 'redpond-3c8b8381' 
| where Log has 'error' or Log has 'ERROR'
| project PreciseTimeStamp, Log 
| order by PreciseTimeStamp desc 
| take 30

// KEDA Operator INFO logs for working ACI config
KedaOperatorEvents 
| where PreciseTimeStamp > ago(2h) 
| where EnvironmentName has 'redpond-3c8b8381' 
| where Log has 'nginx-app--0000003' 
| where Log has 'INFO'
| project PreciseTimeStamp, Log 
| order by PreciseTimeStamp asc 
| take 30
```

---

## Quick Commands

```powershell
# Check nginx scale config
az containerapp show -n nginx-app -g gh1421-repro --query "properties.template.scale"

# View nginx system logs (KEDA events)
az containerapp logs show -n nginx-app -g gh1421-repro --type system --tail 50

# View external-scaler console logs (Container App)
az containerapp logs show -n external-scaler -g gh1421-repro --tail 50

# View external-scaler logs (ACI)
az container logs --name external-scaler-aci -g gh1421-repro

# List nginx replicas
az containerapp replica list -n nginx-app -g gh1421-repro -o table

# Test gRPC endpoint (ACI)
grpcurl -plaintext -d '{"name":"test"}' 9.223.48.139:5050 externalscaler.ExternalScaler/IsActive

# Test gRPC endpoint (Container App)
grpcurl -d '{"name":"test"}' external-scaler.redpond-3c8b8381.swedencentral.azurecontainerapps.io:443 externalscaler.ExternalScaler/IsActive
```

---

## Files Created

| Path | Description |
|------|-------------|
| `C:\Users\simonjakesch\tmp\keda-scaler\externalscaler.proto` | KEDA external scaler proto definition |
| `C:\Users\simonjakesch\tmp\keda-scaler\server.py` | Python gRPC server implementation |
| `C:\Users\simonjakesch\tmp\keda-scaler\Dockerfile` | Container build file |
| `C:\Users\simonjakesch\tmp\keda-scaler\nginx-app.yaml` | nginx-app YAML with scale rules |
