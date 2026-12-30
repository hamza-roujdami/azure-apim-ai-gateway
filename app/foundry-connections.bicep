// How the Foundry agents reach the gateway: two project connections.
// - apim-models: the prompt agent's model calls, signed in with the project's managed identity.
// - apim-orders-mcp: the agents' MCP calls, signed in with each agent's own Entra identity.
param foundryName string
param projectName string
param gatewayUrl string
param tokenAudience string
param models array

resource foundry 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = { name: foundryName }
resource project 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' existing = {
  parent: foundry
  name: projectName
}

var chatModels = filter(models, m => !contains(m.name, 'embedding'))

#disable-next-line BCP081
resource modelConnection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-04-01-preview' = {
  parent: project
  name: 'apim-models'
  properties: {
    category: 'ApiManagement'
    target: '${gatewayUrl}/assistant-api/openai/v1'
    #disable-next-line BCP036
    authType: 'ProjectManagedIdentity'
    #disable-next-line BCP037
    audience: tokenAudience
    isSharedToAll: true
    metadata: {
      deploymentInPath: 'false'
      upstreamSurface: 'responses'
      models: string(map(chatModels, m => { name: m.deployment, properties: { model: { name: m.name, version: m.version, format: 'OpenAI' } } }))
    }
  }
}

#disable-next-line BCP081
resource mcpConnection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-04-01-preview' = {
  parent: project
  name: 'apim-orders-mcp'
  properties: {
    category: 'RemoteTool'
    target: '${gatewayUrl}/orders-mcp/mcp'
    #disable-next-line BCP036
    authType: 'AgenticIdentityToken'
    #disable-next-line BCP037
    audience: tokenAudience
    isSharedToAll: true
    metadata: { type: 'custom_MCP' }
  }
  dependsOn: [ modelConnection ]
}

output promptAgentModel string = '${modelConnection.name}/${last(chatModels).deployment}'
