// The consumers on Container Apps, in the internal environment (reachable from the VNet only):
// the Agent Framework agent, the simulated external app, the job that creates the Foundry agents,
// and the in-VNet test job.
// Containers install their packages at start and get their code from environment variables,
// so no container registry is needed. Fine for a lab; build images for production.
param location string
param environmentId string
param apimName string
@description('The agent URL the gateway calls over A2A, used in its agent card.')
param agentUrl string
param tokenAudience string
param identities object
param appBClientId string
param foundryName string
param projectEndpoint string
param promptAgentModel string
param modelDeployment string
param embeddingDeployment string

resource apim 'Microsoft.ApiManagement/service@2024-05-01' existing = { name: apimName }
resource appBKey 'Microsoft.ApiManagement/service/subscriptions@2024-05-01' existing = { parent: apim, name: 'app-b' }
resource masterKey 'Microsoft.ApiManagement/service/subscriptions@2024-05-01' existing = { parent: apim, name: 'master' }

resource foundry 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = { name: foundryName }

// The setup job creates agents: Azure AI User and Azure AI Project Manager on Foundry.
resource setupRoles 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for role in [ '53ca6127-db72-4b80-b1b0-d745d6d5456d', 'eadc314b-1a2d-4efa-be10-5d325db5065e' ]: {
  scope: foundry
  name: guid(foundry.id, identities.setup.principalId, role)
  properties: {
    principalId: identities.setup.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', role)
  }
}]

var gatewayUrl = apim.properties.gatewayUrl
var image = 'docker.io/library/python:3.13-slim'

// Writes each file to /srv, installs requirements.txt, then runs the command.
func startup(files array, command string) string[] => [
  'sh'
  '-c'
  'mkdir -p /srv && cd /srv && ${join(map(range(0, length(files)), i => 'printf %s "$FILE_${i}" | base64 -d > ${files[i].name}'), ' && ')} && pip install -q --no-cache-dir --root-user-action=ignore -r requirements.txt && exec ${command}'
]

func fileVariables(files array) object[] => map(range(0, length(files)), i => { name: 'FILE_${i}', value: files[i].content })

// ---- Agent Framework agent: Entra token from its managed identity, no key. Also an A2A agent behind APIM. ----
var agentFiles = [
  { name: 'aca_agent.py', content: loadFileAsBase64('consumers/aca_agent.py') }
  { name: 'requirements.txt', content: loadFileAsBase64('consumers/requirements-aca-agent.txt') }
]

resource agentApp 'Microsoft.App/containerApps@2024-03-01' = {
  name: 'ca-aca-agent'
  location: location
  identity: { type: 'UserAssigned', userAssignedIdentities: { '${identities['aca-agent'].id}': {} } }
  properties: {
    environmentId: environmentId
    workloadProfileName: 'Consumption'
    configuration: { ingress: { external: true, targetPort: 8000, transport: 'http' } } // internal environment: VNet only
    template: {
      containers: [
        {
          name: 'agent'
          image: image
          command: startup(agentFiles, 'uvicorn aca_agent:app --host 0.0.0.0 --port 8000')
          resources: { cpu: json('0.5'), memory: '1Gi' }
          env: concat(fileVariables(agentFiles), [
            { name: 'APIM_URL', value: gatewayUrl }
            { name: 'TOKEN_AUDIENCE', value: tokenAudience }
            { name: 'MODEL', value: modelDeployment }
            { name: 'PUBLIC_URL', value: agentUrl }
            { name: 'AZURE_CLIENT_ID', value: identities['aca-agent'].clientId }
          ])
        }
      ]
      scale: { minReplicas: 1, maxReplicas: 1 }
    }
  }
}

// ---- Simulated external app (app-b): subscription key and Entra app token ----
var appBFiles = [
  { name: 'external_app.py', content: loadFileAsBase64('consumers/external_app.py') }
  { name: 'external_client.py', content: loadFileAsBase64('consumers/external_client.py') }
  { name: 'requirements.txt', content: loadFileAsBase64('consumers/requirements-external.txt') }
]

resource appBApp 'Microsoft.App/containerApps@2024-03-01' = {
  name: 'ca-app-b'
  location: location
  identity: { type: 'UserAssigned', userAssignedIdentities: { '${identities['app-b'].id}': {} } }
  properties: {
    environmentId: environmentId
    workloadProfileName: 'Consumption'
    configuration: {
      ingress: { external: true, targetPort: 8000, transport: 'http' } // internal environment: VNet only
      secrets: [ { name: 'apim-key', value: appBKey.listSecrets().primaryKey } ]
    }
    template: {
      containers: [
        {
          name: 'app'
          image: image
          command: startup(appBFiles, 'uvicorn external_app:app --host 0.0.0.0 --port 8000')
          resources: { cpu: json('0.25'), memory: '0.5Gi' }
          env: concat(fileVariables(appBFiles), [
            { name: 'APIM_URL', value: gatewayUrl }
            { name: 'APIM_KEY', secretRef: 'apim-key' }
            { name: 'MODEL_DEPLOYMENT', value: modelDeployment }
            { name: 'EMBEDDING_DEPLOYMENT', value: embeddingDeployment }
            { name: 'ENTRA_APP_ID', value: appBClientId }
            { name: 'TENANT_ID', value: tenant().tenantId }
            { name: 'IDENTITY_CLIENT_ID', value: identities['app-b'].clientId }
            { name: 'TOKEN_AUDIENCE', value: tokenAudience }
          ])
        }
      ]
      scale: { minReplicas: 1, maxReplicas: 1 }
    }
  }
}

