// Apps spoke: a delegated subnet for the Container Apps environment, and a route table
// that sends all outbound traffic to the firewall in the hub.
targetScope = 'resourceGroup'

param location string = resourceGroup().location
param vnetName string = 'vnet-apps-spoke'
param vnetPrefix string = '10.10.0.0/16'

@description('At least /27 for a workload profiles environment, /23 for a Consumption only environment.')
param subnetPrefix string = '10.10.0.0/23'

@description('Private IP address of the firewall, or of the internal load balancer in front of it.')
param firewallPrivateIp string

resource nsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-container-apps'
  location: location
}

resource routes 'Microsoft.Network/routeTables@2024-05-01' = {
  name: 'rt-container-apps'
  location: location
  properties: {
    disableBgpRoutePropagation: true
    routes: [
      {
        name: 'default-to-firewall'
        properties: {
          addressPrefix: '0.0.0.0/0'
          nextHopType: 'VirtualAppliance'
          nextHopIpAddress: firewallPrivateIp
        }
      }
    ]
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: vnetName
  location: location
  properties: {
    addressSpace: { addressPrefixes: [ vnetPrefix ] }
    subnets: [
      {
        name: 'snet-container-apps'
        properties: {
          addressPrefix: subnetPrefix
          routeTable: { id: routes.id }
          networkSecurityGroup: { id: nsg.id }
          delegations: [ { name: 'container-apps', properties: { serviceName: 'Microsoft.App/environments' } } ]
        }
      }
    ]
  }
}

output subnetId string = vnet.properties.subnets[0].id
