// The AI gateway instance: APIM Standard v2. Inbound through a private endpoint, outbound through the VNet.
// What it serves (APIs, products, policies) is in gateway/.
param location string
param name string
param publisherEmail string
param integrationSubnetId string
param privateEndpointSubnetId string
param privateDnsZoneId string
param logsId string

@description('APIM v2 can only be created with public access on. deploy.sh uses Enabled for a new gateway, then Disabled.')
@allowed([
  'Enabled'
  'Disabled'
])
param publicNetworkAccess string

resource apim 'Microsoft.ApiManagement/service@2024-05-01' = {
  name: name
  location: location
  sku: { name: 'StandardV2', capacity: 1 }
  identity: { type: 'SystemAssigned' }
  properties: {
    publisherName: 'AI gateway lab'
    publisherEmail: publisherEmail
    publicNetworkAccess: publicNetworkAccess
    virtualNetworkType: 'External'
    virtualNetworkConfiguration: { subnetResourceId: integrationSubnetId }
  }
}

module endpoint 'private-endpoint.bicep' = {
  params: {
    location: location
    name: '${name}-pe'
    subnetId: privateEndpointSubnetId
    targetResourceId: apim.id
    groupId: 'Gateway'
    dnsZoneIds: [ privateDnsZoneId ]
  }
}

resource diagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  name: 'gateway-logs'
  scope: apim
  properties: {
    workspaceId: logsId
    logAnalyticsDestinationType: 'Dedicated'
    logs: [
      { category: 'GatewayLogs', enabled: true }
      { category: 'GatewayLlmLogs', enabled: true } // token counts for model APIs
    ]
  }
}

// The gateway configuration (gateway/models.bicep) sends token counts here.
resource monitorLogger 'Microsoft.ApiManagement/service/loggers@2024-05-01' = {
  parent: apim
  name: 'azuremonitor'
  properties: { loggerType: 'azureMonitor', isBuffered: true }
}

output name string = apim.name
output gatewayUrl string = apim.properties.gatewayUrl
