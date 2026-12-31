<#
.SYNOPSIS
This PowerShell script creates remediation tasks for all non-compliant resources in the current
Entra ID tenant.

.DESCRIPTION
The New-AzRemediationTasks.ps1 PowerShell creates remediation tasks for all non-compliant resources
in the current Entra ID tenant. If one or multiple remediation tasks fail, their respective objects are
added to a PowerShell variable that is outputted for later use in the Azure DevOps Pipeline.

.PARAMETER PacEnvironmentSelector
Defines which Policy as Code (PAC) environment we are using, if omitted, the script prompts for a value. The values are read from `$DefinitionsRootFolder/global-settings.jsonc.

.PARAMETER DefinitionsRootFolder
Definitions folder path. Defaults to environment variable `$env:PAC_DEFINITIONS_FOLDER or './Definitions'.

.PARAMETER Interactive
Set to false if used non-interactive

.PARAMETER OnlyCheckManagedAssignments
Include non-compliance data only for Policy assignments owned by this Policy as Code repo

.PARAMETER PolicyDefinitionFilter
Filter by Policy definition names (array) or ids (array).

.PARAMETER PolicySetDefinitionFilter
Filter by Policy Set definition names (array) or ids (array).

.PARAMETER PolicyAssignmentFilter
Filter by Policy Assignment names (array) or ids (array).

.PARAMETER PolicyEffectFilter
Filter by Policy effect (array).

.EXAMPLE
New-AzRemediationTasks.ps1 -PacEnvironmentSelector "dev"

.EXAMPLE
New-AzRemediationTasks.ps1 -PacEnvironmentSelector "dev" -DefinitionsRootFolder "C:\git\policy-as-code\Definitions"

.EXAMPLE
New-AzRemediationTasks.ps1 -PacEnvironmentSelector "dev" -DefinitionsRootFolder "C:\git\policy-as-code\Definitions" -Interactive $false

.EXAMPLE
New-AzRemediationTasks.ps1 -PacEnvironmentSelector "dev" -DefinitionsRootFolder "C:\git\policy-as-code\Definitions" -OnlyCheckManagedAssignments

.EXAMPLE
New-AzRemediationTasks.ps1 -PacEnvironmentSelector "dev" -DefinitionsRootFolder "C:\git\policy-as-code\Definitions" -PolicyDefinitionFilter "Require tag 'Owner' on resource groups" -PolicySetDefinitionFilter "Require tag 'Owner' on resource groups" -PolicyAssignmentFilter "Require tag 'Owner' on resource groups"

.INPUTS
None.

.OUTPUTS
The New-AzRemediationTasks.ps1 PowerShell script outputs multiple string values for logging purposes, a JSON
string containing all the failed Remediation Tasks and a boolean value, both of which are used in a later stage
of the Azure DevOps Pipeline.

.LINK
https://learn.microsoft.com/en-us/azure/governance/policy/concepts/remediation-structure
https://docs.microsoft.com/en-us/azure/governance/policy/how-to/remediate-resources
https://azure.github.io/enterprise-azure-policy-as-code/operational-scripts/#build-policyassignmentdocumentationps1
#>

[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [parameter(Mandatory = $false, HelpMessage = "Defines which Policy as Code (PAC) environment we are using, if omitted, the script prompts for a value. The values are read from `$DefinitionsRootFolder/global-settings.jsonc.", Position = 0)]
    [string] $PacEnvironmentSelector,

    [Parameter(Mandatory = $false, HelpMessage = "Definitions folder path. Defaults to environment variable `$env:PAC_DEFINITIONS_FOLDER or './Definitions'.")]
    [string]$DefinitionsRootFolder,

    [Parameter(Mandatory = $false, HelpMessage = "Set to false if used non-interactive")]
    [bool] $Interactive = $true,

    [Parameter(Mandatory = $false, HelpMessage = "Create remediation task only for Policy assignments owned by this Policy as Code repo")]
    [switch] $OnlyCheckManagedAssignments,

    [Parameter(Mandatory = $false, HelpMessage = "Filter by Policy definition names or ids")]
    [string[]] $PolicyDefinitionFilter = $null,

    [Parameter(Mandatory = $false, HelpMessage = "Filter by Policy Set definition names or ids")]
    [string[]] $PolicySetDefinitionFilter = $null,

    [Parameter(Mandatory = $false, HelpMessage = "Filter by Policy Assignment names or ids")]
    [string[]] $PolicyAssignmentFilter = $null,

    [Parameter(Mandatory = $false, HelpMessage = "Filter by Policy Effect")]
    [string[]] $PolicyEffectFilter = $null,

    [Parameter(Mandatory = $false, HelpMessage = "Do not wait for the tasks to complete")]
    [switch] $NoWait,
    
    [Parameter(Mandatory = $false, HelpMessage = "Used to output the remediation tasks that would occur if 'New-AzRemediationTasks' runs.")]
    [switch] $TestRun,
    
    [Parameter(Mandatory = $false, HelpMessage = "Used to only run remediation tasks against policy assignments that have enforcement mode set to 'Default'")]
    [switch] $OnlyDefaultEnforcementMode,

    [Parameter(Mandatory = $false, HelpMessage = "Path to the Lighthouse sanity report JSON published by the audit stage.")]
    [string] $LighthouseSanityReportPath,

    [Parameter(Mandatory = $false, HelpMessage = "Policy assignment name used for the Lighthouse fallback remediation.")]
    [string] $LighthousePolicyAssignmentName = 'Deploy-AzureLighthouse',

    [Parameter(Mandatory = $false, HelpMessage = "If set, the script fails (non-zero exit) when one or more remediation tasks cannot be created.")]
    [switch] $FailOnRemediationCreateError
)

# Dot Source Helper Scripts
. "$PSScriptRoot/../Helpers/Add-HelperScripts.ps1"

function Get-ManagementGroupNameFromScope {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $Scope
    )

    if ([string]::IsNullOrWhiteSpace($Scope)) {
        return $null
    }

    $m = [regex]::Match($Scope, "(?i)/managementGroups/([^/]+)")
    if ($m.Success) {
        return $m.Groups[1].Value
    }

    return $null
}

function Get-ManagementGroupNameFromId {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $ManagementGroupId
    )

    if ([string]::IsNullOrWhiteSpace($ManagementGroupId)) {
        return $null
    }

    $m = [regex]::Match($ManagementGroupId, "(?i)/providers/Microsoft\.Management/managementGroups/([^/]+)")
    if ($m.Success) {
        return $m.Groups[1].Value
    }

    return $null
}

function Get-ManagementGroupParentId {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $ManagementGroupName
    )

    $apiVersion = '2020-05-01'
    $path = "/providers/Microsoft.Management/managementGroups/${ManagementGroupName}?api-version=$apiVersion"
    $resp = Invoke-AzRestMethod -Method GET -Path $path -ErrorAction Stop
    $obj = $resp.Content | ConvertFrom-Json -Depth 20
    return $obj.properties.details.parent.id
}

function Get-MgNameFromPolicyAssignmentId {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $PolicyAssignmentId
    )

    if ([string]::IsNullOrWhiteSpace($PolicyAssignmentId)) { return $null }
    $m = [regex]::Match($PolicyAssignmentId, "(?i)/managementGroups/([^/]+)/providers/Microsoft\.Authorization/policyAssignments/")
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function Get-PolicyInsightsMgRegistrationState {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $ManagementGroupName
    )

    $apiVersion = '2020-05-01'
    $path = "/providers/Microsoft.Management/managementGroups/$ManagementGroupName/providers/Microsoft.PolicyInsights?api-version=$apiVersion"
    $resp = Invoke-AzRestMethod -Method GET -Path $path -ErrorAction Stop
    $obj = $resp.Content | ConvertFrom-Json -Depth 10
    if ($obj.properties -and $obj.properties.registrationState) {
        return $obj.properties.registrationState
    }
    if ($obj.registrationState) {
        return $obj.registrationState
    }
    return $null
}

function Ensure-PolicyInsightsRegisteredForManagementGroup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $ManagementGroupName,

        [Parameter(Mandatory = $false)]
        [int] $TimeoutSeconds = 300
    )

    $apiVersion = '2020-05-01'
    $registerPath = "/providers/Microsoft.Management/managementGroups/$ManagementGroupName/providers/Microsoft.PolicyInsights/register?api-version=$apiVersion"

    $state = $null
    try {
        $state = Get-PolicyInsightsMgRegistrationState -ManagementGroupName $ManagementGroupName
    }
    catch {
        Write-Verbose "PolicyInsights registration state query failed for MG '$ManagementGroupName': $($_.Exception.Message)"
    }

    if ($state -eq 'Registered') {
        Write-Information "  ✓ Management group '$ManagementGroupName' already registered to Microsoft.PolicyInsights"
        return
    }

    Write-Information "  • Registering management group '$ManagementGroupName' to Microsoft.PolicyInsights (current state: '$state')"
    $null = Invoke-AzRestMethod -Method POST -Path $registerPath -ErrorAction Stop

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $unknownStateStopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($stopwatch.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        Start-Sleep -Seconds 10
        $state = Get-PolicyInsightsMgRegistrationState -ManagementGroupName $ManagementGroupName
        if ($state -eq 'Registered') {
            Write-Information "  ✓ Management group '$ManagementGroupName' registered to Microsoft.PolicyInsights"
            return
        }

        # Some tenants/APIs intermittently return an empty registrationState even after a register POST.
        # Waiting the full timeout just slows remediation runs without improving outcomes.
        if ([string]::IsNullOrWhiteSpace($state) -and $unknownStateStopwatch.Elapsed.TotalSeconds -ge 30) {
            Write-Information "  WARNING: Management group '$ManagementGroupName' PolicyInsights registrationState remained empty after register; continuing without confirmation."
            return
        }
        Write-Verbose "MG '$ManagementGroupName' registrationState = '$state' (waiting...)"
    }

    Write-Information "  WARNING: Timed out after $TimeoutSeconds seconds waiting for management group '$ManagementGroupName' to register to Microsoft.PolicyInsights (last state: '$state'). Continuing without confirmation."
    return
}

