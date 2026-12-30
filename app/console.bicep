// The test console: a Chainlit chat that calls each consumer. It is the only public endpoint in the lab.
// Anonymous lab access: anyone with its URL can trigger paid calls. Add authentication before production use.

param location string
param environmentId string
param identity object
param acaAgentUrl string
param externalAppUrl string
param foundryName string
param projectEndpoint string
param promptAgentName string
param hostedAgentName string

@description('Optional Entra object ID for Foundry portal access. The test console does not require sign-in.')
param userObjectId string = ''

// Azure AI User on Foundry lets the console (and you, in the Foundry portal) call the agents.
resource foundry 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = { name: foundryName }
var agentUsers = concat(
  [ { id: identity.principalId, type: 'ServicePrincipal' } ],
  empty(userObjectId) ? [] : [ { id: userObjectId, type: 'User' } ]
)
resource agentUserRoles 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for u in agentUsers: {
  scope: foundry
  name: guid(foundry.id, u.id, '53ca6127-db72-4b80-b1b0-d745d6d5456d')
  properties: {
    principalId: u.id
    principalType: u.type
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '53ca6127-db72-4b80-b1b0-d745d6d5456d')
  }
}]

var appName = 'ca-test-console'
var url = 'https://${appName}.${reference(environmentId, '2024-03-01').defaultDomain}'

var files = [
  { name: 'chainlit_app.py', content: loadFileAsBase64('ui/chainlit_app.py') }
  { name: 'chainlit.md', content: loadFileAsBase64('ui/chainlit.md') }
  { name: 'requirements.txt', content: loadFileAsBase64('ui/requirements.txt') }
]

resource console 'Microsoft.App/containerApps@2024-03-01' = {
  name: appName
  location: location
  identity: { type: 'UserAssigned', userAssignedIdentities: { '${identity.id}': {} } }
  properties: {
    environmentId: environmentId
    workloadProfileName: 'Consumption'
    configuration: { ingress: { external: true, targetPort: 8000, transport: 'http', allowInsecure: false } }
    template: {
      containers: [
        {
          name: 'console'
          image: 'docker.io/library/python:3.13-slim'
          command: [
            'sh'
            '-c'
            'mkdir -p /srv && cd /srv && ${join(map(range(0, length(files)), i => 'printf %s "$FILE_${i}" | base64 -d > ${files[i].name}'), ' && ')} && pip install -q --no-cache-dir --root-user-action=ignore -r requirements.txt && exec chainlit run chainlit_app.py --host 0.0.0.0 --port 8000 --headless'
          ]
          resources: { cpu: json('0.5'), memory: '1Gi' }
          env: concat(map(range(0, length(files)), i => { name: 'FILE_${i}', value: files[i].content }), [
            { name: 'AZURE_CLIENT_ID', value: identity.clientId }
            { name: 'ACA_AGENT_URL', value: acaAgentUrl }
            { name: 'EXTERNAL_APP_URL', value: externalAppUrl }
            { name: 'PROJECT_ENDPOINT', value: projectEndpoint }
            { name: 'PROMPT_AGENT_NAME', value: promptAgentName }
            { name: 'HOSTED_AGENT_NAME', value: hostedAgentName }
          ])
        }
      ]
      scale: { minReplicas: 1, maxReplicas: 1 } // Chainlit keeps chat state in memory
    }
  }
}

resource consoleAuth 'Microsoft.App/containerApps/authConfigs@2024-03-01' = {
  parent: console
  name: 'current'
  properties: {
    platform: { enabled: false }
    globalValidation: { unauthenticatedClientAction: 'AllowAnonymous' }
  }
}

output url string = url
