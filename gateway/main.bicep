// The gateway: what APIM serves and the rules it applies. Needs the platform from infra/.
//   models.bicep    Models: Responses and embeddings APIs, token limits, content safety
//   tools.bicep     Tools: a REST API and two MCP servers
//   agents.bicep    Agents: the Container Apps agent as an A2A API
//   policies.bicep  Every call: sign-in, then rate limits
//   products.bicep  Access for consumers: external apps (key and token), Azure agents (token)
param apimName string
param foundryName string
param tokenAudience string
param gatewayAppId string
param agentUrl string
param callers object

module models 'models.bicep' = {
  params: { apimName: apimName, foundryName: foundryName }
}

module tools 'tools.bicep' = {
  params: { apimName: apimName }
}

module agents 'agents.bicep' = {
  params: { apimName: apimName, agentUrl: agentUrl }
}

module policies 'policies.bicep' = {
  params: { apimName: apimName, tokenAudience: tokenAudience, gatewayAppId: gatewayAppId, callers: callers }
}

module products 'products.bicep' = {
  params: {
    apimName: apimName
    externalApis: [ 'model-api', 'embeddings-api', 'orders-api', 'orders-mcp', 'docs-mcp', 'orders-agent' ]
    agentApis: [ 'model-api', 'assistant-api', 'orders-mcp', 'orders-api', 'orders-agent' ]
  }
  dependsOn: [ models, tools, agents ]
}
