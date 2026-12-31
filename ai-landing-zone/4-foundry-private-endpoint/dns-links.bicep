param zoneName string
param vnetIds array

resource zone 'Microsoft.Network/privateDnsZones@2024-06-01' existing = {
  name: zoneName
}

resource link 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for id in vnetIds: {
  parent: zone
  name: 'link-${uniqueString(id)}'
  location: 'global'
  properties: {
    registrationEnabled: false
    virtualNetwork: { id: id }
  }
}]
