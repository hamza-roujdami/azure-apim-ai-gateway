// Products: how consumers get access.
// - external-apps: apps outside Azure. A subscription key and an Entra token, both from the same app.
// - azure-agents: agents in Azure. An Entra token only, no key.
param apimName string
param externalApis array
param agentApis array

resource apim 'Microsoft.ApiManagement/service@2024-05-01' existing = { name: apimName }

var inherit = '<policies><inbound><base /></inbound><backend><base /></backend><outbound><base /></outbound><on-error><base /></on-error></policies>'

resource externalApps 'Microsoft.ApiManagement/service/products@2024-05-01' = {
  parent: apim
  name: 'external-apps'
  properties: {
    displayName: 'External apps: key and Entra token'
    description: 'For apps outside Azure. Send your subscription key and a token from your Entra app.'
    subscriptionRequired: true
    approvalRequired: true
    state: 'published'
  }
}

resource azureAgents 'Microsoft.ApiManagement/service/products@2024-05-01' = {
  parent: apim
  name: 'azure-agents'
  properties: {
    displayName: 'Azure agents: Entra token'
    description: 'For agents in Azure. Sign in with a Microsoft Entra token, no key.'
    subscriptionRequired: false
    state: 'published'
  }
}

resource externalPolicy 'Microsoft.ApiManagement/service/products/policies@2024-05-01' = {
  parent: externalApps
  name: 'policy'
  properties: { format: 'rawxml', value: inherit }
}

resource agentsPolicy 'Microsoft.ApiManagement/service/products/policies@2024-05-01' = {
  parent: azureAgents
  name: 'policy'
  properties: { format: 'rawxml', value: inherit }
}

// products/apis, not apiLinks: apiLinks names clash when one API is in two products.
resource externalLinks 'Microsoft.ApiManagement/service/products/apis@2024-05-01' = [for id in externalApis: {
  parent: externalApps
  name: id
}]

resource agentLinks 'Microsoft.ApiManagement/service/products/apis@2024-05-01' = [for id in agentApis: {
  parent: azureAgents
  name: id
}]

resource appB 'Microsoft.ApiManagement/service/subscriptions@2024-05-01' = {
  parent: apim
  name: 'app-b'
  properties: { displayName: 'app-b', scope: externalApps.id, state: 'active' }
}
