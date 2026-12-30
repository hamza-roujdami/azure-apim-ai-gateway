// Tools: a REST API and two MCP servers.
// orders-api is answered by APIM itself (mock data), so no backend is needed. Replace it with your own API.
param apimName string

resource apim 'Microsoft.ApiManagement/service@2024-05-01' existing = { name: apimName }

var answers = {
  'list-orders': '{"orders":[{"orderId":"ORD-1001","status":"shipped"},{"orderId":"ORD-1002","status":"processing"}]}'
  'get-order': '{"orderId":"ORD-1001","status":"shipped","trackingCode":"TRK-7731"}'
  'get-invoice': '{"orderId":"ORD-1001","invoice":"INV-5531","total":"120.00 EUR"}'
}

resource ordersApi 'Microsoft.ApiManagement/service/apis@2024-05-01' = {
  parent: apim
  name: 'orders-api'
  properties: { displayName: 'orders-api', path: 'orders-api', protocols: [ 'https' ], subscriptionRequired: true }
}

resource operation 'Microsoft.ApiManagement/service/apis/operations@2024-05-01' = [for o in items(answers): {
  parent: ordersApi
  name: o.key
  properties: { displayName: o.key, method: 'GET', urlTemplate: '/${o.key}' }
}]

resource operationPolicy 'Microsoft.ApiManagement/service/apis/operations/policies@2024-05-01' = [for (o, i) in items(answers): {
  parent: operation[i]
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: '<policies><inbound><base /><return-response><set-status code="200" reason="OK" /><set-header name="Content-Type" exists-action="override"><value>application/json</value></set-header><set-body>${o.value}</set-body></return-response></inbound><backend><base /></backend><outbound><base /></outbound><on-error><base /></on-error></policies>'
  }
}]

// MCP servers: one built from orders-api, one in front of an external server.
resource ordersMcp 'Microsoft.ApiManagement/service/apis@2025-09-01-preview' = {
  parent: apim
  name: 'orders-mcp'
  properties: {
    type: 'mcp'
    displayName: 'orders-mcp'
    path: 'orders-mcp'
    protocols: [ 'https' ]
    subscriptionRequired: true
    #disable-next-line BCP037
    mcpTools: [ { name: 'get_order', description: 'Get an order', operationId: '${apim.id}/apis/orders-api/operations/get-order' } ]
  }
  dependsOn: [ operation ]
}

resource docsBackend 'Microsoft.ApiManagement/service/backends@2025-09-01-preview' = {
  parent: apim
  name: 'docs-mcp-backend'
  properties: { url: 'https://learn.microsoft.com/api', protocol: 'http' }
}

resource docsMcp 'Microsoft.ApiManagement/service/apis@2025-09-01-preview' = {
  parent: apim
  name: 'docs-mcp'
  properties: {
    type: 'mcp'
    displayName: 'docs-mcp'
    path: 'docs-mcp'
    protocols: [ 'https' ]
    subscriptionRequired: true
    #disable-next-line BCP037
    backendId: docsBackend.name
    mcpProperties: { transportType: 'streamable' }
  }
}

// This server is outside our control, so remove the caller's key and token first.
resource docsMcpPolicy 'Microsoft.ApiManagement/service/apis/policies@2025-09-01-preview' = {
  parent: docsMcp
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: '<policies><inbound><base /><set-header name="Ocp-Apim-Subscription-Key" exists-action="delete" /><set-header name="Authorization" exists-action="delete" /></inbound><backend><base /></backend><outbound><base /></outbound><on-error><base /></on-error></policies>'
  }
}

output apiIds array = [ ordersApi.name, ordersMcp.name, docsMcp.name ]
