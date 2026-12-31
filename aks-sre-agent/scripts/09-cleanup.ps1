. (Join-Path $PSScriptRoot '00-variables.ps1')

# Deleting the agent ends its always-on billing; stopping it does not.
$AgentId = az resource list --resource-group $ResourceGroup `
    --resource-type 'Microsoft.App/agents' --query '[0].id' --output tsv
if ($AgentId) {
    az resource delete --ids $AgentId
}

# Deleting the lab group also removes the AKS-managed node resource group.
az group delete --name $ResourceGroup --yes --no-wait

Write-Output 'Deletion requested. Re-run the checks below until both return false.'
az group exists --name $ResourceGroup
az group exists --name $NodeResourceGroup