function Ensure-PolicyInsightsRegisteredForScopeTree {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string[]] $Scopes
    )

    $mgNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($s in $Scopes) {
        $mg = Get-ManagementGroupNameFromScope -Scope $s
        if ($mg) {
            $null = $mgNames.Add($mg)
        }
    }

    if ($mgNames.Count -eq 0) {
        return
    }

    Write-Information ""
    Write-Information "▶ Ensuring Microsoft.PolicyInsights is registered for management group scopes"
    Write-Information "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    foreach ($mg in $mgNames) {
        # Register the MG and its ancestor chain (error message mentions ancestors may also need registration)
        $chain = [System.Collections.Generic.List[string]]::new()
        $current = $mg
        while ($current) {
            if ($chain -contains $current) { break }
            $chain.Add($current)
            $parentId = $null
            try {
                $parentId = Get-ManagementGroupParentId -ManagementGroupName $current
            }
            catch {
                Write-Verbose "Failed to retrieve parent for MG '$current': $($_.Exception.Message)"
            }
            $current = $null
            if ($parentId) {
                $current = Get-ManagementGroupNameFromId -ManagementGroupId $parentId
            }
        }

        foreach ($mgToRegister in $chain) {
            Ensure-PolicyInsightsRegisteredForManagementGroup -ManagementGroupName $mgToRegister
        }
    }
}

function Add-LighthouseFallbackRemediationEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable] $CollatedByAssignmentId,

        [Parameter(Mandatory = $true)]
        [psobject] $PacEnvironment,

        [Parameter(Mandatory = $false)]
        [string] $SanityReportPath,

        [Parameter(Mandatory = $true)]
        [string] $PolicyAssignmentName
    )

    if ([string]::IsNullOrWhiteSpace($SanityReportPath)) {
        Write-Information "No Lighthouse sanity report path provided - skipping targeted Lighthouse remediation fallback"
        return $false
    }

    if (-not (Test-Path -Path $SanityReportPath)) {
        Write-Information "Lighthouse sanity report not found at '$SanityReportPath' - skipping targeted Lighthouse remediation fallback"
        return $false
    }

    $report = Get-Content -Path $SanityReportPath -Raw | ConvertFrom-Json -Depth 50
    $needsRemediationStatuses = @(
        'no-existing-registration',
        'foreign-registration-only',
        'multiple-tenant-registrations',
        'tenant-registration-name-mismatch',
        'principal-or-jit-drift'
    )

    $matchingResults = @($report.results | Where-Object { $needsRemediationStatuses -contains [string]$_.status })
    if ($matchingResults.Count -eq 0) {
        Write-Information "Lighthouse sanity report indicates no targeted remediation fallback is needed"
        return $false
    }

    $subscriptionIds = @($matchingResults | ForEach-Object { [string]$_.subscriptionId } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object -Unique)
    if ($subscriptionIds.Count -eq 0) {
        Write-Information "Lighthouse sanity report did not include any subscription IDs - skipping targeted Lighthouse remediation fallback"
        return $false
    }

    $policyAssignmentId = "$($PacEnvironment.deploymentRootScope)/providers/Microsoft.Authorization/policyAssignments/$PolicyAssignmentName"

    foreach ($subscriptionId in $subscriptionIds) {
        $taskName = "$PolicyAssignmentName-$subscriptionId-$(New-Guid)"
        $subscriptionScope = "/subscriptions/$subscriptionId"
        $parametersSplat = [ordered]@{
            Name                    = $taskName
            Scope                   = $subscriptionScope
            PolicyAssignmentId      = $policyAssignmentId
            ResourceDiscoveryMode   = 'ReEvaluateCompliance'
            ResourceCount           = 50000
            ParallelDeploymentCount = 30
        }

        $key = "$policyAssignmentId|$subscriptionId"
        $CollatedByAssignmentId[$key] = @{
            policyAssignmentId          = $policyAssignmentId
            policyAssignmentName        = $PolicyAssignmentName
            shortScope                  = $subscriptionScope
            policyDefinitionReferenceId = ''
            category                    = '|lighthouse|'
            policyDefinitionName        = 'Deploy Azure Lighthouse'
            policyDefinitionAction      = 'deployifnotexists'
            subscriptionId              = $subscriptionId
            subscriptionIds             = @($subscriptionId)
            resourceCount               = 1
            parametersSplat             = $parametersSplat
        }
    }

    Write-Information "Targeted Lighthouse remediation fallback queued for assignment '$PolicyAssignmentName' based on sanity statuses: $((@($matchingResults.status | Sort-Object -Unique)) -join ', ')"
    return $true
}

function Ensure-SubscriptionResourceProviderRegistered {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $SubscriptionId,

        [Parameter(Mandatory = $true)]
        [string] $ProviderNamespace,

        [Parameter(Mandatory = $false)]
        [int] $TimeoutSeconds = 300
    )

    if ([string]::IsNullOrWhiteSpace($SubscriptionId) -or [string]::IsNullOrWhiteSpace($ProviderNamespace)) {
        return
    }

    try {
        $null = Set-AzContext -SubscriptionId $SubscriptionId -ErrorAction Stop
        $prov = Get-AzResourceProvider -ProviderNamespace $ProviderNamespace -ErrorAction Stop
        $state = $prov.RegistrationState | Select-Object -First 1
        if ($state -eq 'Registered') {
            Write-Verbose "Subscription '$SubscriptionId' already registered to $ProviderNamespace"
            return
        }

        Write-Information "  • Registering subscription '$SubscriptionId' to $ProviderNamespace (current state: '$state')"
        $null = Register-AzResourceProvider -ProviderNamespace $ProviderNamespace -ErrorAction Stop

        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        while ($stopwatch.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
            Start-Sleep -Seconds 10
            $prov = Get-AzResourceProvider -ProviderNamespace $ProviderNamespace -ErrorAction Stop
            $state = $prov.RegistrationState | Select-Object -First 1
            if ($state -eq 'Registered') {
                Write-Information "  ✓ Subscription '$SubscriptionId' registered to $ProviderNamespace"
                return
            }
            Write-Verbose "Subscription '$SubscriptionId' $ProviderNamespace registrationState = '$state' (waiting...)"
        }

        throw "Timed out after $TimeoutSeconds seconds waiting for subscription '$SubscriptionId' to register to $ProviderNamespace (last state: '$state')."
    }
    catch {
        Write-Information "  WARNING: Failed to ensure $ProviderNamespace registration for subscription '$SubscriptionId': $($_.Exception.Message)"
    }
}

function Get-PolicyAssignmentPrincipalId {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $PolicyAssignmentId,

        [Parameter(Mandatory = $true)]
        [psobject] $PacEnvironment
    )

    if (-not $script:PolicyAssignmentPrincipalIdCache) {
        $script:PolicyAssignmentPrincipalIdCache = @{}
    }

    if ($script:PolicyAssignmentPrincipalIdCache.ContainsKey($PolicyAssignmentId)) {
        return $script:PolicyAssignmentPrincipalIdCache[$PolicyAssignmentId]
    }

    $policyAssignment = Get-AzPolicyAssignmentRestMethod -AssignmentId $PolicyAssignmentId -ApiVersion $PacEnvironment.apiVersions.policyAssignments
    $identity = $policyAssignment.identity
    $principalId = $null

    if ($identity -and $identity.type -ne 'None') {
        if ($identity.type -eq 'SystemAssigned') {
            $principalId = [string] $identity.principalId
        }
        else {
            $userAssignedIdentityId = @($identity.userAssignedIdentities.PSObject.Properties.Name | Where-Object { $_ }) | Select-Object -First 1
            if ($userAssignedIdentityId) {
                $principalId = [string] $identity.userAssignedIdentities.$userAssignedIdentityId.principalId
            }
        }
    }

    $script:PolicyAssignmentPrincipalIdCache[$PolicyAssignmentId] = $principalId
    return $principalId
}

function Get-RoleAssignmentsForPrincipalAtScope {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $PrincipalId,

        [Parameter(Mandatory = $true)]
        [string] $Scope
    )

    if ([string]::IsNullOrWhiteSpace($PrincipalId) -or [string]::IsNullOrWhiteSpace($Scope)) {
        return @()
    }

    try {
        $assignments = Get-AzRoleAssignment -ObjectId $PrincipalId -Scope $Scope -ErrorAction Stop
        return @($assignments)
    }
    catch {
        Write-Verbose "Failed to query role assignments for principal '$PrincipalId' at scope '$Scope': $($_.Exception.Message)"
        return @()
    }
}

function Test-PrincipalHasRoleAtScope {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $PrincipalId,

        [Parameter(Mandatory = $true)]
        [string] $Scope,

        [Parameter(Mandatory = $true)]
        [string] $RoleDefinitionId
    )

    $normalizedRoleDefinitionId = [string] $RoleDefinitionId
    if ($normalizedRoleDefinitionId -notmatch '(?i)^/providers/Microsoft\.Authorization/roleDefinitions/') {
        $normalizedRoleDefinitionId = "/providers/Microsoft.Authorization/roleDefinitions/$normalizedRoleDefinitionId"
    }

    $roleDefinitionGuid = ($normalizedRoleDefinitionId -split '/')[-1]
    $assignments = Get-RoleAssignmentsForPrincipalAtScope -PrincipalId $PrincipalId -Scope $Scope
    foreach ($assignment in $assignments) {
        $assignmentRoleDefinitionId = [string] $assignment.RoleDefinitionId
        if ([string]::IsNullOrWhiteSpace($assignmentRoleDefinitionId) -and $assignment.Properties) {
            $assignmentRoleDefinitionId = [string] $assignment.Properties.RoleDefinitionId
        }
        if ([string]::IsNullOrWhiteSpace($assignmentRoleDefinitionId)) {
            continue
        }
        if ($assignmentRoleDefinitionId -match [regex]::Escape($roleDefinitionGuid)) {
            return $true
        }
    }

    return $false
}

