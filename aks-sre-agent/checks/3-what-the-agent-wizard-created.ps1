# Read-only: what the SRE Agent wizard created, its workspace and the rights of its identity.
# Set $ResourceGroup first.

$Resources = @(az resource list --resource-group $ResourceGroup --output json |
    ConvertFrom-Json)
if ($LASTEXITCODE -ne 0) { throw 'Resource inventory failed' }
 
$Resources | Select-Object name, type, location

$Workspaces = @($Resources | Where-Object {
    $_.type -eq 'Microsoft.OperationalInsights/workspaces'
})
if ($Workspaces.Count -ne 1) { throw 'Review the workspace inventory before continuing' }
$WorkspaceName = $Workspaces[0].name
 
az monitor log-analytics workspace show `
    --resource-group $ResourceGroup `
    --workspace-name $WorkspaceName `
    --query '{name:name,region:location,retention:retentionInDays,dailyCapGb:workspaceCapping.dailyQuotaGb,state:provisioningState}' `
    --output json
if ($LASTEXITCODE -ne 0) { throw 'Workspace readback failed' }

$Identities = @($Resources | Where-Object {
    $_.type -eq 'Microsoft.ManagedIdentity/userAssignedIdentities'
})
if ($Identities.Count -ne 1) { throw 'Review the identity inventory before continuing' }
 
$Identity = az identity show --ids $Identities[0].id --output json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'Identity lookup failed' }
$Assignments = @(az role assignment list --all --output json | ConvertFrom-Json)
if ($LASTEXITCODE -ne 0) { throw 'Role assignment lookup failed' }
 
$Assignments |
    Where-Object { $_.principalId -eq $Identity.principalId } |
    Select-Object roleDefinitionName, scope
