// One resource group of the scenario: spokes with a test VM each, and optionally the hub.
targetScope = 'resourceGroup'

@description('Region of this resource group.')
param location string = resourceGroup().location

@description('Spoke virtual networks: name, addressPrefix, subnetName, subnetPrefix, vmName.')
param spokes array

@description('Deploy the hub (Azure Firewall and Azure Bastion). Both are billed per hour.')
param deployHub bool = false

@description('Deploy one Windows test VM in each spoke.')
param deployVms bool = true

param vmSize string = 'Standard_D2s_v3'
param adminUsername string = 'azureadmin'

@secure()
param adminPassword string

@description('Source that may reach the VMs with RDP. The default is the Bastion subnet of the hub, never the internet.')
param rdpSourceAddressPrefix string = '192.168.1.0/24'

resource nsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = [for s in spokes: {
  name: '${s.vmName}-nsg'
  location: location
  properties: {
    securityRules: [
      {
        name: 'RDP'
        properties: {
          priority: 300
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: rdpSourceAddressPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '3389'
        }
      }
    ]
  }
}]

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = [for (s, i) in spokes: {
  name: s.name
  location: location
  properties: {
    addressSpace: { addressPrefixes: [ s.addressPrefix ] }
    subnets: [
      {
        name: s.subnetName
        properties: {
          addressPrefix: s.subnetPrefix
          networkSecurityGroup: { id: nsg[i].id }
        }
      }
    ]
  }
}]

resource nic 'Microsoft.Network/networkInterfaces@2024-05-01' = [for (s, i) in spokes: if (deployVms) {
  name: '${s.vmName}-nic'
  location: location
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: { id: vnet[i].properties.subnets[0].id }
        }
      }
    ]
  }
}]

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' = [for (s, i) in spokes: if (deployVms) {
  name: s.vmName
  location: location
  properties: {
    hardwareProfile: { vmSize: vmSize }
    securityProfile: {
      securityType: 'TrustedLaunch'
      uefiSettings: { secureBootEnabled: true, vTpmEnabled: true }
    }
    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftWindowsServer'
        offer: 'WindowsServer'
        sku: '2022-datacenter-azure-edition'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        deleteOption: 'Delete'
        managedDisk: { storageAccountType: 'StandardSSD_LRS' }
      }
    }
    osProfile: {
      computerName: s.vmName
      adminUsername: adminUsername
      adminPassword: adminPassword
    }
    networkProfile: {
      networkInterfaces: [ { id: nic[i].id, properties: { deleteOption: 'Delete' } } ]
    }
  }
}]

resource autoShutdown 'Microsoft.DevTestLab/schedules@2018-09-15' = [for (s, i) in spokes: if (deployVms) {
  name: 'shutdown-computevm-${s.vmName}'
  location: location
  properties: {
    status: 'Enabled'
    taskType: 'ComputeVmShutdownTask'
    dailyRecurrence: { time: '1900' }
    timeZoneId: 'UTC'
    targetResourceId: vm[i].id
    notificationSettings: { status: 'Disabled' }
  }
}]

resource hub 'Microsoft.Network/virtualNetworks@2024-05-01' = if (deployHub) {
  name: 'T01-vnet-H01'
  location: location
  properties: {
    addressSpace: { addressPrefixes: [ '192.168.0.0/16' ] }
    subnets: [
      { name: 'AzureBastionSubnet', properties: { addressPrefix: '192.168.1.0/24' } }
      { name: 'AzureFirewallSubnet', properties: { addressPrefix: '192.168.2.0/24' } }
    ]
  }
}

resource publicIp 'Microsoft.Network/publicIPAddresses@2024-05-01' = [for n in [ 'bastion', 'firewall' ]: if (deployHub) {
  name: 'T01-vnet-H01-${n}-pip'
  location: location
  sku: { name: 'Standard' }
  properties: { publicIPAllocationMethod: 'Static' }
}]

resource bastion 'Microsoft.Network/bastionHosts@2024-05-01' = if (deployHub) {
  name: 'T01-vnet-H01-Bastion'
  location: location
  sku: { name: 'Basic' }
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig'
        properties: {
          subnet: { id: resourceId('Microsoft.Network/virtualNetworks/subnets', 'T01-vnet-H01', 'AzureBastionSubnet') }
          publicIPAddress: { id: publicIp[0].id }
        }
      }
    ]
  }
  dependsOn: [ hub ]
}

resource firewall 'Microsoft.Network/azureFirewalls@2024-05-01' = if (deployHub) {
  name: 'T01-vnet-H01-Firewall'
  location: location
  properties: {
    sku: { name: 'AZFW_VNet', tier: 'Standard' }
    ipConfigurations: [
      {
        name: 'ipconfig'
        properties: {
          subnet: { id: resourceId('Microsoft.Network/virtualNetworks/subnets', 'T01-vnet-H01', 'AzureFirewallSubnet') }
          publicIPAddress: { id: publicIp[1].id }
        }
      }
    ]
  }
  dependsOn: [ hub ]
}

@description('Next hop for the routing configuration of Network Manager.')
output firewallPrivateIp string = deployHub ? firewall!.properties.ipConfigurations[0].properties.privateIPAddress : ''