function Wait-ForPrincipalRolesAtScope {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $PrincipalId,

        [Parameter(Mandatory = $true)]
        [string] $Scope,

        [Parameter(Mandatory = $true)]
        [string[]] $RoleDefinitionIds,

        [Parameter(Mandatory = $false)]
        [int] $TimeoutSeconds = 120
    )

    $requiredRoleDefinitionIds = @($RoleDefinitionIds | Where-Object { -not [string]::IsNullOrWhiteSpace([string] $_) } | Sort-Object -Unique)
    if ($requiredRoleDefinitionIds.Count -eq 0) {
        return $true
    }

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($stopwatch.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        $missingRoleDefinitionIds = @()
        foreach ($roleDefinitionId in $requiredRoleDefinitionIds) {
            if (-not (Test-PrincipalHasRoleAtScope -PrincipalId $PrincipalId -Scope $Scope -RoleDefinitionId $roleDefinitionId)) {
                $missingRoleDefinitionIds += $roleDefinitionId
            }
        }

        if ($missingRoleDefinitionIds.Count -eq 0) {
            return $true
        }

        Write-Information "DEBUG: Waiting for remediation identity roles to propagate on scope '$Scope'. Missing roles: $($missingRoleDefinitionIds -join ', ')"
        Start-Sleep -Seconds 10
    }

    return $false
}

function Ensure-RemediationIdentityRoleAssignments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable] $RemediationEntry,

        [Parameter(Mandatory = $true)]
        [psobject] $PacEnvironment
    )

    $policyAssignmentId = [string] $RemediationEntry.policyAssignmentId
    if ([string]::IsNullOrWhiteSpace($policyAssignmentId)) {
        return
    }

    $category = [string] $RemediationEntry.category
    $policyDefinitionId = [string] $RemediationEntry.policyDefinitionId
    if (($category -notmatch '(?i)lighthouse') -and ($policyDefinitionId -notmatch '(?i)deploy-azurelighthouse')) {
        return
    }

    $mgName = Get-MgNameFromPolicyAssignmentId -PolicyAssignmentId $policyAssignmentId
    if (-not $mgName) {
        return
    }

    $managementGroupScope = "/providers/Microsoft.Management/managementGroups/$mgName"

    $requiredRoleDefinitionIds = @(
        $RemediationEntry.requiredRoleDefinitionIds |
            Where-Object { -not [string]::IsNullOrWhiteSpace([string] $_) } |
            Sort-Object -Unique
    )
    if ($requiredRoleDefinitionIds.Count -eq 0) {
        return
    }

    try {
        $principalId = Get-PolicyAssignmentPrincipalId -PolicyAssignmentId $policyAssignmentId -PacEnvironment $PacEnvironment
        if ([string]::IsNullOrWhiteSpace($principalId)) {
            Write-Information "WARNING: Could not resolve a managed identity principalId for policy assignment '$policyAssignmentId'."
            return
        }

        Write-Information "DEBUG: Ensuring remediation identity roles for assignment '$($RemediationEntry.policyAssignmentName)' (principalId '$principalId') at management group scope '$managementGroupScope'"
        foreach ($roleDefinitionId in $requiredRoleDefinitionIds) {
            if (Test-PrincipalHasRoleAtScope -PrincipalId $principalId -Scope $managementGroupScope -RoleDefinitionId $roleDefinitionId) {
                Write-Information "DEBUG: Remediation identity already has role '$roleDefinitionId' on scope '$managementGroupScope'"
                continue
            }

            $roleAssignment = @{
                assignmentId          = $policyAssignmentId
                assignmentDisplayName = $RemediationEntry.policyAssignmentName
                roleDisplayName       = $roleDefinitionId
                scope                 = $managementGroupScope
                properties            = @{
                    roleDefinitionId = $roleDefinitionId
                    principalId      = $principalId
                    principalType    = 'ServicePrincipal'
                    description      = "Policy Assignment '$policyAssignmentId': remediation preflight role assignment required by Policy, deployed by: '$($PacEnvironment.deployedBy)'"
                }
            }
            Set-AzRoleAssignmentRestMethod -RoleAssignment $roleAssignment -PacEnvironment $PacEnvironment
        }

        $rolesAvailable = Wait-ForPrincipalRolesAtScope -PrincipalId $principalId -Scope $managementGroupScope -RoleDefinitionIds $requiredRoleDefinitionIds
        if (-not $rolesAvailable) {
            throw "Managed identity '$principalId' is still missing required remediation roles on scope '$managementGroupScope' after waiting for propagation."
        }
    }
    catch {
        throw "Failed to ensure remediation identity role assignments for '$policyAssignmentId': $($_.Exception.Message)"
    }
}

function Get-PolicyDeploymentResourceIdsFromObject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object] $InputObject
    )

    if ($null -eq $InputObject) {
        return @()
    }

    $json = $null
    try {
        $json = $InputObject | ConvertTo-Json -Depth 99 -Compress
    }
    catch {
        $json = $InputObject.ToString()
    }

    if ([string]::IsNullOrWhiteSpace($json)) {
        return @()
    }

    $pattern = '(?i)/subscriptions/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/providers/Microsoft\\.Resources/deployments/PolicyDeployment_[0-9]+'
    $matches = [regex]::Matches($json, $pattern)
    if (-not $matches -or $matches.Count -eq 0) {
        return @()
    }

    $ids = $matches | ForEach-Object { $_.Value }
    return $ids | Select-Object -Unique
}

function Get-ArmDeploymentByResourceId {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $DeploymentResourceId
    )

    $apiVersion = '2021-04-01'
    $path = "${DeploymentResourceId}?api-version=$apiVersion"
    $resp = Invoke-AzRestMethod -Method GET -Path $path -ErrorAction Stop
    return $resp.Content | ConvertFrom-Json -Depth 99
}

function Get-ArmDeploymentOperationsByResourceId {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $DeploymentResourceId
    )

    $apiVersion = '2021-04-01'
    $path = "$DeploymentResourceId/operations?api-version=$apiVersion"
    $resp = Invoke-AzRestMethod -Method GET -Path $path -ErrorAction Stop
    $obj = $resp.Content | ConvertFrom-Json -Depth 99
    if ($obj -and $obj.value) {
        return $obj.value
    }
    return @()
}

function Find-ArmDeploymentResourceIdsByName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $SubscriptionId,

        [Parameter(Mandatory = $true)]
        [string] $DeploymentName,

        [Parameter(Mandatory = $false)]
        [int] $MaxResults = 5
    )

    if ([string]::IsNullOrWhiteSpace($SubscriptionId) -or [string]::IsNullOrWhiteSpace($DeploymentName)) {
        return @()
    }

    try {
        # Search deployments across all scopes (subscription + RG) within the subscription
        $q = @"
resources
| where subscriptionId =~ '$SubscriptionId'
| where type =~ 'microsoft.resources/deployments'
| where name == '$DeploymentName'
| project id
"@

        $results = Search-AzGraph -Query $q -Subscription $SubscriptionId -First 50 -ErrorAction Stop
        if (-not $results) {
            return @()
        }
        $ids = $results | ForEach-Object { $_.id } | Where-Object { $_ } | Select-Object -Unique
        return $ids | Select-Object -First $MaxResults
    }
    catch {
        Write-Verbose "Azure Resource Graph search for deployment '$DeploymentName' failed: $($_.Exception.Message)"
        return @()
    }
}

