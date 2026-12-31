// Azure Virtual Network Manager: network group, hub-and-spoke, routing through the firewall, central RDP block.
targetScope = 'resourceGroup'

param location string = 'swedencentral'
param networkManagerName string = 'ANM01'

@description('Subscription IDs that Network Manager may manage, in this tenant.')
param scopeSubscriptionIds array

@description('Resource ID of the hub virtual network.')
param hubVnetId string

@description('Resource IDs of the spoke virtual networks.')
param spokeVnetIds array

@description('Private IP address of the firewall in the hub.')
param firewallPrivateIp string = '192.168.2.4'

@description('Optional second tenant. Leave both empty for a single-tenant deployment.')
param remoteTenantId string = ''
param remoteSubscriptionId string = ''

resource anm 'Microsoft.Network/networkManagers@2024-05-01' = {
  name: networkManagerName
  location: location
  properties: {
    networkManagerScopes: {
      subscriptions: [for id in scopeSubscriptionIds: '/subscriptions/${id}']
    }
    networkManagerScopeAccesses: [ 'Connectivity', 'SecurityAdmin', 'Routing' ]
  }
}

resource remoteTenant 'Microsoft.Network/networkManagers/scopeConnections@2024-05-01' = if (!empty(remoteTenantId)) {
  parent: anm
  name: 'T02'
  properties: {
    tenantId: remoteTenantId
    resourceId: '/subscriptions/${remoteSubscriptionId}'
  }
}

resource group 'Microsoft.Network/networkManagers/networkGroups@2024-05-01' = {
  parent: anm
  name: 'Consolidation'
  properties: { memberType: 'VirtualNetwork' }
}

resource members 'Microsoft.Network/networkManagers/networkGroups/staticMembers@2024-05-01' = [for id in spokeVnetIds: {
  parent: group
  name: 'm-${uniqueString(id)}'
  properties: { resourceId: id }
  dependsOn: [ remoteTenant ]
}]

resource hubSpoke 'Microsoft.Network/networkManagers/connectivityConfigurations@2024-05-01' = {
  parent: anm
  name: 'HubSpoke'
  properties: {
    connectivityTopology: 'HubAndSpoke'
    hubs: [ { resourceType: 'Microsoft.Network/virtualNetworks', resourceId: hubVnetId } ]
    appliesToGroups: [
      {
        networkGroupId: group.id
        groupConnectivity: 'DirectlyConnected'
        useHubGateway: 'False'
        isGlobal: 'True'
      }
    ]
    deleteExistingPeering: 'False'
    isGlobal: 'False'
  }
}

resource routing 'Microsoft.Network/networkManagers/routingConfigurations@2024-05-01' = {
  parent: anm
  name: 'MainRouter'
  properties: {}
}

resource routingRules 'Microsoft.Network/networkManagers/routingConfigurations/ruleCollections@2024-05-01' = {
  parent: routing
  name: 'CentralRouting'
  properties: {
    appliesTo: [ { networkGroupId: group.id } ]
    disableBgpRoutePropagation: 'True'
  }
}

resource defaultRoute 'Microsoft.Network/networkManagers/routingConfigurations/ruleCollections/rules@2024-05-01' = {
  parent: routingRules
  name: 'AzureFirewall'
  properties: {
    destination: { type: 'AddressPrefix', destinationAddress: '0.0.0.0/0' }
    nextHop: { nextHopType: 'VirtualAppliance', nextHopAddress: firewallPrivateIp }
  }
}

resource security 'Microsoft.Network/networkManagers/securityAdminConfigurations@2024-05-01' = {
  parent: anm
  name: 'SecurityRule'
  properties: { applyOnNetworkIntentPolicyBasedServices: [ 'None' ] }
}

resource securityRules 'Microsoft.Network/networkManagers/securityAdminConfigurations/ruleCollections@2024-05-01' = {
  parent: security
  name: 'rdpEmergencyBlock'
  properties: { appliesToGroups: [ { networkGroupId: group.id } ] }
}

resource blockRdp 'Microsoft.Network/networkManagers/securityAdminConfigurations/ruleCollections/rules@2024-05-01' = {
  parent: securityRules
  name: 'BlockRDPEmergency'
  kind: 'Custom'
  properties: {
    description: 'Blocks RDP in every member, also when a local NSG allows it.'
    access: 'Deny'
    direction: 'Inbound'
    priority: 100
    protocol: 'Tcp'
    sources: [ { addressPrefixType: 'IPPrefix', addressPrefix: '*' } ]
    destinations: [ { addressPrefixType: 'IPPrefix', addressPrefix: '*' } ]
    sourcePortRanges: [ '0-65535' ]
    destinationPortRanges: [ '3389' ]
  }
}

output connectivityConfigurationId string = hubSpoke.id
output routingConfigurationId string = routing.id
output securityConfigurationId string = security.id
