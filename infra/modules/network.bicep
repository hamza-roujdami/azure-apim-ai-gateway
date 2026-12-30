// The private network: one VNet, a NAT gateway for outbound internet, and private DNS.
// Adapted from apim-ai-gateway-blueprint/infra/modules/network.bicep.
param location string
param name string

resource apimNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: '${name}-apim-nsg'
  location: location
  properties: {
    securityRules: [
      {
        name: 'Allow-KeyVault-Outbound' // APIM v2 VNet integration reads certificates from Key Vault
        properties: {
          priority: 100
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: 'AzureKeyVault'
          destinationPortRange: '443'
        }
      }
    ]
  }
}

// One fixed outbound IP for the gateway and the consumers (package installs, external MCP server).
resource natIp 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: '${name}-nat-ip'
  location: location
  sku: { name: 'Standard' }
  properties: { publicIPAllocationMethod: 'Static' }
}

resource nat 'Microsoft.Network/natGateways@2024-05-01' = {
  name: '${name}-nat'
  location: location
  sku: { name: 'Standard' }
  properties: { publicIpAddresses: [ { id: natIp.id } ], idleTimeoutInMinutes: 4 }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: name
  location: location
  properties: {
    addressSpace: { addressPrefixes: [ '10.20.0.0/16' ] }
    subnets: [
      {
        name: 'apim' // APIM Standard v2 outbound (VNet integration)
        properties: {
          addressPrefix: '10.20.1.0/24'
          networkSecurityGroup: { id: apimNsg.id }
          natGateway: { id: nat.id }
          delegations: [ { name: 'apim', properties: { serviceName: 'Microsoft.Web/serverFarms' } } ]
        }
      }
      {
        name: 'private-endpoints' // APIM gateway and Foundry inbound
        properties: { addressPrefix: '10.20.2.0/24', privateEndpointNetworkPolicies: 'Disabled', defaultOutboundAccess: false }
      }
      {
        name: 'foundry-agents' // Foundry agent outbound (network injection)
        properties: {
          addressPrefix: '10.20.3.0/24'
          natGateway: { id: nat.id }
          delegations: [ { name: 'foundry', properties: { serviceName: 'Microsoft.App/environments' } } ]
        }
      }
      {
        name: 'consumers' // internal Container Apps environment: the agent, the external app and the jobs
        properties: {
          addressPrefix: '10.20.5.0/24'
          natGateway: { id: nat.id }
          delegations: [ { name: 'container-apps', properties: { serviceName: 'Microsoft.App/environments' } } ]
        }
      }
      {
        name: 'console' // public Container Apps environment: only the test console
        properties: {
          addressPrefix: '10.20.6.0/24'
          natGateway: { id: nat.id }
          delegations: [ { name: 'container-apps', properties: { serviceName: 'Microsoft.App/environments' } } ]
        }
      }
    ]
  }
}

var zoneNames = [
  'privatelink.azure-api.net'
  'privatelink.cognitiveservices.azure.com'
  'privatelink.openai.azure.com'
  'privatelink.services.ai.azure.com'
]

resource zones 'Microsoft.Network/privateDnsZones@2024-06-01' = [for zone in zoneNames: {
  name: zone
  location: 'global'
}]

resource links 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for (zone, i) in zoneNames: {
  parent: zones[i]
  name: '${name}-link'
  location: 'global'
  properties: { registrationEnabled: false, virtualNetwork: { id: vnet.id } }
}]

output apimSubnetId string = vnet.properties.subnets[0].id
output privateEndpointSubnetId string = vnet.properties.subnets[1].id
output foundrySubnetId string = vnet.properties.subnets[2].id
output consumersSubnetId string = vnet.properties.subnets[3].id
output consoleSubnetId string = vnet.properties.subnets[4].id
output vnetId string = vnet.id
output apimZoneId string = zones[0].id
output foundryZoneIds string[] = [ zones[1].id, zones[2].id, zones[3].id ]
