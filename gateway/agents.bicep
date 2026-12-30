// Agents: the self-hosted agent on Container Apps, published as an A2A (agent-to-agent) API.
// APIM supports JSON-RPC A2A agents: it rewrites the agent card so callers only see the gateway.
// https://learn.microsoft.com/azure/api-management/agent-to-agent-api
param apimName string

@description('The agent URL inside the VNet, from infra/ (agentUrl).')
param agentUrl string

resource apim 'Microsoft.ApiManagement/service@2024-05-01' existing = { name: apimName }

#disable-next-line BCP081
resource ordersAgent 'Microsoft.ApiManagement/service/apis@2024-10-01-preview' = {
  parent: apim
  name: 'orders-agent'
  properties: {
    #disable-next-line BCP037
    type: 'a2a'
    displayName: 'orders-agent'
    path: 'orders-agent'
    protocols: [ 'https' ]
    subscriptionRequired: true
    #disable-next-line BCP037
    agent: { id: 'orders-agent' }
    #disable-next-line BCP037
    isAgent: true
    #disable-next-line BCP037
    a2aProperties: { agentCardPath: '/.well-known/agent.json', agentCardBackendUrl: '${agentUrl}/.well-known/agent.json' }
    #disable-next-line BCP037
    jsonRpcProperties: { backendUrl: agentUrl, path: '/' }
  }
}

output apiIds array = [ ordersAgent.name ]
