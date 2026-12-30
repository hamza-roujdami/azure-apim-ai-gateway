// Models: the AI model APIs (Responses and embeddings), with token limits and content safety.
// APIM calls Foundry with its own managed identity, so callers never get a Foundry key or role.
param apimName string
param foundryName string

resource apim 'Microsoft.ApiManagement/service@2024-05-01' existing = { name: apimName }
resource foundry 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = { name: foundryName }

// APIM calls the models with its managed identity (Cognitive Services OpenAI User).
resource modelAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: foundry
  name: guid(foundry.id, apim.id, 'openai-user')
  properties: {
    principalId: apim.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '5e0bd9bd-7b93-4f28-af87-19fc36ad61bd')
  }
}

resource tokenFragment 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'token-limits'
  properties: { format: 'rawxml', value: loadTextContent('policies/token-limits.xml') }
}

// Content Safety is part of the same Foundry resource. APIM calls it with its managed identity (Cognitive Services User).
resource safetyBackend 'Microsoft.ApiManagement/service/backends@2025-09-01-preview' = {
  parent: apim
  name: 'content-safety'
  properties: {
    url: foundry.properties.endpoint
    protocol: 'http'
    #disable-next-line BCP037
    credentials: { managedIdentity: { resource: 'https://cognitiveservices.azure.com' } }
  }
}

resource safetyAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: foundry
  name: guid(foundry.id, apim.id, 'content-safety')
  properties: {
    principalId: apim.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'a97b65f3-24c7-4388-baec-2e87135dc908')
  }
}

resource safetyFragment 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'content-safety'
  properties: { format: 'rawxml', value: loadTextContent('policies/content-safety.xml') }
  dependsOn: [ safetyBackend ]
}

var modelApis = [ 'model-api', 'assistant-api' ] // own token limit, default token limit

resource modelApi 'Microsoft.ApiManagement/service/apis@2024-05-01' = [for id in modelApis: {
  parent: apim
  name: id
  properties: { displayName: id, path: '${id}/openai/v1', protocols: [ 'https' ], subscriptionRequired: true, serviceUrl: '${foundry.properties.endpoint}openai/v1' }
}]

resource responsesOperation 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = [for (id, i) in modelApis: {
  parent: modelApi[i]
  name: 'responses'
  properties: { displayName: 'responses', method: 'POST', urlTemplate: '/responses' }
}]

// By default APIM passes the caller's key on to the backend. Remove it before the call leaves APIM.
var dropKey = '<set-header name="Ocp-Apim-Subscription-Key" exists-action="delete" />'

resource modelPolicy 'Microsoft.ApiManagement/service/apis/policies@2024-05-01' = [for (id, i) in modelApis: {
  parent: modelApi[i]
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: '<policies><inbound><base /><include-fragment fragment-id="token-limits" /><include-fragment fragment-id="content-safety" />${dropKey}<authentication-managed-identity resource="https://cognitiveservices.azure.com" /></inbound><backend><base /></backend><outbound><base /></outbound><on-error><base /></on-error></policies>'
  }
  dependsOn: [ tokenFragment, safetyFragment ]
}]

resource embeddingApi 'Microsoft.ApiManagement/service/apis@2024-05-01' = {
  parent: apim
  name: 'embeddings-api'
  properties: { displayName: 'embeddings-api', path: 'embeddings-api/openai/v1', protocols: [ 'https' ], subscriptionRequired: true, serviceUrl: '${foundry.properties.endpoint}openai/v1' }
}

resource embeddingOperation 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = {
  parent: embeddingApi
  name: 'embeddings'
  properties: { displayName: 'embeddings', method: 'POST', urlTemplate: '/embeddings' }
}

resource embeddingPolicy 'Microsoft.ApiManagement/service/apis/policies@2024-05-01' = {
  parent: embeddingApi
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: '<policies><inbound><base />${dropKey}<authentication-managed-identity resource="https://cognitiveservices.azure.com" /></inbound><backend><base /></backend><outbound><base /></outbound><on-error><base /></on-error></policies>'
  }
}

// Log token counts only. Prompts and answers are not logged. The logger is created with APIM (infra/).
resource monitorLogger 'Microsoft.ApiManagement/service/loggers@2024-05-01' existing = {
  parent: apim
  name: 'azuremonitor'
}

resource tokenLogs 'Microsoft.ApiManagement/service/apis/diagnostics@2025-09-01-preview' = [for id in modelApis: {
  name: '${apim.name}/${id}/azuremonitor'
  properties: {
    loggerId: monitorLogger.id
    sampling: { samplingType: 'fixed', percentage: 100 }
    largeLanguageModel: { logs: 'enabled' }
  }
  dependsOn: [ modelApi ]
}]

output apiIds array = concat(modelApis, [ embeddingApi.name ])