// ---- Job: create or update the Foundry prompt agent and hosted agent ----
var setupFiles = [
  { name: 'setup_agents.py', content: loadFileAsBase64('consumers/setup_agents.py') }
  { name: 'requirements.txt', content: loadFileAsBase64('consumers/requirements-setup.txt') }
]

resource setupJob 'Microsoft.App/jobs@2024-03-01' = {
  name: 'job-setup-agents'
  location: location
  identity: { type: 'UserAssigned', userAssignedIdentities: { '${identities.setup.id}': {} } }
  properties: {
    environmentId: environmentId
    workloadProfileName: 'Consumption'
    configuration: {
      triggerType: 'Manual'
      replicaTimeout: 1800
      replicaRetryLimit: 0
      manualTriggerConfig: { parallelism: 1, replicaCompletionCount: 1 }
    }
    template: {
      containers: [
        {
          name: 'setup'
          image: image
          command: startup(setupFiles, 'python -u setup_agents.py')
          resources: { cpu: json('0.25'), memory: '0.5Gi' }
          env: concat(fileVariables(setupFiles), [
            { name: 'AZURE_CLIENT_ID', value: identities.setup.clientId }
            { name: 'APIM_URL', value: gatewayUrl }
            { name: 'TOKEN_AUDIENCE', value: tokenAudience }
            { name: 'PROJECT_ENDPOINT', value: projectEndpoint }
            { name: 'PROMPT_AGENT_NAME', value: 'orders-prompt-agent' }
            { name: 'PROMPT_AGENT_MODEL', value: promptAgentModel }
            { name: 'HOSTED_AGENT_NAME', value: 'orders-hosted-agent' }
            { name: 'HOSTED_MODEL', value: modelDeployment }
            { name: 'HOSTED_CODE', value: loadFileAsBase64('consumers/hosted_agent/main.py') }
            { name: 'HOSTED_REQUIREMENTS', value: loadFileAsBase64('consumers/hosted_agent/requirements.txt') }
          ])
        }
      ]
    }
  }
}

// ---- Job: the gateway checks in tests/test.py, run from inside the VNet ----
var testFiles = [
  { name: 'test.py', content: loadFileAsBase64('../tests/test.py') }
  { name: 'in_vnet_identity.py', content: loadFileAsBase64('../tests/in_vnet_identity.py') }
  { name: 'requirements.txt', content: base64('azure-identity==1.27.1\n') }
]

resource testJob 'Microsoft.App/jobs@2024-03-01' = {
  name: 'job-gateway-tests'
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${identities['app-b'].id}': {}, '${identities.tester.id}': {} }
  }
  properties: {
    environmentId: environmentId
    workloadProfileName: 'Consumption'
    configuration: {
      triggerType: 'Manual'
      replicaTimeout: 3600
      replicaRetryLimit: 0
      manualTriggerConfig: { parallelism: 1, replicaCompletionCount: 1 }
      secrets: [
        { name: 'app-b-key', value: appBKey.listSecrets().primaryKey }
        { name: 'master-key', value: masterKey.listSecrets().primaryKey }
      ]
    }
    template: {
      containers: [
        {
          name: 'tests'
          image: image
          command: startup(testFiles, 'python -u test.py')
          resources: { cpu: json('0.5'), memory: '1Gi' }
          env: concat(fileVariables(testFiles), [
            { name: 'APIM_URL', value: gatewayUrl }
            { name: 'TOKEN_AUDIENCE', value: tokenAudience }
            { name: 'TENANT_ID', value: tenant().tenantId }
            { name: 'APP_B_CLIENT_ID', value: appBClientId }
            { name: 'APP_B_IDENTITY_CLIENT_ID', value: identities['app-b'].clientId }
            { name: 'TESTER_IDENTITY_CLIENT_ID', value: identities.tester.clientId }
            { name: 'APIM_KEY_APP_B', secretRef: 'app-b-key' }
            { name: 'APIM_KEY_MASTER', secretRef: 'master-key' }
          ])
        }
      ]
    }
  }
}

output acaAgentUrl string = 'https://${agentApp.properties.configuration.ingress.fqdn}'
output externalAppUrl string = 'https://${appBApp.properties.configuration.ingress.fqdn}'
output setupJobName string = setupJob.name
output testJobName string = testJob.name
