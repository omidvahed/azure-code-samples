using './network.bicep'

param deployHub = false
param adminPassword = readEnvironmentVariable('VM_ADMIN_PASSWORD')
param spokes = [
  { name: 'T01-vnet-p02', addressPrefix: '10.32.0.0/16', subnetName: 'T01-sub-p02', subnetPrefix: '10.32.1.0/24', vmName: 'T01-vm-p02' }
  { name: 'T01-vnet-np01', addressPrefix: '172.19.0.0/16', subnetName: 'T01-sub-np01', subnetPrefix: '172.19.1.0/24', vmName: 'T01-vm-np01' }
]
