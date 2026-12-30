// The platform: every Azure resource the AI gateway needs, private by default.
//   network (VNet, NAT, private DNS) - APIM Standard v2 - Foundry (models, agents project)
//   identities and Entra apps - Container Apps environments for the consumers - Log Analytics.
// What the gateway serves is in gateway/, the consumers are in app/. ../main.bicep deploys all three.
targetScope = 'resourceGroup'

param location string = resourceGroup().location
param publisherEmail string = 'lab@example.com'

@description('APIM v2 can only be created with public access on. deploy.sh uses Enabled for a new gateway, then Disabled.')
@allowed([
  'Enabled'
  'Disabled'
])
param apimPublicNetworkAccess string = 'Disabled'

@description('Model deployments in Foundry. The first is used by the consumers, the last chat model by the prompt agent.')
param models array = [
  { deployment: 'lab-model', name: 'gpt-6.3-astra', version: '2026-12-11' }
  { deployment: 'lab-model-2', name: 'gpt-6.1-terra', version: '2026-10-26' }
  { deployment: 'lab-embedding', name: 'text-embedding-3-large', version: '1' }
]

var suffix = uniqueString(resourceGroup().id)
var tokenAudience = 'api://${tenant().tenantId}/apim-gateway-${suffix}' // tokens made for this gateway only

resource logs 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'log-gateway-${suffix}'
  location: location
  properties: { sku: { name: 'PerGB2018' }, retentionInDays: 30 }
}

module network 'modules/network.bicep' = {
  params: { location: location, name: 'vnet-gateway-${suffix}' }
}

module apim 'modules/apim.bicep' = {
  params: {
    location: location
    name: 'apim-gateway-${suffix}'
    publisherEmail: publisherEmail
    publicNetworkAccess: apimPublicNetworkAccess
    integrationSubnetId: network.outputs.apimSubnetId
    privateEndpointSubnetId: network.outputs.privateEndpointSubnetId
    privateDnsZoneId: network.outputs.apimZoneId
    logsId: logs.id
  }
}

module foundry 'modules/foundry.bicep' = {
  params: {
    location: location
    name: 'fdy-gateway-${suffix}'
    privateEndpointSubnetId: network.outputs.privateEndpointSubnetId
    agentSubnetId: network.outputs.foundrySubnetId
    dnsZoneIds: network.outputs.foundryZoneIds
    models: models
  }
}

module identity 'modules/identity.bicep' = {
  params: { location: location, suffix: suffix, tokenAudience: tokenAudience }
}

module containerApps 'modules/container-apps.bicep' = {
  params: {
    location: location
    suffix: suffix
    consumersSubnetId: network.outputs.consumersSubnetId
    consoleSubnetId: network.outputs.consoleSubnetId
    vnetId: network.outputs.vnetId
    logsName: logs.name
  }
}

output suffix string = suffix
output tokenAudience string = tokenAudience
output apimName string = apim.outputs.name
output gatewayUrl string = apim.outputs.gatewayUrl
output foundryName string = foundry.outputs.name
output projectName string = foundry.outputs.projectName
output projectPrincipalId string = foundry.outputs.projectPrincipalId
output projectEndpoint string = foundry.outputs.projectEndpoint
output models array = models
output gatewayAppId string = identity.outputs.gatewayAppId
output appBAppId string = identity.outputs.appBAppId
output appBPrincipalId string = identity.outputs.appBPrincipalId
output identities object = toObject(identity.outputs.identities, x => x.name)
output consumersEnvironmentId string = containerApps.outputs.consumersEnvironmentId
output consoleEnvironmentId string = containerApps.outputs.consoleEnvironmentId
output agentUrl string = 'https://ca-aca-agent.${containerApps.outputs.consumersDomain}' // the A2A backend for APIM
