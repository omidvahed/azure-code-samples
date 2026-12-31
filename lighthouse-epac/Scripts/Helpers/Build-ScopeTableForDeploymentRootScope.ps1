function Build-ScopeTableForDeploymentRootScope {

    param(
        [hashtable] $PacEnvironment
    )

    $deploymentRootScope = $PacEnvironment.deploymentRootScope
    $tenantId = $PacEnvironment.tenantId
    
    Write-ModernSection -Title "Building Scope Tree" -Color Blue
    Write-ModernStatus -Message "Environment: $($PacEnvironment.pacSelector)" -Status "info" -Indent 2
    Write-ModernStatus -Message "Root scope: $($deploymentRootScope -replace '/providers/Microsoft.Management','')" -Status "info" -Indent 2

    function Get-ManagementGroupSubscriptionIds {
        param(
            $ManagementGroupNode
        )

        [System.Collections.ArrayList] $subscriptionIds = [System.Collections.ArrayList]::new()

        function Add-ChildSubscriptionIds {
            param(
                $Node,
                [System.Collections.ArrayList] $Ids
            )

            $children = @()
            if ($Node.properties -and $null -ne $Node.properties.children) {
                $children = @($Node.properties.children)
            }
            elseif ($null -ne $Node.children) {
                $children = @($Node.children)
            }

            foreach ($child in $children) {
                if ($child.type -eq "/subscriptions") {
                    if (-not [string]::IsNullOrWhiteSpace($child.name) -and -not $Ids.Contains($child.name)) {
                        $null = $Ids.Add($child.name)
                    }
                }
                else {
                    Add-ChildSubscriptionIds -Node $child -Ids $Ids
                }
            }
        }

        Add-ChildSubscriptionIds -Node $ManagementGroupNode -Ids $subscriptionIds
        return @($subscriptionIds)
    }

    $scopeTable = @{}
    $tenantId = $PacEnvironment.tenantId
    $resourceGroupsBySubscriptionId = @{}
    $deploymentRootScopeSubscriptionId = $null
    $deploymentRootScopeManagementGroupName = $null
    $managementGroup = $null
    $scopeSplat = $null
    $resourceGroupQuery = "resourcecontainers | where type == 'microsoft.resources/subscriptions/resourcegroups'"
    if ($deploymentRootScope.StartsWith("/providers/Microsoft.Management/managementGroups/")) {
        $deploymentRootScopeManagementGroupName = $deploymentRootScope -replace "/providers/Microsoft.Management/managementGroups/"
        $managementGroup = Get-AzManagementGroupRestMethod -GroupId $deploymentRootScopeManagementGroupName -Expand -Recurse -ErrorAction Stop
    }
    elseif ($deploymentRootScope.StartsWith("/subscriptions/") -and $deploymentRootScope -notLike "*/resourceGroups/*") {
        $deploymentRootScopeSubscriptionId = $deploymentRootScope -replace "/subscriptions/"
        $scopeSplat = @{
            Subscription = $deploymentRootScopeSubscriptionId
        }
        $resourceGroupQuery = "resourcecontainers | where type == 'microsoft.resources/subscriptions/resourcegroups' and subscriptionId == '$($deploymentRootScopeSubscriptionId)'"
    }
    else {
        throw "Invalid deploymentRootScope: $deploymentRootScope"
    }

    #region collect resource groups
    [System.Collections.ArrayList] $resourceGroups = [System.Collections.ArrayList]::new()
    if ($null -ne $managementGroup) {
        $subscriptionIds = Get-ManagementGroupSubscriptionIds -ManagementGroupNode $managementGroup
        Write-ModernStatus -Message "Resolved $($subscriptionIds.Count) subscriptions under management group $deploymentRootScopeManagementGroupName" -Status "info" -Indent 2

        if ($subscriptionIds.Count -gt 0) {
            $batchSize = 100
            for ($index = 0; $index -lt $subscriptionIds.Count; $index += $batchSize) {
                $lastIndex = [Math]::Min($index + $batchSize - 1, $subscriptionIds.Count - 1)
                $subscriptionBatch = $subscriptionIds[$index..$lastIndex]
                $batchNumber = [Math]::Floor($index / $batchSize) + 1
                $batchCount = [Math]::Ceiling($subscriptionIds.Count / $batchSize)
                Write-ModernStatus -Message "Querying resource groups for subscription batch $batchNumber of $batchCount" -Status "info" -Indent 2

                $batchResourceGroups = Search-AzGraphAllItems `
                    -Query $resourceGroupQuery `
                    -ScopeSplat @{ Subscriptions = $subscriptionBatch } `
                    -ProgressItemName "Resource Groups"

                if ($null -ne $batchResourceGroups -and $batchResourceGroups.Count -gt 0) {
                    $null = $resourceGroups.AddRange(@($batchResourceGroups))
                }
            }
        }
    }
    else {
        $resourceGroups = Search-AzGraphAllItems `
            -Query $resourceGroupQuery `
            -ScopeSplat $scopeSplat `
            -ProgressItemName "Resource Groups"
    }
    Write-ModernStatus -Message "Processing $($resourceGroups.Count) Resource Groups..." -Status "info" -Indent 2
    foreach ($resourceGroup in $resourceGroups) {
        $subscriptionId = $resourceGroup.subscriptionId
        $id = $resourceGroup.id
        if ($PacEnvironment.desiredState.excludeSubscriptions) {
            $isExcluded = $true
        }
        else {
            $isExcluded = $false
        }
        $isInGlobalNotScope = $false
        foreach ($globalNotScope in $PacEnvironment.globalNotScopesResourceGroups) {
            if ($id -like $globalNotScope) {
                $isExcluded = $true
                $isInGlobalNotScope = $true
                break
            }
        }
        if (!$isExcluded) {
            foreach ($excludedScope in $PacEnvironment.globalExcludedScopesResourceGroups) {
                if ($id -like $excludedScope) {
                    $isExcluded = $true
                    break
                }
            }
        }
        $scopeDetails = @{
            id                  = $resourceGroup.id
            type                = $resourceGroup.type
            name                = $resourceGroup.name
            displayName         = $resourceGroup.name
            parentTable         = @{}
            childrenTable       = @{}
            resourceGroupsTable = @{}
            notScopesList       = [System.Collections.ArrayList]::new()
            notScopesTable      = @{}
            excludedScopesTable = @{}
            isExcluded          = $isExcluded
            isInGlobalNotScope  = $isInGlobalNotScope
            state               = $resourceGroup.properties.provisioningState
            location            = $resourceContainer.location
        }

        $resourceGroupList = $null
        if ($resourceGroupsBySubscriptionId.ContainsKey($subscriptionId)) {
            $resourceGroupList = $resourceGroupsBySubscriptionId.$subscriptionId
        }
        else {
            $resourceGroupList = [System.Collections.ArrayList]::new()
            if ($subscriptionId -eq $null) {
                Write-Host "ERROR: Null key detected for resourceGroupsBySubscriptionId.Add. Value: $resourceGroupList"
                continue
            }
            Write-Host "Add to resourceGroupsBySubscriptionId: key=$subscriptionId, value=$resourceGroupList"
            $null = $resourceGroupsBySubscriptionId.Add($subscriptionId, $resourceGroupList)
        }
        if ($scopeDetails -eq $null) {
            Write-Host "ERROR: Null value detected for resourceGroupList.Add."
            continue
        }
        Write-Host "Add to resourceGroupList: value=$scopeDetails"
        $null = $resourceGroupList.Add($scopeDetails)
    }
    #endregion collect resource groups

    #region process subscriptions and/or management groups
    $scopeDetails = $null
    if ($null -ne $deploymentRootScopeSubscriptionId) {
        $subscription = Get-AzSubscription -SubscriptionId $deploymentRootScopeSubscriptionId -TenantId $tenantId -ErrorAction Stop
        $subscriptionId = $subscription.Id
        $scopeDetails = Build-ScopeTableForSubscription `
            -SubscriptionId $subscriptionId `
            -SubscriptionName $subscription.Name `
            -ResourceGroupsBySubscriptionId $resourceGroupsBySubscriptionId `
            -PacEnvironment $PacEnvironment `
            -ScopeTable $scopeTable
    }
    else {
        $scopeDetails = Build-ScopeTableForManagementGroup `
            -ManagementGroup $managementGroup `
            -ResourceGroupsBySubscriptionId $resourceGroupsBySubscriptionId `
            -PacEnvironment $PacEnvironment `
            -ScopeTable $scopeTable
    }
    if (-not [string]::IsNullOrWhiteSpace($scopeDetails.id)) {
        if ($scopeDetails.id -eq $null) {
            Write-Host "ERROR: Null key detected for scopeTable.Add. Value: $scopeDetails"
            continue
        }
        Write-Host "Add to scopeTable: key=$($scopeDetails.id), value=$scopeDetails"
        $null = $scopeTable.Add($scopeDetails.id, $scopeDetails)
    }
    else {
        Write-ModernStatus -Message "Root scope had null or empty id; skipping id entry and adding as 'root' only" -Status "warning" -Indent 2
        # Also register the original deployment root scope string so assignments referencing
        # the full scope (e.g. /providers/Microsoft.Management/managementGroups/alz)
        # can be resolved against the scope table.
        if (-not [string]::IsNullOrWhiteSpace($deploymentRootScope)) {
            if ($scopeTable.ContainsKey($deploymentRootScope)) {
                Write-Host "ScopeTable already contains key=$deploymentRootScope"
            }
            else {
                Write-Host "Add to scopeTable: key=$deploymentRootScope, value=$scopeDetails"
                $null = $scopeTable.Add($deploymentRootScope, $scopeDetails)
            }
        }
    }
    if ($scopeDetails -eq $null) {
        Write-Host "ERROR: Null value detected for scopeTable.Add with key 'root'."
        continue
    }
    Write-Host "Add to scopeTable: key=root, value=$scopeDetails"
    $null = $scopeTable.Add("root", $scopeDetails)

    # count each type of scope
    $numberOfManagementGroups = 0
    $numberOfSubscriptions = 0
    $numberofResourceGroups = 0
    foreach ($scopeDetails in $scopeTable.Values) {
        if ($scopeDetails.type -eq "Microsoft.Management/managementGroups") {
            $numberOfManagementGroups++
        }
        elseif ($scopeDetails.type -eq "/subscriptions") {
            $numberOfSubscriptions++
        }
        elseif ($scopeDetails.type -eq "microsoft.resources/subscriptions/resourcegroups") {
            $numberofResourceGroups++
        }
    }
    #endregion process subscriptions and/or management groups

    Write-ModernSection -Title "Scope Tree Complete" -Color Green
    if ($numberOfManagementGroups -gt 0) {
        $numberOfManagementGroups-- # subtract 1 for the root scope
        Write-ModernStatus -Message "Management groups: $($numberOfManagementGroups)" -Status "success" -Indent 2
    }
    if ($deploymentRootScope.StartsWith("/subscriptions/")) {
        $numberOfSubscriptions-- # subtract 1 for the root scope
    }
    Write-ModernStatus -Message "Subscriptions: $($numberOfSubscriptions)" -Status "success" -Indent 2
    Write-ModernStatus -Message "Resource groups: $($numberofResourceGroups)" -Status "success" -Indent 2

    return $scopeTable
}