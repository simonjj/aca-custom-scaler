// KEDA External Scaler Demo - Bicep Template
// Demonstrates working configuration for KEDA external gRPC scaler in Azure Container Apps

@description('Location for all resources')
param location string = resourceGroup().location

@description('Initial metric value for the external scaler (controls replica count)')
@minValue(0)
@maxValue(10)
param metricValue int = 3

@description('Unique suffix for globally unique names')
param uniqueSuffix string = uniqueString(resourceGroup().id)

// Container Registry
resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: 'acr${uniqueSuffix}'
  location: location
  sku: {
    name: 'Basic'
  }
  properties: {
    adminUserEnabled: true
  }
}

// Log Analytics Workspace
resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2022-10-01' = {
  name: 'law-${uniqueSuffix}'
  location: location
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
  }
}

// Container Apps Environment
resource containerAppEnv 'Microsoft.App/managedEnvironments@2023-05-01' = {
  name: 'cae-keda-demo'
  location: location
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: logAnalytics.properties.customerId
        sharedKey: logAnalytics.listKeys().primarySharedKey
      }
    }
  }
}

// External Scaler Container App
resource externalScaler 'Microsoft.App/containerApps@2023-05-01' = {
  name: 'external-scaler'
  location: location
  properties: {
    managedEnvironmentId: containerAppEnv.id
    configuration: {
      activeRevisionsMode: 'Single'
      ingress: {
        external: false  // Internal ingress - key for avoiding hairpin routing
        targetPort: 5050
        transport: 'http2'  // Required for gRPC
        allowInsecure: true  // Enable plaintext HTTP/2
      }
      registries: [
        {
          server: acr.properties.loginServer
          username: acr.listCredentials().username
          passwordSecretRef: 'acr-password'
        }
      ]
      secrets: [
        {
          name: 'acr-password'
          value: acr.listCredentials().passwords[0].value
        }
      ]
    }
    template: {
      containers: [
        {
          name: 'external-scaler'
          // Using a public Python gRPC base image - will be replaced by ACR build
          image: 'mcr.microsoft.com/azuredocs/containerapps-helloworld:latest'
          resources: {
            cpu: json('0.5')
            memory: '1Gi'
          }
          env: [
            {
              name: 'METRIC_VALUE'
              value: string(metricValue)
            }
            {
              name: 'PORT'
              value: '5050'
            }
          ]
        }
      ]
      scale: {
        minReplicas: 1
        maxReplicas: 1
      }
    }
  }
}

// Nginx App with External Scaler
resource nginxApp 'Microsoft.App/containerApps@2023-05-01' = {
  name: 'nginx-app'
  location: location
  properties: {
    managedEnvironmentId: containerAppEnv.id
    configuration: {
      activeRevisionsMode: 'Single'
      ingress: {
        external: true
        targetPort: 80
        transport: 'auto'
      }
    }
    template: {
      containers: [
        {
          name: 'nginx-app'
          image: 'nginx:latest'
          resources: {
            cpu: json('0.5')
            memory: '1Gi'
          }
        }
      ]
      scale: {
        minReplicas: 0
        maxReplicas: 10
        rules: [
          {
            name: 'external-scaler-rule'
            custom: {
              type: 'external'
              metadata: {
                // Key: Use internal FQDN on port 80 (not 443)
                scalerAddress: '${externalScaler.name}.internal.${containerAppEnv.properties.defaultDomain}:80'
              }
            }
          }
        ]
      }
    }
  }
}

// Outputs
output acrName string = acr.name
output acrLoginServer string = acr.properties.loginServer
output environmentName string = containerAppEnv.name
output environmentDomain string = containerAppEnv.properties.defaultDomain
output externalScalerFqdn string = externalScaler.properties.configuration.ingress.fqdn
output nginxAppFqdn string = nginxApp.properties.configuration.ingress.fqdn
output scalerAddress string = '${externalScaler.name}.internal.${containerAppEnv.properties.defaultDomain}:80'
