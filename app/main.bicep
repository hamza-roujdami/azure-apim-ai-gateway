// The consumers: everything that calls the gateway. Needs the platform (infra/) and the gateway (gateway/).
//   foundry-connections.bicep  Foundry prompt and hosted agents: project connections to APIM
//   consumers.bicep            Agent Framework agent and external app on Container Apps, setup and test jobs
//   console.bicep              The anonymous Chainlit test console: the only public endpoint, for lab use only
param location string
param apimName string
param gatewayUrl string
param tokenAudience string
param identities object
param appBAppId string
param foundryName string
param projectName string
param projectEndpoint string
param models array
param consumersEnvironmentId string
param consoleEnvironmentId string
param agentUrl string
param userObjectId string = ''

var promptAgentName = 'orders-prompt-agent'
var hostedAgentName = 'orders-hosted-agent'

module connections 'foundry-connections.bicep' = {
  params: {
    foundryName: foundryName
    projectName: projectName
    gatewayUrl: gatewayUrl
    tokenAudience: tokenAudience
    models: models
  }
}

module consumers 'consumers.bicep' = {
  params: {
    location: location
    environmentId: consumersEnvironmentId
    apimName: apimName
    agentUrl: agentUrl
    tokenAudience: tokenAudience
    identities: identities
    appBClientId: appBAppId
    foundryName: foundryName
    projectEndpoint: projectEndpoint
    promptAgentModel: connections.outputs.promptAgentModel
    modelDeployment: models[0].deployment
    embeddingDeployment: first(filter(models, m => contains(m.name, 'embedding'))).deployment
  }
}

module console 'console.bicep' = {
  params: {
    location: location
    environmentId: consoleEnvironmentId
    identity: identities.console
    acaAgentUrl: consumers.outputs.acaAgentUrl
    externalAppUrl: consumers.outputs.externalAppUrl
    foundryName: foundryName
    projectEndpoint: projectEndpoint
    promptAgentName: promptAgentName
    hostedAgentName: hostedAgentName
    userObjectId: userObjectId
  }
}

output consoleUrl string = console.outputs.url
output setupJobName string = consumers.outputs.setupJobName
output testJobName string = consumers.outputs.testJobName
