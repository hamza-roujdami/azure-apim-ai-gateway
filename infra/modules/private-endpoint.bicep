// A private endpoint and its DNS records. Adapted from apim-ai-gateway-blueprint.
param location string
param name string
param subnetId string
param targetResourceId string
param groupId string
param dnsZoneIds string[]

resource endpoint 'Microsoft.Network/privateEndpoints@2024-05-01' = {
  name: name
  location: location
  properties: {
    subnet: { id: subnetId }
    privateLinkServiceConnections: [
      {
        name: name
        properties: {
          privateLinkServiceId: targetResourceId
          groupIds: [ groupId ]
        }
      }
    ]
  }
}

resource dns 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01' = {
  parent: endpoint
  name: 'default'
  properties: {
    privateDnsZoneConfigs: [for (id, index) in dnsZoneIds: {
      name: 'zone-${index}'
      properties: { privateDnsZoneId: id }
    }]
  }
}

output id string = endpoint.id
