// The backend for AI models, and the home of the Foundry agents (their connections to APIM are in app/).
// Private: inbound through a private endpoint, agents go out through the VNet (Basic agent setup with network injection).
param location string
param name string
param privateEndpointSubnetId string
param agentSubnetId string
param dnsZoneIds string[]
param models array

resource foundry 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: name
  location: location
  kind: 'AIServices'
  sku: { name: 'S0' }
  identity: { type: 'SystemAssigned' }
  properties: {
    customSubDomainName: name
    publicNetworkAccess: 'Disabled'
    disableLocalAuth: true // Entra ID only
    allowProjectManagement: true
    // Must be set when the account is created. It can't be added or changed later.
    networkInjections: [ { scenario: 'agent', subnetArmId: agentSubnetId, useMicrosoftManagedNetwork: false } ]
  }
}

module endpoint 'private-endpoint.bicep' = {
  params: {
    location: location
    name: '${name}-pe'
    subnetId: privateEndpointSubnetId
    targetResourceId: foundry.id
    groupId: 'account'
    dnsZoneIds: dnsZoneIds
  }
  dependsOn: [ deployment ] // the account must be idle (not Accepted) when the endpoint is added
}

@batchSize(1)
resource deployment 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = [for m in models: {
  parent: foundry
  name: m.deployment
  sku: { name: 'GlobalStandard', capacity: 50 }
  properties: { model: { format: 'OpenAI', name: m.name, version: m.version } }
}]

resource project 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' = {
  parent: foundry
  name: 'agents'
  location: location
  identity: { type: 'SystemAssigned' }
  properties: { displayName: 'AI gateway lab agents' }
  dependsOn: [ endpoint ]
}

// Without a project capability host, agent tool calls (MCP, OpenAPI, A2A) can't go out through the agent subnet.
// No connections: agent data stays in Microsoft-managed storage (Basic setup).
resource projectCapabilityHost 'Microsoft.CognitiveServices/accounts/projects/capabilityHosts@2025-06-01' = {
  parent: project
  name: 'agents-caphost'
  properties: {
    #disable-next-line BCP037 // missing from the type definition, but set in Learn and the Foundry samples
    capabilityHostKind: 'Agents'
  }
}

output name string = foundry.name
output endpoint string = foundry.properties.endpoint
output projectName string = project.name
output projectPrincipalId string = project.identity.principalId
output projectEndpoint string = 'https://${name}.services.ai.azure.com/api/projects/${project.name}'