function Write-ArmDeploymentErrorDetails {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $DeploymentResourceId
    )

    try {
        $d = Get-ArmDeploymentByResourceId -DeploymentResourceId $DeploymentResourceId
        $name = $d.name
        $state = $d.properties.provisioningState
        $ts = $d.properties.timestamp

        Write-Information "\tUnderlying deployment: $name (state: $state, timestamp: $ts)"

        $err = $d.properties.error
        if ($err) {
            $errCode = $err.code
            $errMsg = $err.message
            if (-not $errMsg -and $err.details -and $err.details[0] -and $err.details[0].message) {
                $errMsg = $err.details[0].message
            }
            Write-Information "\tDeployment error: $errCode - $errMsg"
        }
        else {
            Write-Information "\tDeployment error: (no top-level error payload; checking deployment operations...)"
        }

        $ops = Get-ArmDeploymentOperationsByResourceId -DeploymentResourceId $DeploymentResourceId
        if ($ops -and $ops.Count -gt 0) {
            $failedOps = $ops | Where-Object { $_.properties -and $_.properties.provisioningState -eq 'Failed' }
            if (-not $failedOps -or $failedOps.Count -eq 0) {
                $failedOps = $ops | Where-Object { $_.properties -and $_.properties.statusMessage -and ($_.properties.statusMessage.error -or $_.properties.statusMessage.message) }
            }
            $failedOps = $failedOps | Select-Object -First 5
            foreach ($op in $failedOps) {
                $target = $op.properties.targetResource
                $targetId = $null
                $targetType = $null
                if ($target) {
                    $targetId = $target.id
                    $targetType = $target.resourceType
                }
                $sm = $op.properties.statusMessage
                $opErr = $null
                if ($sm -and $sm.error) {
                    $opErr = $sm.error
                }
                if ($opErr) {
                    $code = $opErr.code
                    $msg = $opErr.message
                    Write-Information "\tOperation failed: $targetType $targetId"
                    Write-Information "\tOperation error: $code - $msg"
                }
                elseif ($sm -and $sm.message) {
                    Write-Information "\tOperation message: $($sm.message)"
                }
            }
        }
    }
    catch {
        $msg = $_.Exception.Message

        # If the deployment isn't found at the provided scope, it may actually exist at RG scope.
        if ($msg -match '(?i)DeploymentNotFound|could not be found') {
            $m = [regex]::Match($DeploymentResourceId, '(?i)/subscriptions/([^/]+)/providers/Microsoft\\.Resources/deployments/([^/?]+)')
            if ($m.Success) {
                $subId = $m.Groups[1].Value
                $depName = $m.Groups[2].Value
                $altIds = Find-ArmDeploymentResourceIdsByName -SubscriptionId $subId -DeploymentName $depName
                if ($altIds -and $altIds.Count -gt 0) {
                    foreach ($alt in $altIds) {
                        Write-Information "\tDeployment id '$DeploymentResourceId' not found; found alternate deployment id: $alt"
                        # Retry with the discovered id
                        try {
                            $d2 = Get-ArmDeploymentByResourceId -DeploymentResourceId $alt
                            $name2 = $d2.name
                            $state2 = $d2.properties.provisioningState
                            $ts2 = $d2.properties.timestamp
                            Write-Information "\tUnderlying deployment: $name2 (state: $state2, timestamp: $ts2)"
                            $err2 = $d2.properties.error
                            if ($err2) {
                                Write-Information "\tDeployment error: $($err2.code) - $($err2.message)"
                            }
                            else {
                                Write-Information "\tDeployment error: (no top-level error payload; checking deployment operations...)"
                            }

                            $ops2 = Get-ArmDeploymentOperationsByResourceId -DeploymentResourceId $alt
                            if ($ops2 -and $ops2.Count -gt 0) {
                                $failedOps2 = $ops2 | Where-Object { $_.properties -and $_.properties.provisioningState -eq 'Failed' }
                                if (-not $failedOps2 -or $failedOps2.Count -eq 0) {
                                    $failedOps2 = $ops2 | Where-Object { $_.properties -and $_.properties.statusMessage -and ($_.properties.statusMessage.error -or $_.properties.statusMessage.message) }
                                }
                                $failedOps2 = $failedOps2 | Select-Object -First 5
                                foreach ($op2 in $failedOps2) {
                                    $t2 = $op2.properties.targetResource
                                    $tid2 = $null
                                    $ttype2 = $null
                                    if ($t2) {
                                        $tid2 = $t2.id
                                        $ttype2 = $t2.resourceType
                                    }
                                    $sm2 = $op2.properties.statusMessage
                                    $opErr2 = $null
                                    if ($sm2 -and $sm2.error) { $opErr2 = $sm2.error }
                                    if ($opErr2) {
                                        Write-Information "\tOperation failed: $ttype2 $tid2"
                                        Write-Information "\tOperation error: $($opErr2.code) - $($opErr2.message)"
                                    }
                                    elseif ($sm2 -and $sm2.message) {
                                        Write-Information "\tOperation message: $($sm2.message)"
                                    }
                                }
                            }
                        }
                        catch {
                            Write-Information "\tFailed to retrieve alternate deployment details for '$alt': $($_.Exception.Message)"
                        }
                    }
                    return
                }
            }
        }

        Write-Information "\tFailed to retrieve deployment details for '$DeploymentResourceId': $msg"
    }
}

function Get-RecentFailedPolicyDeployments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $SubscriptionId,

        [Parameter(Mandatory = $true)]
        [datetime] $Since,

        [Parameter(Mandatory = $false)]
        [int] $MaxResults = 10
    )

    $apiVersion = '2021-04-01'
    $path = "/subscriptions/$SubscriptionId/providers/Microsoft.Resources/deployments?api-version=$apiVersion"
    $resp = Invoke-AzRestMethod -Method GET -Path $path -ErrorAction Stop
    $obj = $resp.Content | ConvertFrom-Json -Depth 50
    if (-not $obj -or -not $obj.value) {
        return @()
    }

    $candidates = foreach ($d in $obj.value) {
        $name = $d.name
        $props = $d.properties
        $state = $props.provisioningState
        $tsRaw = $props.timestamp
        $ts = $null
        if ($tsRaw) {
            try { $ts = [datetime]::Parse($tsRaw) } catch { $ts = $null }
        }
        if ($name -and $name.StartsWith('PolicyDeployment_', [System.StringComparison]::OrdinalIgnoreCase) -and $state -eq 'Failed' -and $ts -and $ts -ge $Since) {
            $d
        }
    }

    return $candidates |
        Sort-Object { $_.properties.timestamp } -Descending |
        Select-Object -First $MaxResults
}

function Write-PolicyDeploymentFailureDetails {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $SubscriptionId,

        [Parameter(Mandatory = $true)]
        [datetime] $Since,

        [Parameter(Mandatory = $false)]
        [string] $RemediationResourceId,

        [Parameter(Mandatory = $false)]
        [object] $RemediationObject
    )

    try {
        # 0) Best signal: ask Policy Insights for the remediation's deployment results.
        # This endpoint returns per-resource deployment status and rich inner error details.
        $remediationIdForList = $null
        if ($RemediationResourceId) {
            $remediationIdForList = $RemediationResourceId
        }
        elseif ($RemediationObject -and $RemediationObject.PSObject.Properties.Name -contains 'Id') {
            $remediationIdForList = $RemediationObject.Id
        }

        if ($remediationIdForList) {
            try {
                $apiVersion = '2024-10-01'
                $path = $remediationIdForList + "/listDeployments?api-version=$apiVersion"
                $resp = Invoke-AzRestMethod -Method POST -Path $path -Payload '{}' -ErrorAction Stop
                $obj = $resp.Content | ConvertFrom-Json -Depth 99
                if ($obj -and $obj.value -and $obj.value.Count -gt 0) {
                    $failed = $obj.value | Where-Object { $_.status -eq 'Failed' } | Select-Object -First 5
                    if ($failed -and $failed.Count -gt 0) {
                        Write-Information "\tRemediation deployments reported by Policy Insights (showing up to 5 failures):"
                        foreach ($d in $failed) {
                            $rid = $d.remediatedResourceId
                            Write-Information "\t- Resource: $rid"
                            if ($d.error) {
                                $code = $d.error.code
                                $msg = $d.error.message
                                if ($code -or $msg) {
                                    Write-Information "\t  Error: $code - $msg"
                                }

                                # Flatten inner error details and print leaf-level messages (limit output)
                                $leaf = [System.Collections.ArrayList]::new()
                                function Add-LeafErrors {
                                    param($Err)
                                    if ($null -eq $Err) { return }
                                    if ($Err.details -and $Err.details.Count -gt 0) {
                                        foreach ($e in $Err.details) { Add-LeafErrors -Err $e }
                                    }
                                    else {
                                        $null = $leaf.Add($Err)
                                    }
                                }
                                Add-LeafErrors -Err $d.error
                                $leaf | Select-Object -First 25 | ForEach-Object {
                                    if ($_.code -or $_.message) {
                                        Write-Information "\t  - $($_.code): $($_.message)"
                                    }
                                }
                                if ($leaf.Count -gt 25) {
                                    Write-Information "\t  (truncated; $($leaf.Count) leaf errors total)"
                                }
                            }
                        }
                        return
                    }
                }
            }
            catch {
                Write-Verbose "listDeployments lookup failed for remediation '$remediationIdForList': $($_.Exception.Message)"
            }
        }

        # 1) Prefer extracting the exact deployment resourceId(s) from the remediation object.
        $deploymentIds = @()
        if ($RemediationObject) {
            $deploymentIds = Get-PolicyDeploymentResourceIdsFromObject -InputObject $RemediationObject
        }
        elseif ($RemediationResourceId) {
            try {
                $rem = Get-AzPolicyRemediation -ResourceId $RemediationResourceId -ErrorAction Stop
                $deploymentIds = Get-PolicyDeploymentResourceIdsFromObject -InputObject $rem
            }
            catch {
                Write-Verbose "Failed to retrieve remediation object '$RemediationResourceId': $($_.Exception.Message)"
            }
        }

        if ($deploymentIds -and $deploymentIds.Count -gt 0) {
            foreach ($id in $deploymentIds) {
                Write-ArmDeploymentErrorDetails -DeploymentResourceId $id
            }
            return
        }

        # 2) Fallback: list recent PolicyDeployment_* deployments and print details.
        # Note: the subscription deployments list API only returns subscription-scope deployments.
        # Policy-triggered deployments are often RG-scoped, so we also fall back to Azure Resource Graph.
        $windowStart = $Since
        $dayAgo = (Get-Date).AddDays(-1)
        if ($windowStart -gt $dayAgo) {
            $windowStart = $dayAgo
        }

        $apiVersion = '2021-04-01'
        $path = "/subscriptions/$SubscriptionId/providers/Microsoft.Resources/deployments?api-version=$apiVersion"
        $resp = Invoke-AzRestMethod -Method GET -Path $path -ErrorAction Stop
        $obj = $resp.Content | ConvertFrom-Json -Depth 50
        $items = @()
        if ($obj -and $obj.value) { $items = $obj.value }

        $candidates = foreach ($d in $items) {
            $name = $d.name
            $props = $d.properties
            $tsRaw = $props.timestamp
            $ts = $null
            if ($tsRaw) {
                try { $ts = [datetime]::Parse($tsRaw) } catch { $ts = $null }
            }
            if ($name -and $name.StartsWith('PolicyDeployment_', [System.StringComparison]::OrdinalIgnoreCase) -and $ts -and $ts -ge $windowStart) {
                $d
            }
        }

        $recent = $candidates | Sort-Object { $_.properties.timestamp } -Descending | Select-Object -First 5
        if ($recent -and $recent.Count -gt 0) {
            Write-Information "\tNo deployment ids found on remediation; showing recent subscription-scope PolicyDeployment_* deployments (since $($windowStart.ToString('o')))"
            foreach ($d in $recent) {
                if ($d.id) {
                    Write-ArmDeploymentErrorDetails -DeploymentResourceId $d.id
                }
                else {
                    Write-Information "\tUnderlying deployment: $($d.name) (timestamp: $($d.properties.timestamp), state: $($d.properties.provisioningState))"
                }
            }
            return
        }

        # 3) Fallback: search for PolicyDeployment_* across ALL scopes using Azure Resource Graph
        try {
            $windowIso = $windowStart.ToString('o')
            $q = @"
resources
| where subscriptionId =~ '$SubscriptionId'
| where type =~ 'microsoft.resources/deployments'
| where name startswith 'PolicyDeployment_'
| extend ts = todatetime(properties.timestamp)
| where isnotnull(ts) and ts >= datetime('$windowIso')
| project id, name, provisioningState=tostring(properties.provisioningState), timestamp=ts
| order by timestamp desc
"@

            $rgResults = Search-AzGraph -Query $q -Subscription $SubscriptionId -First 20 -ErrorAction Stop
            $failedIds = @()
            if ($rgResults) {
                $failedIds = $rgResults |
                    Where-Object { $_.provisioningState -eq 'Failed' } |
                    Select-Object -First 5 |
                    ForEach-Object { $_.id }
            }

            if ($failedIds -and $failedIds.Count -gt 0) {
                Write-Information "\tFound PolicyDeployment_* deployments via Resource Graph (RG/subscription scopes). Printing failure details:"
                foreach ($id in $failedIds) {
                    Write-ArmDeploymentErrorDetails -DeploymentResourceId $id
                }
                return
            }

            # If none are marked Failed, still show the newest few PolicyDeployment_* for context.
            $anyIds = @()
            if ($rgResults) {
                $anyIds = $rgResults | Select-Object -First 5 | ForEach-Object { $_.id }
            }
            if ($anyIds -and $anyIds.Count -gt 0) {
                Write-Information "\tNo failed PolicyDeployment_* found in Resource Graph since $windowIso. Showing newest deployments for context:"
                foreach ($id in $anyIds) {
                    Write-ArmDeploymentErrorDetails -DeploymentResourceId $id
                }
                return
            }
        }
        catch {
            Write-Verbose "Resource Graph deployment search failed: $($_.Exception.Message)"
        }

        Write-Information "\tNo PolicyDeployment_* deployments found since $($windowStart.ToString('o')) in subscription $SubscriptionId."
    }
    catch {
        Write-Information "\tFailed to retrieve PolicyDeployment_* failure details for subscription ${SubscriptionId}: $($_.Exception.Message)"
    }
}

