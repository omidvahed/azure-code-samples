// Private endpoint for an existing Microsoft Foundry resource, with the three private DNS zones it needs.
targetScope = 'resourceGroup'

param location string = resourceGroup().location

@description('Name of the existing Foundry resource (kind AIServices) in this resource group.')
param foundryName string

@description('Resource ID of the subnet for the private endpoint.')
param subnetId string

@description('Resource IDs of every virtual network that must resolve the private names: the AI spoke, the apps spoke, and the hub when it hosts the DNS resolver.')
param linkedVnetIds array

// One private endpoint, three service names, so three zones.
var zoneNames = [
  'privatelink.cognitiveservices.azure.com'
  'privatelink.openai.azure.com'
  'privatelink.services.ai.azure.com'
]

resource foundry 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = {
  name: foundryName
}

resource zones 'Microsoft.Network/privateDnsZones@2024-06-01' = [for z in zoneNames: {
  name: z
  location: 'global'
}]

module links 'dns-links.bicep' = [for (z, i) in zoneNames: {
  name: 'dns-links-${i}'
  params: {
    zoneName: z
    vnetIds: linkedVnetIds
  }
  dependsOn: [ zones ]
}]

resource endpoint 'Microsoft.Network/privateEndpoints@2024-05-01' = {
  name: 'pe-${foundryName}'
  location: location
  properties: {
    subnet: { id: subnetId }
    privateLinkServiceConnections: [
      {
        name: 'foundry'
        properties: {
          privateLinkServiceId: foundry.id
          groupIds: [ 'account' ]
        }
      }
    ]
  }
}

resource zoneGroup 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01' = {
  parent: endpoint
  name: 'default'
  properties: {
    privateDnsZoneConfigs: [for (z, i) in zoneNames: {
      name: replace(z, '.', '-')
      properties: { privateDnsZoneId: zones[i].id }
    }]
  }
}
