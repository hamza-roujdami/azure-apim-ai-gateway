// The policies that run for every API: sign-in (who are you, and may you call this?) then rate limits.
param apimName string
param tokenAudience string
param gatewayAppId string

@description('Object IDs of the callers. The gateway names each caller in the logs and gives it its own limits.')
param callers object

resource apim 'Microsoft.ApiManagement/service@2024-05-01' existing = { name: apimName }

// From the APIM Rate Limit Toolkit.
resource rateLimits 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'rate-limits'
  properties: { format: 'rawxml', value: loadTextContent('policies/rate-limits.xml') }
}

var words = {
  TENANT_ID: tenant().tenantId
  APP_ID: gatewayAppId
  APP_URI: tokenAudience
  APP_B_ID: callers.appB
  ACA_AGENT_ID: callers.acaAgent
  FOUNDRY_AGENT_ID: callers.foundryAgent
  HOSTED_AGENT_ID: callers.hostedAgent
  FOUNDRY_PROJECT_ID: callers.foundryProject
  YOUR_ID: callers.tester
}

resource signIn 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = {
  parent: apim
  name: 'sign-in'
  properties: {
    format: 'rawxml'
    value: reduce(items(words), loadTextContent('policies/sign-in.xml'), (xml, word) => replace(xml, word.key, word.value))
  }
}

resource globalPolicy 'Microsoft.ApiManagement/service/policies@2024-05-01' = {
  parent: apim
  name: 'policy'
  properties: { format: 'rawxml', value: loadTextContent('policies/gateway.xml') }
  dependsOn: [ signIn, rateLimits ]
}