# Make a local of the parameters
$onlyCheckManagedAssignments = $OnlyCheckManagedAssignments.IsPresent
$policySetDefinitionFilter = $PolicySetDefinitionFilter
$policyAssignmentFilter = $PolicyAssignmentFilter
$policyEffectFilter = $PolicyEffectFilter

# Setting the local copies of parameters to simplify debugging
# $onlyCheckManagedAssignments = $true
# $policySetDefinitionFilter = @( "org-sec-initiative", "/providers/Microsoft.Authorization/policySetDefinitions/11111111-1111-1111-1111-111111111111" )
# $policyAssignmentFilter = @( "/providers/microsoft.management/managementgroups/11111111-1111-1111-1111-111111111111/providers/microsoft.authorization/policyassignments/taginh-env", "prod-asb" )
# $policyEffectFilter = @( "deployifnotexists" )

$InformationPreference = "Continue"
$pacEnvironment = Select-PacEnvironment $PacEnvironmentSelector -DefinitionsRootFolder $DefinitionsRootFolder -OutputFolder $OutputFolder -Interactive $Interactive
$null = Set-AzCloudTenantSubscription -Cloud $pacEnvironment.cloud -TenantId $pacEnvironment.tenantId -Interactive $pacEnvironment.interactive

# Telemetry
if ($pacEnvironment.telemetryEnabled) {
    Write-Information "Telemetry is enabled"
    [Microsoft.Azure.Common.Authentication.AzureSession]::ClientFactory.AddUserAgent("pid-6f4dcbef-f6e2-4c29-ba2a-eef748d88157") 
}
else {
    Write-Information "Telemetry is disabled"
}
Write-Information ""

if ($OnlyDefaultEnforcementMode) {
    $enforcementMode = "Default"
}

$rawNonCompliantList, $deployedPolicyResources, $scopeTable = Find-AzNonCompliantResources `
    -RemediationOnly `
    -PacEnvironment $pacEnvironment `
    -OnlyCheckManagedAssignments:$onlyCheckManagedAssignments `
    -PolicyDefinitionFilter:$policyDefinitionFilter `
    -PolicySetDefinitionFilter:$policySetDefinitionFilter `
    -PolicyAssignmentFilter:$policyAssignmentFilter `
    -PolicyEffectFilter $policyEffectFilter `
    -OnlyDefaultEnforcementMode $enforcementMode

Write-Information "DEBUG: pacEnvironment.deploymentRootScope = $($pacEnvironment.deploymentRootScope)"
if ($rawNonCompliantList -and $rawNonCompliantList.Count -gt 0) {
    Write-Information "DEBUG: Raw non-compliant resources count = $($rawNonCompliantList.Count)"
    try {
        $sample = $rawNonCompliantList | Select-Object -First 5 | ConvertTo-Json -Depth 8
        Write-Information "DEBUG: sample non-compliant entries: $sample"
    }
    catch {
        Write-Information "DEBUG: Failed to serialize sample non-compliant entries: $($_.Exception.Message)"
    }
}
else {
    Write-Information "DEBUG: No non-compliant resources returned by Find-AzNonCompliantResources"
}

Write-Information "==================================================================================================="
Write-Information "Collating non-compliant resources by Assignment Id and (if Policy Set) policyDefinitionReferenceId"
Write-Information "==================================================================================================="


$rawNonCompliantList = @($rawNonCompliantList)
if ($null -eq $rawNonCompliantList) {
    $rawNonCompliantList = @()
}
$collatedByAssignmentId = @{}
$useLighthouseFallback = $false

# Normalize deployed policy resources shape to avoid null-method errors later
# Ensure we always have a hashtable-like container for policy definitions
if (-not $deployedPolicyResources -or -not $deployedPolicyResources.policydefinitions -or -not $deployedPolicyResources.policydefinitions.all) {
    $deployedPolicyResources = @{ policydefinitions = @{ all = @{} } }
}
$total = $rawNonCompliantList.Count

if ($total -eq 0) {
    Write-Information "No non-compliant resources found from Policy Insights"
    $useLighthouseFallback = Add-LighthouseFallbackRemediationEntry `
        -CollatedByAssignmentId $collatedByAssignmentId `
        -PacEnvironment $pacEnvironment `
        -SanityReportPath $LighthouseSanityReportPath `
        -PolicyAssignmentName $LighthousePolicyAssignmentName

    if (-not $useLighthouseFallback) {
        Write-Information "No non-compliant resources found - no remediation tasks created"
    }
}

# Stronger fallback: if the targeted Lighthouse fallback didn't queue any entries but
# a sanity report exists, create subscription-scoped remediation entries for any
# subscriptions that reported statuses needing remediation. This helps when the
# shrink-wrapped Find-AzNonCompliantResources returns no items.
if (($collatedByAssignmentId.Count -eq 0) -and (Test-Path -Path $LighthouseSanityReportPath)) {
    if ($pacEnvironment.deploymentRootScope -and ($pacEnvironment.deploymentRootScope -match '(?i)/managementGroups/')) {
        Write-Information "DEBUG: Deployment root scope is a management group; skipping stronger lighthouse sanity-report subscription fallback as requested."
    }
    else {
    try {
        Write-Information "DEBUG: Lighthouse fallback did not create entries; parsing sanity report for subscriptions needing remediation"
        $report = Get-Content -Path $LighthouseSanityReportPath -Raw | ConvertFrom-Json -Depth 50
        $needsRemediationStatuses = @(
            'no-existing-registration',
            'foreign-registration-only',
            'multiple-tenant-registrations',
            'tenant-registration-name-mismatch',
            'principal-or-jit-drift'
        )
        $matching = @($report.results | Where-Object { $needsRemediationStatuses -contains [string]$_.status })
        if ($matching -and $matching.Count -gt 0) {
            foreach ($m in $matching) {
                $subscriptionId = [string]$m.subscriptionId
                if ([string]::IsNullOrWhiteSpace($subscriptionId)) { continue }
                $policyAssignmentId = "$($pacEnvironment.deploymentRootScope)/providers/Microsoft.Authorization/policyAssignments/$LighthousePolicyAssignmentName"
                $taskName = "$LighthousePolicyAssignmentName-$subscriptionId-$(New-Guid)"
                $subscriptionScope = "/subscriptions/$subscriptionId"
                $parametersSplat = [ordered]@{
                    Name                    = $taskName
                    Scope                   = $subscriptionScope
                    PolicyAssignmentId      = $policyAssignmentId
                    ResourceDiscoveryMode   = 'ReEvaluateCompliance'
                    ResourceCount           = 50000
                    ParallelDeploymentCount = 30
                }
                $key = "$policyAssignmentId|$subscriptionId"
                if (-not $collatedByAssignmentId.ContainsKey($key)) {
                    $collatedByAssignmentId[$key] = @{
                        policyAssignmentId          = $policyAssignmentId
                        policyAssignmentName        = $LighthousePolicyAssignmentName
                        shortScope                  = $subscriptionScope
                        policyDefinitionReferenceId = ''
                        category                    = '|lighthouse-fallback|'
                        policyDefinitionName        = 'Deploy Azure Lighthouse (fallback)'
                        policyDefinitionAction      = 'deployifnotexists'
                        subscriptionId              = $subscriptionId
                        subscriptionIds             = @($subscriptionId)
                        resourceCount               = 1
                        parametersSplat             = $parametersSplat
                    }
                    Write-Information "DEBUG: Added explicit lighthouse fallback remediation entry for subscription $subscriptionId"
                }
            }
        }
        else {
            Write-Information "DEBUG: Sanity report exists but no subscriptions require the lighthouse fallback"
        }
        }
        catch {
            Write-Information "DEBUG: Failed to parse or apply lighthouse sanity report fallback: $($_.Exception.Message)"
        }
    }
}

