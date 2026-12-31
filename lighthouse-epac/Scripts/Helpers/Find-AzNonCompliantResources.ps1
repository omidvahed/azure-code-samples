function Test-PolicyStateFilterMatch {
    [CmdletBinding()]
    param(
        [string[]] $Filters,
        [string[]] $Candidates
    )

    if (-not $Filters -or $Filters.Count -eq 0) {
        return $true
    }

    foreach ($candidate in @($Candidates | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
        foreach ($filter in $Filters) {
            if ($candidate -ieq $filter) {
                return $true
            }
        }
    }

    return $false
}

function Get-PolicyDefinitionActionFromStateOrDefinition {
    [CmdletBinding()]
    param(
        $PolicyState,
        $PolicyDefinition
    )

    $policyDefinitionAction = [string] $PolicyState.PolicyDefinitionAction
    if (-not [string]::IsNullOrWhiteSpace($policyDefinitionAction)) {
        return $policyDefinitionAction
    }

    if ($null -eq $PolicyDefinition) {
        return $null
    }

    $policyDefinitionProperties = Get-PolicyResourceProperties $PolicyDefinition
    if ($policyDefinitionProperties.policyRule -and $policyDefinitionProperties.policyRule.then) {
        $effect = $policyDefinitionProperties.policyRule.then.effect
        if ($effect -is [string] -and -not [string]::IsNullOrWhiteSpace($effect)) {
            return $effect
        }
    }

    return $null
}

function Find-AzNonCompliantResources {
    [CmdletBinding()]
    param(
        [switch] $RemediationOnly,
        [Parameter(Mandatory=$true)]
        [psobject] $PacEnvironment,
        [switch] $OnlyCheckManagedAssignments,
        [string[]] $PolicyDefinitionFilter,
        [string[]] $PolicySetDefinitionFilter,
        [string[]] $PolicyAssignmentFilter,
        [string[]] $PolicyEffectFilter,
        [string] $OnlyDefaultEnforcementMode
    )

    Write-ModernSection -Title "Find Non-Compliant Resources" -Color Blue
    Write-ModernStatus -Message "Querying Policy Insights for non-compliant resources" -Status "info" -Indent 2

    $scopeTable = Build-ScopeTableForDeploymentRootScope -PacEnvironment $PacEnvironment
    $deployedPolicyResources = Get-AzPolicyResources -PacEnvironment $PacEnvironment -ScopeTable $scopeTable -CollectAllPolicies

    $policyStateCommand = Get-Command -Name Get-AzPolicyState -ErrorAction SilentlyContinue
    if ($null -eq $policyStateCommand) {
        throw "Get-AzPolicyState is not available in the current Az modules. Install/update Az.PolicyInsights; otherwise no remediation candidates can be discovered."
    }

    $policyStateParams = @{
        Filter        = "ComplianceState eq 'NonCompliant'"
        From          = (Get-Date).AddDays(-30)
        WarningAction = 'SilentlyContinue'
        ErrorAction   = 'Stop'
    }

    if ($PacEnvironment.deploymentRootScope -match '^/providers/Microsoft\.Management/managementGroups/([^/]+)$') {
        $policyStateParams.ManagementGroupName = $Matches[1]
        Write-ModernStatus -Message "Policy state scope: management group '$($Matches[1])'" -Status "info" -Indent 2
    }
    elseif ($PacEnvironment.deploymentRootScope -match '^/subscriptions/([0-9a-fA-F\-]{36})$') {
        $policyStateParams.SubscriptionId = $Matches[1]
        Write-ModernStatus -Message "Policy state scope: subscription '$($Matches[1])'" -Status "info" -Indent 2
    }
    else {
        throw "Unsupported deploymentRootScope for non-compliance query: $($PacEnvironment.deploymentRootScope)"
    }

    $policyStates = @(Get-AzPolicyState @policyStateParams)
    Write-ModernStatus -Message "Retrieved $($policyStates.Count) raw non-compliant policy state records" -Status "success" -Indent 2

    $policyAssignments = $deployedPolicyResources.policyassignments.managed
    $policyDefinitions = $deployedPolicyResources.policydefinitions.all
    $policySetDefinitions = $deployedPolicyResources.policysetdefinitions.all
    $rawNonCompliantList = [System.Collections.ArrayList]::new()

    foreach ($policyState in $policyStates) {
        $policyAssignmentId = [string] $policyState.PolicyAssignmentId
        if ([string]::IsNullOrWhiteSpace($policyAssignmentId)) {
            continue
        }

        $policyAssignment = $null
        if ($policyAssignments.ContainsKey($policyAssignmentId)) {
            $policyAssignment = $policyAssignments.$policyAssignmentId
        }

        if ($OnlyCheckManagedAssignments.IsPresent) {
            if ($null -eq $policyAssignment -or $policyAssignment.pacOwner -ne 'thisPaC') {
                continue
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($OnlyDefaultEnforcementMode)) {
            $assignmentEnforcementMode = $null
            if ($null -ne $policyAssignment -and $policyAssignment.properties) {
                $assignmentEnforcementMode = [string] $policyAssignment.properties.enforcementMode
            }
            if ([string]::IsNullOrWhiteSpace($assignmentEnforcementMode)) {
                $assignmentEnforcementMode = 'Default'
            }
            if ($assignmentEnforcementMode -ine $OnlyDefaultEnforcementMode) {
                continue
            }
        }

        $policyAssignmentName = [string] $policyState.PolicyAssignmentName
        $policyAssignmentScope = [string] $policyState.PolicyAssignmentScope
        if ([string]::IsNullOrWhiteSpace($policyAssignmentScope) -and $null -ne $policyAssignment -and $policyAssignment.scope) {
            $policyAssignmentScope = [string] $policyAssignment.scope
        }

        $policyDefinitionId = [string] $policyState.PolicyDefinitionId
        $policyDefinitionReferenceId = [string] $policyState.PolicyDefinitionReferenceId
        $policyDefinitionName = [string] $policyState.PolicyDefinitionName
        $policyDefinition = $null
        if (-not [string]::IsNullOrWhiteSpace($policyDefinitionId) -and $policyDefinitions.ContainsKey($policyDefinitionId)) {
            $policyDefinition = $policyDefinitions.$policyDefinitionId
            if ([string]::IsNullOrWhiteSpace($policyDefinitionName)) {
                $policyDefinitionProperties = Get-PolicyResourceProperties $policyDefinition
                $policyDefinitionName = [string] $policyDefinitionProperties.displayName
            }
        }

        $policySetDefinitionId = [string] $policyState.PolicySetDefinitionId
        $policySetDefinitionName = [string] $policyState.PolicySetDefinitionName
        if ([string]::IsNullOrWhiteSpace($policySetDefinitionName) -and -not [string]::IsNullOrWhiteSpace($policySetDefinitionId) -and $policySetDefinitions.ContainsKey($policySetDefinitionId)) {
            $policySetDefinitionProperties = Get-PolicyResourceProperties $policySetDefinitions.$policySetDefinitionId
            $policySetDefinitionName = [string] $policySetDefinitionProperties.displayName
        }

        $policyDefinitionAction = Get-PolicyDefinitionActionFromStateOrDefinition -PolicyState $policyState -PolicyDefinition $policyDefinition
        $subscriptionId = [string] $policyState.SubscriptionId
        $resourceId = [string] $policyState.ResourceId
        if ([string]::IsNullOrWhiteSpace($subscriptionId) -and $resourceId -match '^/subscriptions/([0-9a-fA-F\-]{36})/') {
            $subscriptionId = $Matches[1]
        }

        if (-not (Test-PolicyStateFilterMatch -Filters $PolicyAssignmentFilter -Candidates @($policyAssignmentId, $policyAssignmentName))) {
            continue
        }
        if (-not (Test-PolicyStateFilterMatch -Filters $PolicyDefinitionFilter -Candidates @($policyDefinitionId, $policyDefinitionName))) {
            continue
        }
        if (-not (Test-PolicyStateFilterMatch -Filters $PolicySetDefinitionFilter -Candidates @($policySetDefinitionId, $policySetDefinitionName))) {
            continue
        }
        if (-not (Test-PolicyStateFilterMatch -Filters $PolicyEffectFilter -Candidates @($policyDefinitionAction))) {
            continue
        }

        $null = $rawNonCompliantList.Add([pscustomobject]@{
            properties = [pscustomobject]@{
                subscriptionId              = $subscriptionId
                resourceId                  = $resourceId
                policyAssignmentId          = $policyAssignmentId
                policyAssignmentName        = $policyAssignmentName
                policyAssignmentScope       = $policyAssignmentScope
                policySetDefinitionId       = $policySetDefinitionId
                policySetDefinitionName     = $policySetDefinitionName
                policyDefinitionId          = $policyDefinitionId
                policyDefinitionReferenceId = $policyDefinitionReferenceId
                policyDefinitionName        = $policyDefinitionName
                policyDefinitionAction      = $policyDefinitionAction
                complianceState             = [string] $policyState.ComplianceState
                timestamp                   = $policyState.Timestamp
            }
        })
    }

    Write-ModernStatus -Message "Collected $($rawNonCompliantList.Count) filtered remediation candidates" -Status "success" -Indent 2

    Write-Output $rawNonCompliantList -NoEnumerate
    Write-Output $deployedPolicyResources -NoEnumerate
    Write-Output $scopeTable -NoEnumerate
}
