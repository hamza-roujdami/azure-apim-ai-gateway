// Who are you? The consumer identities and the Microsoft Entra apps.
// What each identity may call is decided by the gateway (gateway/policies/sign-in.xml).
extension microsoftGraphV1

param location string
param suffix string
param tokenAudience string

// One user-assigned identity per Azure-hosted consumer, so the gateway can name each caller.
var identityNames = [ 'aca-agent', 'app-b', 'console', 'setup', 'tester' ]
resource ids 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = [for n in identityNames: {
  name: 'id-${n}-${suffix}'
  location: location
}]

// The Entra app that stands for this gateway. Tokens made for it don't work anywhere else.
resource gatewayApp 'Microsoft.Graph/applications@v1.0' = {
  uniqueName: 'apim-gateway-${suffix}'
  displayName: 'AI gateway lab (${suffix})'
  signInAudience: 'AzureADMyOrg'
  identifierUris: [ tokenAudience ]
  api: { requestedAccessTokenVersion: 2 }
}

resource gatewayPrincipal 'Microsoft.Graph/servicePrincipals@v1.0' = { appId: gatewayApp.appId }

// The external app (app-b) in Microsoft Entra. In the lab it trusts app-b's managed identity, so the running app
// stores no password or certificate. A real external app uses a certificate or its own platform's workload identity.
resource appB 'Microsoft.Graph/applications@v1.0' = {
  uniqueName: 'apim-gateway-app-b-${suffix}'
  displayName: 'AI gateway lab: app-b (${suffix})'
  signInAudience: 'AzureADMyOrg'
}

resource appBTrust 'Microsoft.Graph/applications/federatedIdentityCredentials@v1.0' = {
  name: '${appB.uniqueName}/container-app'
  issuer: '${environment().authentication.loginEndpoint}${tenant().tenantId}/v2.0'
  subject: ids[1].properties.principalId
  audiences: [ 'api://AzureADTokenExchange' ]
}

resource appBPrincipal 'Microsoft.Graph/servicePrincipals@v1.0' = { appId: appB.appId }

output gatewayAppId string = gatewayApp.appId
output appBAppId string = appB.appId
output appBPrincipalId string = appBPrincipal.id
output identities array = [for (n, i) in identityNames: {
  name: n
  id: ids[i].id
  clientId: ids[i].properties.clientId
  principalId: ids[i].properties.principalId
}]