# Fallback: if Policy Insights returned non-compliant entries but collation produced no remediation entries,
# attempt to create subscription-scoped remediation entries per non-compliant resource.
# NOTE: Skip subscription-scoped fallback when deployment root scope is a management group —
# we prefer management-group-scoped remediations only.
if ($rawNonCompliantList -and $rawNonCompliantList.Count -gt 0 -and $collatedByAssignmentId.Count -eq 0) {
    if ($pacEnvironment.deploymentRootScope -and ($pacEnvironment.deploymentRootScope -match '(?i)/managementGroups/')) {
        Write-Information "DEBUG: Deployment root scope is a management group; skipping subscription-scoped fallback entries as requested."
    }
    else {
        Write-Information "DEBUG: Collated remediation entries empty but non-compliant resources exist — creating subscription-scoped fallback entries"
        foreach ($entry in $rawNonCompliantList) {
            $entryProperties = $entry.properties
            $subscriptionId = $null
            if ($entryProperties -and $entryProperties.subscriptionId) { $subscriptionId = $entryProperties.subscriptionId }
            elseif ($entry.subscriptionId) { $subscriptionId = $entry.subscriptionId }
            $policyAssignmentId = $entryProperties.policyAssignmentId
            $policyAssignmentName = $entryProperties.policyAssignmentName
            if (-not $subscriptionId -or -not $policyAssignmentId) { continue }

            $taskName = "$policyAssignmentName-$(New-Guid)"
            $subscriptionScope = "/subscriptions/$subscriptionId"
            $parametersSplat = [ordered]@{
                Name                    = $taskName
                Scope                   = $subscriptionScope
                PolicyAssignmentId      = $policyAssignmentId
                ResourceDiscoveryMode   = 'ExistingNonCompliant'
                ResourceCount           = 50000
                ParallelDeploymentCount = 30
            }

            $key = "$policyAssignmentId|$subscriptionId"
            if (-not $collatedByAssignmentId.ContainsKey($key)) {
                $remediationEntry = @{
                    policyAssignmentId          = $policyAssignmentId
                    policyAssignmentName        = $policyAssignmentName
                    shortScope                  = $subscriptionScope
                    policyDefinitionReferenceId = ''
                    category                    = '|fallback|'
                    policyDefinitionName        = 'Fallback Subscription Remediation'
                    policyDefinitionAction      = ''
                    subscriptionId              = $subscriptionId
                    resourceCount               = 1
                    parametersSplat             = $parametersSplat
                }
                $null = $collatedByAssignmentId.Add($key, $remediationEntry)
                Write-Information "DEBUG: Added fallback remediation entry for subscription $subscriptionId (assignment $policyAssignmentName)"
            }
            else {
                $collatedByAssignmentId.$key.resourceCount += 1
            }
        }
    }
}

if ($total -gt 0) {
    Write-Information "Processing $total non-compliant resources"
    $allPolicyDefinitions = $deployedPolicyResources.policydefinitions.all
    foreach ($entry in $rawNonCompliantList) {
        $entryProperties = $entry.properties
        $subscriptionId = $null
        if ($entryProperties -and $entryProperties.subscriptionId) {
            $subscriptionId = $entryProperties.subscriptionId
        }
        elseif ($entry.subscriptionId) {
            $subscriptionId = $entry.subscriptionId
        }
        $policyAssignmentId = $entryProperties.policyAssignmentId
        $policyAssignmentName = $entryProperties.policyAssignmentName
        $policyAssignmentScope = $entryProperties.policyAssignmentScope

        # Defensive: skip entries missing assignment id or scope
        if ([string]::IsNullOrWhiteSpace([string]$policyAssignmentId) -or [string]::IsNullOrWhiteSpace([string]$policyAssignmentScope)) {
            Write-Information "Skipping non-compliant entry due to missing policyAssignmentId or policyAssignmentScope: policyAssignmentId='$policyAssignmentId', policyAssignmentScope='$policyAssignmentScope'"
            continue
        }
        $policyDefinitionId = $entryProperties.policyDefinitionId
        $policyDefinitionReferenceId = $entryProperties.policyDefinitionReferenceId
        $policyDefinitionAction = $entryProperties.policyDefinitionAction
        $policyDefinitionName = $entryProperties.policyDefinitionName
        $policyDefinition = $null
        $policyDefinitionProperties = @{}
        $requiredRoleDefinitionIds = @()
        $category = "|unknown|"
        if (-not [string]::IsNullOrWhiteSpace([string]$policyDefinitionId) -and $allPolicyDefinitions.ContainsKey($policyDefinitionId)) {
            $policyDefinition = $allPolicyDefinitions.$policyDefinitionId
            $policyDefinitionProperties = Get-PolicyResourceProperties $policyDefinition
            if ($policyDefinitionProperties.displayName) {
                $policyDefinitionName = $policyDefinitionProperties.displayName
            }
            $metadata = $policyDefinitionProperties.metadata
            if ($metadata) {
                if ($metadata.category) {
                    $category = $metadata.category
                }
            }
            if ($policyDefinitionProperties.policyRule -and
                $policyDefinitionProperties.policyRule.then -and
                $policyDefinitionProperties.policyRule.then.details -and
                $policyDefinitionProperties.policyRule.then.details.roleDefinitionIds) {
                $requiredRoleDefinitionIds = @($policyDefinitionProperties.policyRule.then.details.roleDefinitionIds)
            }
        }
        $taskName = "$policyAssignmentName-$(New-Guid)"
        $shortScope = $policyAssignmentScope -replace "/providers/microsoft.management", ""
        $parametersSplat = $null
        if ($policyDefinitionReferenceId -and $policyDefinitionReferenceId -ne "") {
            $parametersSplat = [ordered]@{
                Name                        = $taskName
                Scope                       = $policyAssignmentScope
                PolicyAssignmentId          = $policyAssignmentId
                PolicyDefinitionReferenceId = $policyDefinitionReferenceId
                ResourceDiscoveryMode       = "ExistingNonCompliant"
                ResourceCount               = 50000
                ParallelDeploymentCount     = 30
            }
        }
        else {
            $parametersSplat = [ordered]@{
                Name                    = $taskName
                Scope                   = $policyAssignmentScope
                PolicyAssignmentId      = $policyAssignmentId
                ResourceDiscoveryMode   = "ExistingNonCompliant"
                ResourceCount           = 50000
                ParallelDeploymentCount = 30
            }
        }

        $key = "$policyAssignmentId|$policyDefinitionReferenceId"
        if (-not $collatedByAssignmentId.ContainsKey($key)) {
            $remediationEntry = @{
                policyAssignmentId          = $policyAssignmentId
                policyAssignmentName        = $policyAssignmentName
                shortScope                  = $shortScope
                policyDefinitionReferenceId = $policyDefinitionReferenceId
                category                    = $category
                policyDefinitionName        = $policyDefinitionName
                policyDefinitionAction      = $policyDefinitionAction
                policyDefinitionId          = $policyDefinitionId
                subscriptionId              = $subscriptionId
                subscriptionIds             = @($subscriptionId | Where-Object { -not [string]::IsNullOrWhiteSpace([string] $_) })
                resourceCount               = 1
                requiredRoleDefinitionIds   = $requiredRoleDefinitionIds
                parametersSplat             = $parametersSplat
            }
            $null = $collatedByAssignmentId.Add($key, $remediationEntry)
        }
        else {
            $collatedByAssignmentId.$key.resourceCount += 1
            if ($subscriptionId -and -not ($collatedByAssignmentId.$key.subscriptionIds -contains $subscriptionId)) {
                $collatedByAssignmentId.$key.subscriptionIds += $subscriptionId
            }
        }
    }

    Write-Information ""
    Write-Information "Creating $($collatedByAssignmentId.Count) remediation task definitions from non-compliant resources"
}

