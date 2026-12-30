// Where the consumers run: two Container Apps environments in the VNet.
// - consumers: internal. Apps are reachable only from the VNet (APIM calls the agent here over A2A).
// - console: public, for the test console only. It reaches the consumers through the VNet.
param location string
param suffix string
param consumersSubnetId string
param consoleSubnetId string
param vnetId string
param logsName string

resource logs 'Microsoft.OperationalInsights/workspaces@2023-09-01' existing = { name: logsName }

var appLogs = {
  destination: 'log-analytics'
  logAnalyticsConfiguration: { customerId: logs.properties.customerId, sharedKey: logs.listKeys().primarySharedKey }
}

resource consumers 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: 'cae-consumers-${suffix}'
  location: location
  properties: {
    vnetConfiguration: { infrastructureSubnetId: consumersSubnetId, internal: true }
    workloadProfiles: [ { name: 'Consumption', workloadProfileType: 'Consumption' } ]
    appLogsConfiguration: appLogs
  }
}

// An internal environment needs a private DNS zone for its domain, pointing at its internal load balancer.
module dns 'container-apps-dns.bicep' = {
  params: { domain: consumers.properties.defaultDomain, staticIp: consumers.properties.staticIp, vnetId: vnetId }
}

resource console 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: 'cae-console-${suffix}'
  location: location
  properties: {
    vnetConfiguration: { infrastructureSubnetId: consoleSubnetId, internal: false }
    workloadProfiles: [ { name: 'Consumption', workloadProfileType: 'Consumption' } ]
    appLogsConfiguration: appLogs
  }
}

output consumersEnvironmentId string = consumers.id
output consumersDomain string = consumers.properties.defaultDomain
output consoleEnvironmentId string = console.id
