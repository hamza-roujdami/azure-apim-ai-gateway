// Customer starter. Deploy the gateway and one AI model in a new or existing resource group.
targetScope = 'resourceGroup'

@description('Azure region.')
param location string = resourceGroup().location

@description('APIM publisher name.')
param publisherName string = 'Contoso'

@description('APIM publisher email.')
param publisherEmail string = 'apim-admin@example.com'

@allowed([ 'Developer', 'Basic', 'Standard', 'Premium', 'BasicV2', 'StandardV2', 'PremiumV2' ])
param apimSku string = 'Developer'

@minValue(1)
param apimCapacity int = 1

@description('Short, unique suffix for public resource names.')
param suffix string = uniqueString(resourceGroup().id)

param foundryName string = 'fdy-${suffix}'
param modelDeploymentName string = 'chat-model'
param modelName string = 'gpt-4.1-mini'
param modelVersion string = '2025-04-14'

@description('Require APIM subscription keys for this API.')
param requireSubscriptionKey bool = true

@description('Entra access token audience for this gateway.')
@minLength(1)
param jwtAudience string

@description('Object ID of the caller allowed to use the model API.')
@minLength(36)
@maxLength(36)
param allowedCallerObjectId string

@description('Entra tenant ID for the caller and gateway audience.')
param tenantId string = tenant().tenantId

@description('Calls allowed per minute per caller.')
@minValue(1)
param callsPerMinute int = 60

@description('Tokens allowed per minute per caller.')
@minValue(1)
param tokensPerMinute int = 10000

@description('Enable Azure AI Content Safety prompt checks.')
param enablePromptSafety bool = true

resource logs 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'law-${suffix}'
  location: location
  properties: {
    retentionInDays: 30
    sku: { name: 'PerGB2018' }
  }
}

resource apim 'Microsoft.ApiManagement/service@2024-05-01' = {
  name: 'apim-${suffix}'
  location: location
  sku: { name: apimSku, capacity: apimCapacity }
  identity: { type: 'SystemAssigned' }
  properties: {
    publisherName: publisherName
    publisherEmail: publisherEmail
  }
}

resource gatewayLogs 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  name: 'gateway-logs'
  scope: apim
  properties: {
    workspaceId: logs.id
    logAnalyticsDestinationType: 'Dedicated'
    logs: [
      { category: 'GatewayLogs', enabled: true }
      { category: 'GatewayLlmLogs', enabled: true }
    ]
  }
}

resource foundry 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: foundryName
  location: location
  kind: 'AIServices'
  sku: { name: 'S0' }
  identity: { type: 'SystemAssigned' }
  properties: {
    customSubDomainName: foundryName
    publicNetworkAccess: 'Enabled'
    disableLocalAuth: true
    allowProjectManagement: true
  }
}

resource model 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: foundry
  name: modelDeploymentName
  sku: { name: 'GlobalStandard', capacity: 50 }
  properties: {
    model: {
      format: 'OpenAI'
      name: modelName
      version: modelVersion
    }
  }
}

resource modelAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: foundry
  name: guid(foundry.id, apim.id, 'cognitive-services-openai-user')
  properties: {
    principalId: apim.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '5e0bd9bd-7b93-4f28-af87-19fc36ad61bd')
  }
}

resource safetyBackend 'Microsoft.ApiManagement/service/backends@2025-09-01-preview' = if (enablePromptSafety) {
  parent: apim
  name: 'content-safety'
  properties: {
    url: foundry.properties.endpoint
    protocol: 'http'
    #disable-next-line BCP037
    credentials: { managedIdentity: { resource: 'https://cognitiveservices.azure.com' } }
  }
}

resource safetyAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (enablePromptSafety) {
  scope: foundry
  name: guid(foundry.id, apim.id, 'cognitive-services-user')
  properties: {
    principalId: apim.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'a97b65f3-24c7-4388-baec-2e87135dc908')
  }
}

var jwtPolicy = '<validate-azure-ad-token tenant-id="${tenantId}" header-name="Authorization" failed-validation-httpcode="401" output-token-variable-name="token"><audiences><audience>${jwtAudience}</audience></audiences></validate-azure-ad-token><set-variable name="caller-id" value="@(((Jwt)context.Variables["token"]).Claims.GetValueOrDefault("oid", ""))" /><choose><when condition="@(!string.Equals((string)context.Variables["caller-id"], "${allowedCallerObjectId}", StringComparison.OrdinalIgnoreCase))"><return-response><set-status code="403" reason="Caller not allowed" /></return-response></when></choose>'
var safetyPolicy = enablePromptSafety ? '<llm-content-safety backend-id="content-safety" shield-prompt="true"><categories output-type="EightSeverityLevels"><category name="Hate" threshold="4" /><category name="SelfHarm" threshold="4" /><category name="Sexual" threshold="4" /><category name="Violence" threshold="4" /></categories></llm-content-safety>' : ''
var inboundPolicy = '<policies><inbound><base />${jwtPolicy}<rate-limit-by-key calls="${callsPerMinute}" renewal-period="60" counter-key="@((string)context.Variables["caller-id"])" remaining-calls-header-name="X-RateLimit-Remaining" total-calls-header-name="X-RateLimit-Limit" /><llm-token-limit tokens-per-minute="${tokensPerMinute}" counter-key="@((string)context.Variables["caller-id"])" estimate-prompt-tokens="false" remaining-tokens-header-name="X-TokenLimit-Remaining" />${safetyPolicy}<set-header name="Ocp-Apim-Subscription-Key" exists-action="delete" /><set-query-parameter name="subscription-key" exists-action="delete" /><authentication-managed-identity resource="https://cognitiveservices.azure.com" /></inbound><backend><base /></backend><outbound><base /></outbound><on-error><base /></on-error></policies>'

resource aiApi 'Microsoft.ApiManagement/service/apis@2024-05-01' = {
  parent: apim
  name: 'ai-model'
  properties: {
    displayName: 'AI model gateway'
    description: 'OpenAI-compatible chat completions endpoint protected by APIM.'
    path: 'ai'
    protocols: [ 'https' ]
    subscriptionRequired: requireSubscriptionKey
    subscriptionKeyParameterNames: {
      header: 'Ocp-Apim-Subscription-Key'
      query: 'subscription-key'
    }
    serviceUrl: '${foundry.properties.endpoint}openai/v1'
  }
  dependsOn: [ model, modelAccess ]
}

resource chatOperation 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = {
  parent: aiApi
  name: 'chat-completions'
  properties: {
    displayName: 'Chat completions'
    method: 'POST'
    urlTemplate: '/chat/completions'
  }
}

resource aiPolicy 'Microsoft.ApiManagement/service/apis/policies@2024-05-01' = {
  parent: aiApi
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: inboundPolicy
  }
  dependsOn: enablePromptSafety ? [ safetyBackend, safetyAccess ] : [ modelAccess ]
}

resource subscription 'Microsoft.ApiManagement/service/subscriptions@2024-05-01' = if (requireSubscriptionKey) {
  parent: apim
  name: 'starter-app'
  properties: {
    displayName: 'Starter application'
    scope: aiApi.id
    state: 'active'
  }
}

output apimName string = apim.name
output gatewayUrl string = apim.properties.gatewayUrl
output aiEndpoint string = '${apim.properties.gatewayUrl}/ai/chat/completions'
output foundryName string = foundry.name
output modelDeploymentName string = model.name
