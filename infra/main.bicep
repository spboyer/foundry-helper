targetScope = 'subscription'
// targetScope = 'resourceGroup'

@minLength(1)
@maxLength(64)
@description('Name of the environment that can be used as part of naming resource convention')
param environmentName string

@minLength(1)
@maxLength(90)
@description('Name of the resource group to use or create')
param resourceGroupName string = 'rg-${environmentName}'

// Restricted locations to match list from
// https://learn.microsoft.com/en-us/azure/ai-foundry/openai/how-to/responses?tabs=python-key#region-availability
@minLength(1)
@description('Primary location for all resources')
@allowed([
  'australiaeast'
  'brazilsouth'
  'canadacentral'
  'canadaeast'
  'eastus'
  'eastus2'
  'francecentral'
  'germanywestcentral'
  'italynorth'
  'japaneast'
  'koreacentral'
  'northcentralus'
  'norwayeast'
  'polandcentral'
  'southafricanorth'
  'southcentralus'
  'southeastasia'
  'southindia'
  'spaincentral'
  'swedencentral'
  'switzerlandnorth'
  'uaenorth'
  'uksouth'
  'westus'
  'westus2'
  'westus3'
])
param location string

@metadata({azd: {
  type: 'location'
  usageName: [
    'OpenAI.GlobalStandard.gpt-4o-mini,10'
  ]}
})
param aiDeploymentsLocation string

@description('Id of the user or app to assign application roles')
param principalId string

@description('Principal type of user or app')
param principalType string

@description('Optional. Name of an existing AI Services account within the resource group. If not provided, a new one will be created.')
param aiFoundryResourceName string = ''

@description('Optional. Name of the AI Foundry project. If not provided, a default name will be used.')
param aiFoundryProjectName string = 'ai-project-${environmentName}'

@description('List of model deployments')
param aiProjectDeploymentsJson string = '[]'

@description('List of connections')
param aiProjectConnectionsJson string = '[]'

@description('List of resources to create and connect to the AI project')
param aiProjectDependentResourcesJson string = '[]'

var aiProjectDeployments = json(aiProjectDeploymentsJson)
var aiProjectConnections = json(aiProjectConnectionsJson)
var aiProjectDependentResources = json(aiProjectDependentResourcesJson)

@description('Enable hosted agent deployment')
param enableHostedAgents bool

@description('Enable monitoring for the AI project')
param enableMonitoring bool = true

@description('Enable the heartbeat Function App for agent health checks')
param enableHeartbeat bool = true

@secure()
@description('GitHub PAT for Copilot SDK authentication')
param githubToken string = ''

// Tags that should be applied to all resources.
// 
// Note that 'azd-service-name' tags should be applied separately to service host resources.
// Example usage:
//   tags: union(tags, { 'azd-service-name': <service name in azure.yaml> })
var tags = {
  'azd-env-name': environmentName
}

var abbrs = loadJsonContent('./abbreviations.json')
var resourceToken = toLower(uniqueString(subscription().id, environmentName, location))
var functionAppName = '${abbrs.webSitesFunctions}heartbeat-${resourceToken}'
var deploymentStorageContainerName = 'app-package-${take(functionAppName, 32)}-${take(toLower(uniqueString(functionAppName, resourceToken)), 7)}'

// Check if resource group exists and create it if it doesn't
resource rg 'Microsoft.Resources/resourceGroups@2021-04-01' = {
  name: resourceGroupName
  location: location
  tags: tags
}

// Build dependent resources array conditionally
// Check if ACR already exists in the user-provided array to avoid duplicates
var hasAcr = contains(map(aiProjectDependentResources, r => r.resource), 'registry')
var dependentResources = (enableHostedAgents) && !hasAcr ? union(aiProjectDependentResources, [
  {
    resource: 'registry'
    connectionName: 'acr-connection'
  }
]) : aiProjectDependentResources

// AI Project module
module aiProject 'core/ai/ai-project.bicep' = {
  scope: rg
  name: 'ai-project'
  params: {
    tags: tags
    location: aiDeploymentsLocation
    aiFoundryProjectName: aiFoundryProjectName
    principalId: principalId
    principalType: principalType
    existingAiAccountName: aiFoundryResourceName
    deployments: aiProjectDeployments
    connections: aiProjectConnections
    additionalDependentResources: dependentResources
    enableMonitoring: enableMonitoring
    enableHostedAgents: enableHostedAgents
  }
}

// ── Heartbeat Function App ──────────────────────────────────────────────────

// User-assigned managed identity for the Function App
module heartbeatIdentity 'br/public:avm/res/managed-identity/user-assigned-identity:0.4.1' = if (enableHeartbeat) {
  name: 'heartbeatIdentity'
  scope: rg
  params: {
    location: location
    tags: tags
    name: '${abbrs.managedIdentityUserAssignedIdentities}heartbeat-${resourceToken}'
  }
}

// Storage account dedicated to the Function App
module heartbeatStorage 'br/public:avm/res/storage/storage-account:0.14.3' = if (enableHeartbeat) {
  name: 'heartbeatStorage'
  scope: rg
  params: {
    name: '${abbrs.storageStorageAccounts}hb${resourceToken}'
    location: location
    tags: tags
    kind: 'StorageV2'
    skuName: 'Standard_LRS'
    allowBlobPublicAccess: false
    allowSharedKeyAccess: false
    publicNetworkAccess: 'Enabled'
    networkAcls: {
      bypass: 'AzureServices'
      defaultAction: 'Allow'
    }
    blobServices: {
      containers: [
        { name: deploymentStorageContainerName }
      ]
    }
  }
}

