using './network.bicep'

param deployHub = true
param adminPassword = readEnvironmentVariable('VM_ADMIN_PASSWORD')
param spokes = [
  { name: 'T01-vnet-p01', addressPrefix: '10.31.0.0/16', subnetName: 'T01-sub-p01', subnetPrefix: '10.31.1.0/24', vmName: 'T01-vm-p01' }
  { name: 'T01-vnet-np01', addressPrefix: '172.18.0.0/16', subnetName: 'T01-sub-np01', subnetPrefix: '172.18.1.0/24', vmName: 'T01-vm-np01' }
]
