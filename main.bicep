// One deployment for the whole AI gateway, in three layers:
//   infra/    the platform: network, APIM, Foundry, identities, Container Apps environments
//   gateway/  what APIM serves: models, tools, agents, policies, products
//   app/      the consumers: Foundry agents, an Agent Framework agent, an external app, a test console
// Use ./deploy.sh: it handles the two steps a new private gateway needs.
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

@description('Your Entra object ID: grants access to the agents in the Foundry portal. The test console is anonymous.')
param userObjectId string = ''

@description('Entra object IDs of the Foundry prompt and hosted agents. job-setup-agents prints them; deploy.sh fills them in.')
param foundryAgentId string = ''
param hostedAgentId string = ''

module platform 'infra/main.bicep' = {
  params: {
    location: location
    publisherEmail: publisherEmail
    apimPublicNetworkAccess: apimPublicNetworkAccess
    models: models
  }
}

module gateway 'gateway/main.bicep' = {
  params: {
    apimName: platform.outputs.apimName
    foundryName: platform.outputs.foundryName
    tokenAudience: platform.outputs.tokenAudience
    gatewayAppId: platform.outputs.gatewayAppId
    agentUrl: platform.outputs.agentUrl
    callers: {
      appB: platform.outputs.appBPrincipalId
      acaAgent: platform.outputs.identities['aca-agent'].principalId
      foundryAgent: empty(foundryAgentId) ? 'not-created-yet' : foundryAgentId
      hostedAgent: empty(hostedAgentId) ? 'not-created-yet' : hostedAgentId
      foundryProject: platform.outputs.projectPrincipalId
      tester: platform.outputs.identities.tester.principalId
    }
  }
}

module app 'app/main.bicep' = {
  params: {
    location: location
    apimName: platform.outputs.apimName
    gatewayUrl: platform.outputs.gatewayUrl
    tokenAudience: platform.outputs.tokenAudience
    identities: platform.outputs.identities
    appBAppId: platform.outputs.appBAppId
    foundryName: platform.outputs.foundryName
    projectName: platform.outputs.projectName
    projectEndpoint: platform.outputs.projectEndpoint
    models: models
    consumersEnvironmentId: platform.outputs.consumersEnvironmentId
    consoleEnvironmentId: platform.outputs.consoleEnvironmentId
    agentUrl: platform.outputs.agentUrl
    userObjectId: userObjectId
  }
  dependsOn: [ gateway ] // reads the app-b subscription key
}

output gatewayUrl string = platform.outputs.gatewayUrl
output consoleUrl string = app.outputs.consoleUrl
output setupJobName string = app.outputs.setupJobName
output testJobName string = app.outputs.testJobName