if ($collatedByAssignmentId.Count -gt 0) {

    Write-Information ""
    if ($TestRun) {
        Write-Information "==================================================================================================="
        Write-Information "TEST RUN: Testing the creation of $($collatedByAssignmentId.Count) remediation tasks..."
        Write-Information "==================================================================================================="
    }
    else {
        Write-Information "==================================================================================================="
        Write-Information "Creating $($collatedByAssignmentId.Count) remediation tasks..."
        Write-Information "==================================================================================================="
    }

    # Creating remediation tasks at management group scope requires Microsoft.PolicyInsights registration at the
    # management group (and sometimes its ancestors). Pre-register to avoid ManagementGroupNotRegistered conflicts.
    try {
        $allScopes = $collatedByAssignmentId.Values | ForEach-Object { $_.parametersSplat.Scope } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique
        if (-not $allScopes) { $allScopes = @() }
        Ensure-PolicyInsightsRegisteredForScopeTree -Scopes $allScopes
    }
    catch {
        Write-Information "WARNING: Failed to ensure Microsoft.PolicyInsights registration for management groups. Remediation creation may fail."
        Write-Information "WARNING: $($_.Exception.Message)"
    }

    # Azure Lighthouse deployments typically require Microsoft.ManagedServices to be registered on the target subscription.
    # Best-effort: attempt to register it for any subscriptions involved in this remediation run.
    try {
        $subs = $collatedByAssignmentId.Values | ForEach-Object {
            @($_.subscriptionIds) + @($_.subscriptionId)
        } | Where-Object { $_ } | Select-Object -Unique
        if ($subs -and $subs.Count -gt 0) {
            Write-Information ""
            Write-Information "▶ Ensuring Microsoft.ManagedServices is registered for target subscriptions"
            Write-Information "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
            foreach ($sid in $subs) {
                Ensure-SubscriptionResourceProviderRegistered -SubscriptionId $sid -ProviderNamespace 'Microsoft.ManagedServices'
            }
        }
    }
    catch {
        Write-Information "WARNING: Failed to ensure Microsoft.ManagedServices registration for subscriptions. Remediation deployments may fail."
        Write-Information "WARNING: $($_.Exception.Message)"
    }

    $failedPolicyRemediationTasks = [System.Collections.ArrayList]::new()
    $runningPolicyRemediationTasks = [System.Collections.ArrayList]::new()
    $needed = $collatedByAssignmentId.Count
    $created = 0
    $failedToCreate = 0
    $failed = 0
    $succeeded = 0
    $collatedByAssignmentId.Values | Sort-Object { $_.policyAssignmentId }, { $_.category }, { $_.policyName } | ForEach-Object {
        if ($_.policyDefinitionReferenceId) {
            Write-Information "'$($_.shortScope)/$($_.policyAssignmentName)|$($_.policyDefinitionReferenceId)': $($_.resourceCount) resources, '$($_.policyDefinitionName)', $($_.policyDefinitionAction)"
        }
        else {
            Write-Information "'$($_.shortScope)/$($_.policyAssignmentName)': $($_.resourceCount) resources, '$($_.policyDefinitionName)', $($_.policyDefinitionAction)"
        }
        $parameters = $_.parametersSplat
        Write-Information "Parameters: $($parameters | ConvertTo-Json -Depth 99)"
        if ($TestRun) {
            Write-Information "`TEST RUN: Remediation Task would have been created."
            $newPolicyRemediationTask = [ordered]@{
                Name               = $parameters.Name
                Id                 = $parameters.Name
                PolicyAssignmentId = $_.PolicyAssignmentId
                ProvisioningState  = "Running"
                SubscriptionId      = $_.subscriptionId
                StartedAt           = (Get-Date)
            }
            # $null = $runningPolicyRemediationTasks.Add($newPolicyRemediationTask)
            $created++
            $succeeded++
        }
        else {
            Ensure-RemediationIdentityRoleAssignments -RemediationEntry $_ -PacEnvironment $pacEnvironment
            $newPolicyRemediationTask = $null
            $createError = $null
            $startedAt = Get-Date
            # Ensure we have the correct Az context when creating remediation tasks.
            # Some remediations target subscription-scoped resources and Start-AzPolicyRemediation
            # can fail if the current context isn't set to the target subscription. Add a
            # best-effort context switch and retry loop for transient errors.
            $newPolicyRemediationTask = $null
            $createError = $null
            $attempt = 0
            $maxAttempts = 3
            $baseDelaySeconds = 5
            while ($attempt -lt $maxAttempts) {
                $attempt++
                try {
                    # If scope is subscription-scoped, set the subscription context first
                    if ($parameters.Scope -and ($parameters.Scope -match '^/subscriptions/([0-9a-fA-F\-]{36})')) {
                        $subId = $Matches[1]
                        try {
                            Set-AzContext -SubscriptionId $subId -ErrorAction Stop
                            Write-Information "Set Azure context to subscription ${subId} before creating remediation"
                        }
                        catch {
                            Write-Information "Warning: failed to set subscription context to ${subId}: $($_.Exception.Message)"
                        }
                    }

                    # Determine if this is a management-group-scoped assignment and prepare verification variables
                    $mgNameLocal = $null
                    try {
                        if ($parameters.PolicyAssignmentId) { $mgNameLocal = Get-MgNameFromPolicyAssignmentId -PolicyAssignmentId $parameters.PolicyAssignmentId }
                    }
                    catch {
                        $mgNameLocal = $null
                    }

                    # If this is a management-group-scoped remediation, force ReEvaluateCompliance
                    try {
                        if ($mgNameLocal) {
                            if ($parameters -and $parameters.ContainsKey('ResourceDiscoveryMode')) {
                                $parameters['ResourceDiscoveryMode'] = 'ReEvaluateCompliance'
                            }
                            else {
                                $parameters['ResourceDiscoveryMode'] = 'ReEvaluateCompliance'
                            }
                            Write-Information "DEBUG: MG remediation detected; forcing ResourceDiscoveryMode=ReEvaluateCompliance"
                        }
                    }
                    catch {
                        Write-Verbose "Failed to set ResourceDiscoveryMode on parameters: $($_.Exception.Message)"
                    }

                    # Debug: include the exact remediation creation parameters
                    try {
                        $paramsJson = $parameters | ConvertTo-Json -Depth 10 -ErrorAction Stop
                        Write-Information "DEBUG: Start-AzPolicyRemediation parameters: $paramsJson"
                    }
                    catch {
                        Write-Information "DEBUG: Start-AzPolicyRemediation parameters (failed to serialize): $($_.Exception.Message)"
                    }

                    # Prepare start params: for management group assignments use ManagementGroupName instead of Scope
                    $startParams = @{}
                    foreach ($k in $parameters.Keys) { $startParams[$k] = $parameters[$k] }
                    if ($mgNameLocal) {
                        if ($startParams.ContainsKey('Scope')) { $null = $startParams.Remove('Scope') }
                        $startParams['ManagementGroupName'] = $mgNameLocal
                    }

                    $newPolicyRemediationTask = Start-AzPolicyRemediation @startParams -ErrorAction Stop
                    $createError = $null

                    # Debug: log the created remediation object (id + provisioning state + short json)
                    try {
                        if ($newPolicyRemediationTask) {
                            $short = $newPolicyRemediationTask | Select-Object Id,Name,ProvisioningState | ConvertTo-Json -Depth 6
                            Write-Information "DEBUG: Start-AzPolicyRemediation returned: $short"
                        }
                    }
                    catch {
                        Write-Information "DEBUG: Failed to serialize newPolicyRemediationTask: $($_.Exception.Message)"
                    }

                    # Immediate verification: query the same scope for the created remediation to ensure it exists.
                    try {
                        $verify = $null
                        if ($mgNameLocal) {
                            Write-Information "DEBUG: Verifying remediation via management group '$mgNameLocal' for PolicyAssignmentId '$($parameters.PolicyAssignmentId)'"
                            $verify = Get-AzPolicyRemediation -ManagementGroupName $mgNameLocal -Filter "PolicyAssignmentId eq '$($parameters.PolicyAssignmentId)'" -ErrorAction Stop | Where-Object { $_.Name -eq $parameters.Name }
                        }
                        else {
                            Write-Information "DEBUG: Verifying remediation via scope '$($parameters.Scope)' for PolicyAssignmentId '$($parameters.PolicyAssignmentId)'"
                            $verify = Get-AzPolicyRemediation -Scope $parameters.Scope -Filter "PolicyAssignmentId eq '$($parameters.PolicyAssignmentId)'" -ErrorAction Stop | Where-Object { $_.Name -eq $parameters.Name }
                        }

                        if (-not $verify) {
                            throw "Remediation '$($parameters.Name)' was not found after creation."
                        }
                        else {
                            Write-Information "DEBUG: Verification found remediation: $($verify.Id)"
                        }
                    }
                    catch {
                        throw $_
                    }

                    break
                }
                catch {
                    $createError = $_
                    Write-Information "Attempt ${attempt}/${maxAttempts}: Start-AzPolicyRemediation failed: $($createError.Exception.Message)"
                    try {
                        $fullErr = $createError | Select-Object * | ConvertTo-Json -Depth 6 -ErrorAction Stop
                        Write-Information "DEBUG: Full Start-AzPolicyRemediation error (json): $fullErr"
                    }
                    catch {
                        # Fall back to string dump if ConvertTo-Json fails for the error object
                        try { Write-Information "DEBUG: Full Start-AzPolicyRemediation error (raw): $($createError | Out-String)" } catch { }
                    }

                    if ($attempt -lt $maxAttempts) {
                        $sleep = $baseDelaySeconds * $attempt
                        Write-Information "Sleeping $sleep seconds before retry..."
                        Start-Sleep -Seconds $sleep
                    }
                }
            }

            if ($null -ne $newPolicyRemediationTask) {
                $newPolicyRemediationTask | Add-Member -NotePropertyName SubscriptionId -NotePropertyValue $_.subscriptionId -Force
                $newPolicyRemediationTask | Add-Member -NotePropertyName StartedAt -NotePropertyValue $startedAt -Force
                if ($startParams -and $startParams.ContainsKey('ManagementGroupName')) {
                    $newPolicyRemediationTask | Add-Member -NotePropertyName ManagementGroupName -NotePropertyValue $startParams['ManagementGroupName'] -Force
                }
            }

            if ($null -eq $newPolicyRemediationTask) {
                Write-Information "`tRemediation Task could not be created."
                if ($null -ne $createError) {
                    $msg = $createError.Exception.Message
                    Write-Information "`tError: $msg"
                    if ($createError.ErrorDetails -and $createError.ErrorDetails.Message) {
                        Write-Information "`tErrorDetails: $($createError.ErrorDetails.Message)"
                    }
                    if ($createError.Exception -and $createError.Exception.InnerException) {
                        Write-Information "`tInnerException: $($createError.Exception.InnerException.Message)"
                    }
                    if ($createError.ScriptStackTrace) {
                        Write-Verbose "ScriptStackTrace: $($createError.ScriptStackTrace)"
                    }
                }
                $failedPolicyRemediationTask = [ordered]@{
                    Name               = $parameters.Name
                    Id                 = "Not created"
                    PolicyAssignmentId = $_.PolicyAssignmentId
                    ProvisioningState  = "Failed"
                }
                $null = $failedPolicyRemediationTasks.Add($failedPolicyRemediationTask)
                $failedToCreate++
            }
            elseif ($newPolicyRemediationTask.ProvisioningState -eq 'Succeeded') {
                Write-Information "`tRemediation Task succeeded immediately."
                $succeeded++
                $created++
            }
            elseif ($newPolicyRemediationTask.ProvisioningState -eq 'Failed') {
                Write-Information "`tRemediation Task failed immediately."
                if ($_.subscriptionId) {
                    Write-Information "`tAttempting to retrieve underlying PolicyDeployment_* errors for subscription '$($_.subscriptionId)'..."
                    Write-PolicyDeploymentFailureDetails -SubscriptionId $_.subscriptionId -Since $startedAt -RemediationResourceId $newPolicyRemediationTask.Id -RemediationObject $newPolicyRemediationTask
                }
                $null = $failedPolicyRemediationTasks.Add($newPolicyRemediationTask)
                $failed++
                $created++
            }
            else {
                Write-Information "`tRemediation Task started."
                $null = $runningPolicyRemediationTasks.Add($newPolicyRemediationTask)
                $created++
            }
        }
    }

    $maxNumberOfChecks = 30
    $waitPeriod = 60
    $checkForMinutes = [int]([math]::Ceiling($waitPeriod * $maxNumberOfChecks / 60))
    Write-Information ""
    # Determine whether we should actually wait: if any created remediation targets a management group,
    # ignore the -NoWait request and wait for completion so we can observe MG-scoped outcomes.
    $noWaitEffective = $NoWait.IsPresent
    if ($runningPolicyRemediationTasks | Where-Object { $_.ManagementGroupName } ) {
        $noWaitEffective = $false
    }

    if ($runningPolicyRemediationTasks.Count -gt 0) {
        if ($noWaitEffective) {
            $maxNumberOfChecks = 1
            $waitPeriod = 120
            $checkForMinutes = [int]([math]::Ceiling($waitPeriod * $maxNumberOfChecks / 60))
            Write-Information "==================================================================================================="
            Write-Information "NoWait: waiting $checkForMinutes minutes for remediation tasks to complete or fail..."
            Write-Information "==================================================================================================="
        }
        else {
            Write-Information "==================================================================================================="
            Write-Information "Waiting for remediation tasks to complete or fail, checking every minute for $checkForMinutes minutes..."
            Write-Information "==================================================================================================="
        }
        $numberOfChecks = 0
        $canceled = 0
        while ($runningPolicyRemediationTasks.Count -ge 1 -and $numberOfChecks -lt $maxNumberOfChecks) {
            $numberOfChecks++
            Start-Sleep -Seconds $waitPeriod
            Write-Information "`nChecking $($runningPolicyRemediationTasks.Count) remediation tasks' provisioning state..."
            $count = $runningPolicyRemediationTasks.Count
            $newRunningPolicyRemediationTasks = [System.Collections.ArrayList]::new()
            for ($i = 0; $i -lt $count; $i++) {
                $runningPolicyRemediationTask = $runningPolicyRemediationTasks[$i]
                $remediationTaskState = "Check for status failed"
                $taskDone = $false
                if ($TestRun) {
                    $remediationTaskState = "TEST RUN - Succeeded"
                    Write-Information "`TEST RUN: Remediation Task '$($runningPolicyRemediationTask.Name)' might have succeeded."
                    $taskDone = $true
                    $succeeded++
                }
                else {
                    Write-Verbose "`tChecking the provisioning state of the '$($runningPolicyRemediationTask.Name)' Remediation Task"
                    # Query remediation status from the appropriate scope (management group or resource id)
                    $remediationTaskResult = $null
                    try {
                        if ($runningPolicyRemediationTask.ManagementGroupName) {
                            $remediationTaskResult = Get-AzPolicyRemediation -ManagementGroupName $runningPolicyRemediationTask.ManagementGroupName -Filter "PolicyAssignmentId eq '$($runningPolicyRemediationTask.PolicyAssignmentId)'" -ErrorAction Stop | Where-Object { $_.Name -eq $runningPolicyRemediationTask.Name }
                        }
                        elseif ($runningPolicyRemediationTask.Id) {
                            $remediationTaskResult = Get-AzPolicyRemediation -ResourceId $runningPolicyRemediationTask.Id -ErrorAction Stop
                        }
                    }
                    catch {
                        Write-Verbose "Failed to query remediation status: $($_.Exception.Message)"
                    }

                    if ($null -ne $remediationTaskResult) {
                        $remediationTaskState = $remediationTaskResult.ProvisioningState
                    }
                    if ($remediationTaskState -eq 'Succeeded') {
                        Write-Information "`tRemediation Task '$($runningPolicyRemediationTask.Name)' succeeded."
                        $taskDone = $true
                        $succeeded++
                    }
                    elseif ($remediationTaskState -eq 'Failed') {
                        Write-Information "`tRemediation Task '$($runningPolicyRemediationTask.Name)' failed."
                        if ($runningPolicyRemediationTask.SubscriptionId) {
                            Write-Information "`tAttempting to retrieve underlying PolicyDeployment_* errors for subscription '$($runningPolicyRemediationTask.SubscriptionId)'..."
                            $since = $runningPolicyRemediationTask.StartedAt
                            if (-not $since) {
                                $since = (Get-Date).AddHours(-2)
                            }
                            Write-PolicyDeploymentFailureDetails -SubscriptionId $runningPolicyRemediationTask.SubscriptionId -Since $since -RemediationResourceId $runningPolicyRemediationTask.Id -RemediationObject $remediationTaskResult
                        }
                        else {
                            # For management-group-scoped remediations, attempt to retrieve failure details via remediation id/object
                            try {
                                Write-Information "`tAttempting to retrieve underlying PolicyDeployment_* errors via remediation id/resource for mg-scoped remediation..."
                                Write-PolicyDeploymentFailureDetails -RemediationResourceId $runningPolicyRemediationTask.Id -RemediationObject $remediationTaskResult -Since (Get-Date).AddHours(-2)
                            }
                            catch {
                                Write-Verbose "Failed to retrieve remediation deployment errors: $($_.Exception.Message)"
                            }
                        }
                        $failedPolicyRemediationTask = [ordered]@{
                            Name               = $runningPolicyRemediationTask.Name
                            Id                 = $runningPolicyRemediationTask.Id
                            PolicyAssignmentId = $runningPolicyRemediationTask.PolicyAssignmentId
                            ProvisioningState  = $runningPolicyRemediationTask.ProvisioningState
                        }
                        $failedPolicyRemediationTasks += $failedPolicyRemediationTask
                        $taskDone = $true
                        $failed++
                    }
                    elseif ($remediationTaskState -eq 'Canceled') {
                        Write-Information "`tRemediation Task '$($runningPolicyRemediationTask.Name)' was canceled."
                        $canceled++
                        $taskDone = $true
                    }
                    else {
                        Write-Information "`tRemediation Task '$($runningPolicyRemediationTask.Name)' provisioning state is '$($remediationTaskState)'."
                    }
                }
                if (-not $taskDone) {
                    $null = $newRunningPolicyRemediationTasks.Add($runningPolicyRemediationTask)
                }
            }
            $runningPolicyRemediationTasks = $newRunningPolicyRemediationTasks
        }
    }

    $createWorkItem = $false
    Write-Information ""
    if ($TestRun) {
        Write-Information "==================================================================================================="
        Write-Information "TEST RUN: Remediation Task Status (NO ACTION TAKEN)"
        Write-Information "==================================================================================================="
        Write-Information "TEST RUN: $needed needed"
        Write-Information "TEST RUN: $created created"
        Write-Information "TEST RUN: $succeeded succeeded"
    }
    else {
        Write-Information "==================================================================================================="
        Write-Information "Remediation Task Status"
        Write-Information "==================================================================================================="
        $stillRunning = $runningPolicyRemediationTasks.Count
        Write-Information "$needed needed"
        if ($failedToCreate -gt 0) {
            Write-Information "$failedToCreate failed to create"
        }
        Write-Information "$created created"
        Write-Information "$succeeded succeeded"
        if ($failed -gt 0) {
            Write-Information "$failed failed"
        }
        if ($canceled -gt 0) {
            Write-Information "$canceled canceled"
        }
        if ($stillRunning -gt 0) {
            Write-Information "$stillRunning still running after $checkForMinutes minutes"
        }
        if (-not $Interactive) {
            if (($failed -gt 0) -or ($failedToCreate -gt 0)) {
                $failedPolicyRemediationTasksJsonString = $failedPolicyRemediationTasks | ConvertTo-Json -Depth 10 -Compress
                Write-Output "##vso[task.setvariable variable=failedPolicyRemediationTasksJsonString;isOutput=true]$($failedPolicyRemediationTasksJsonString)"
                $createWorkItem = $true
            } 
              
            Write-Output "##vso[task.setvariable variable=createWorkItem;isOutput=true]$($createWorkItem)"
        }
    }
}

if (-not $Interactive -and $FailOnRemediationCreateError -and $failedToCreate -gt 0) {
    Write-Error "One or more remediation tasks could not be created ($failedToCreate)." -ErrorAction Stop
}
