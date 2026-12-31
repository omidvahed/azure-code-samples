using './network.bicep'

param deployHub = false
param adminPassword = readEnvironmentVariable('VM_ADMIN_PASSWORD')
param spokes = [
  { name: 'T02-vnet-p01', addressPrefix: '10.21.0.0/16', subnetName: 'T02-sub-p01', subnetPrefix: '10.21.1.0/24', vmName: 'T02-vm-p01' }
  { name: 'T02-vnet-np01', addressPrefix: '172.21.0.0/16', subnetName: 'T02-sub-np01', subnetPrefix: '172.21.1.0/24', vmName: 'T02-vm-np01' }
]
