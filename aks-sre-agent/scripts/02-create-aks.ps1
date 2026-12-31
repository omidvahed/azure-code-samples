. (Join-Path $PSScriptRoot '00-variables.ps1')

$Vnet = az network vnet list --resource-group $ResourceGroup --query "[?name=='$VnetName'].name" --output tsv
if (-not $Vnet) {
    az network vnet create `
        --resource-group $ResourceGroup `
        --name $VnetName `
        --location $Location `
        --address-prefixes 10.40.0.0/16 `
        --subnet-name $SubnetName `
        --subnet-prefixes 10.40.1.0/24 `
        --tags $Tags `
        --output none
    if ($LASTEXITCODE -ne 0) { throw 'Virtual network creation failed.' }
}
$SubnetId = az network vnet subnet show `
    --resource-group $ResourceGroup --vnet-name $VnetName --name $SubnetName `
    --query id --output tsv

$Workspaces = @(az monitor log-analytics workspace list --resource-group $ResourceGroup --query '[].id' --output tsv)
if ($Workspaces.Count -ne 1) { throw 'Expected exactly one Log Analytics workspace in the lab group.' }

$Cluster = az aks list --resource-group $ResourceGroup --query "[?name=='$ClusterName'].name" --output tsv
if (-not $Cluster) {
    # --no-wait keeps the deployment running in Azure if Cloud Shell disconnects.
    az aks create `
        --resource-group $ResourceGroup `
        --name $ClusterName `
        --location $Location `
        --kubernetes-version $KubernetesVersion `
        --tier free `
        --nodepool-name system `
        --node-count 2 `
        --node-vm-size $NodeSize `
        --network-plugin azure `
        --network-plugin-mode overlay `
        --network-dataplane cilium `
        --pod-cidr 10.244.0.0/16 `
        --service-cidr 10.96.0.0/16 `
        --dns-service-ip 10.96.0.10 `
        --vnet-subnet-id $SubnetId `
        --node-resource-group $NodeResourceGroup `
        --enable-managed-identity `
        --enable-aad `
        --enable-azure-rbac `
        --enable-addons monitoring `
        --workspace-resource-id $Workspaces[0] `
        --auto-upgrade-channel none `
        --node-os-upgrade-channel None `
        --no-ssh-key `
        --tags $Tags `
        --no-wait `
        --output none
    if ($LASTEXITCODE -ne 0) { throw 'AKS create request failed.' }
}

az aks wait --resource-group $ResourceGroup --name $ClusterName --created --interval 30 --timeout 2400
if ($LASTEXITCODE -ne 0) { throw 'AKS did not reach a created state.' }

# --attach-acr is rejected together with --no-wait, so the pull permission is granted afterwards.
az aks update `
    --resource-group $ResourceGroup `
    --name $ClusterName `
    --attach-acr $RegistryName `
    --output none
if ($LASTEXITCODE -ne 0) { throw 'Registry attachment failed.' }

# System pools only accept maxUnavailable 0, so a zero-surge upgrade is rejected; automatic upgrades stay off instead.

az aks show --resource-group $ResourceGroup --name $ClusterName --query '{
    state:provisioningState,
    version:currentKubernetesVersion,
    tier:sku.tier,
    plugin:networkProfile.networkPlugin,
    pluginMode:networkProfile.networkPluginMode,
    dataplane:networkProfile.networkDataplane,
    policy:networkProfile.networkPolicy,
    podCidr:networkProfile.podCidr,
    serviceCidr:networkProfile.serviceCidr,
    azureRbac:aadProfile.enableAzureRbac,
    nodeResourceGroup:nodeResourceGroup,
    upgrade:agentPoolProfiles[0].upgradeSettings
}' --output json

az aks get-credentials `
    --resource-group $ResourceGroup `
    --name $ClusterName `
    --admin `
    --overwrite-existing `
    --output none
if ($LASTEXITCODE -ne 0) { throw 'Could not retrieve cluster credentials.' }

kubectl get nodes --output wide