// Flex Consumption App Service Plan
module heartbeatPlan 'br/public:avm/res/web/serverfarm:0.1.1' = if (enableHeartbeat) {
  name: 'heartbeatPlan'
  scope: rg
  params: {
    name: '${abbrs.webServerFarms}heartbeat-${resourceToken}'
    location: location
    tags: tags
    kind: 'FunctionApp'
    sku: {
      tier: 'FlexConsumption'
      name: 'FC1'
    }
    reserved: true
  }
}

// The Function App itself
module heartbeatFunction 'core/function/heartbeat.bicep' = if (enableHeartbeat) {
  name: 'heartbeatFunction'
  scope: rg
  params: {
    name: functionAppName
    location: location
    tags: tags
    applicationInsightsName: aiProject.outputs.applicationInsightsName
    appServicePlanId: heartbeatPlan.outputs.resourceId
    storageAccountName: heartbeatStorage.outputs.name
    deploymentStorageContainerName: deploymentStorageContainerName
    identityId: heartbeatIdentity.outputs.resourceId
    identityClientId: heartbeatIdentity.outputs.clientId
    appSettings: {
      AZURE_CLIENT_ID: heartbeatIdentity.outputs.clientId
      AZURE_AI_PROJECT_ENDPOINT: aiProject.outputs.AZURE_AI_PROJECT_ENDPOINT
      AZURE_OPENAI_ENDPOINT: aiProject.outputs.AZURE_OPENAI_ENDPOINT
      COPILOT_MODEL: 'gpt-4.1'
      AGENT_NAME: 'foundry-helper'
      GITHUB_TOKEN: githubToken
    }
  }
  dependsOn: [
    heartbeatRbac
  ]
}

// RBAC for the Function App managed identity
module heartbeatRbac 'core/function/rbac.bicep' = if (enableHeartbeat) {
  name: 'heartbeatRbac'
  scope: rg
  params: {
    storageAccountName: heartbeatStorage.outputs.name
    appInsightsName: aiProject.outputs.applicationInsightsName
    managedIdentityPrincipalId: heartbeatIdentity.outputs.principalId
    userIdentityPrincipalId: principalId
    allowUserIdentityPrincipal: !empty(principalId)
  }
}

// Cognitive Services User role on the AI account so the function can invoke the agent
module heartbeatCogServicesRole 'br/public:avm/ptn/authorization/resource-role-assignment:0.1.1' = if (enableHeartbeat) {
  name: 'heartbeatCogServicesRole'
  scope: rg
  params: {
    principalId: heartbeatIdentity.outputs.principalId
    resourceId: aiProject.outputs.accountId
    roleDefinitionId: 'a97b65f3-24c7-4388-baec-2e87135dc908' // Cognitive Services User
    principalType: 'ServicePrincipal'
  }
}

// ── Outputs ─────────────────────────────────────────────────────────────────

// Resources
output AZURE_RESOURCE_GROUP string = resourceGroupName
output AZURE_AI_ACCOUNT_ID string = aiProject.outputs.accountId
output AZURE_AI_PROJECT_ID string = aiProject.outputs.projectId
output AZURE_AI_FOUNDRY_PROJECT_ID string = aiProject.outputs.projectId
output AZURE_AI_ACCOUNT_NAME string = aiProject.outputs.aiServicesAccountName
output AZURE_AI_PROJECT_NAME string = aiProject.outputs.projectName

// Endpoints
output AZURE_AI_PROJECT_ENDPOINT string = aiProject.outputs.AZURE_AI_PROJECT_ENDPOINT
output AZURE_OPENAI_ENDPOINT string = aiProject.outputs.AZURE_OPENAI_ENDPOINT
output APPLICATIONINSIGHTS_CONNECTION_STRING string = aiProject.outputs.APPLICATIONINSIGHTS_CONNECTION_STRING

// Dependent Resources and Connections

// ACR
output AZURE_AI_PROJECT_ACR_CONNECTION_NAME string = aiProject.outputs.dependentResources.registry.connectionName
output AZURE_CONTAINER_REGISTRY_ENDPOINT string = aiProject.outputs.dependentResources.registry.loginServer

// Bing Search
output BING_GROUNDING_CONNECTION_NAME  string = aiProject.outputs.dependentResources.bing_grounding.connectionName
output BING_GROUNDING_RESOURCE_NAME string = aiProject.outputs.dependentResources.bing_grounding.name
output BING_GROUNDING_CONNECTION_ID string = aiProject.outputs.dependentResources.bing_grounding.connectionId

// Bing Custom Search
output BING_CUSTOM_GROUNDING_CONNECTION_NAME string = aiProject.outputs.dependentResources.bing_custom_grounding.connectionName
output BING_CUSTOM_GROUNDING_NAME string = aiProject.outputs.dependentResources.bing_custom_grounding.name
output BING_CUSTOM_GROUNDING_CONNECTION_ID string = aiProject.outputs.dependentResources.bing_custom_grounding.connectionId

// Azure AI Search
output AZURE_AI_SEARCH_CONNECTION_NAME string = aiProject.outputs.dependentResources.search.connectionName
output AZURE_AI_SEARCH_SERVICE_NAME string = aiProject.outputs.dependentResources.search.serviceName

// Azure Storage
output AZURE_STORAGE_CONNECTION_NAME string = aiProject.outputs.dependentResources.storage.connectionName
output AZURE_STORAGE_ACCOUNT_NAME string = aiProject.outputs.dependentResources.storage.accountName

// Heartbeat Function App
output AZURE_FUNCTION_APP_NAME string = enableHeartbeat ? heartbeatFunction.outputs.SERVICE_HEARTBEAT_NAME : ''
output AZURE_FUNCTION_APP_URI string = enableHeartbeat ? heartbeatFunction.outputs.SERVICE_HEARTBEAT_URI : ''

