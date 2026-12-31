function Build-ScopeTableForManagementGroup {
    [CmdletBinding()]
    param (
        [parameter(Mandatory = $true)] $ManagementGroup,
        [parameter(Mandatory = $true)] [hashtable] $ResourceGroupsBySubscriptionId,
        [parameter(Mandatory = $true)] $PacEnvironment,
        [parameter(Mandatory = $true)] [hashtable] $ScopeTable,
        [parameter(Mandatory = $false)] [bool] $IsExcluded = $false,
        [parameter(Mandatory = $false)] [bool] $IsInGlobalNotScope = $false,
        [parameter(Mandatory = $false)] [hashtable] $ParentTable = @{},
        [parameter(Mandatory = $false)] [hashtable] $ParentScopeDetails = $null
    )
    
    #region initialize variables
    $childrenTable = @{}
    $resourceGroupsTable = @{}
    $notScopesList = [System.Collections.ArrayList]::new()
    $notScopesTable = @{}
    $excludedScopesTable = @{}
    #endregion initialize variables

    #region get management group details
    $managementGroupType = $ManagementGroup.type
    $managementGroupId = $ManagementGroup.id
    $managementGroupName = $ManagementGroup.name
    $managementGroupDisplayName = $ManagementGroup.displayName
    $managementGroupChildren = $ManagementGroup.children
    if ($ManagementGroup.properties) {
        $managementGroupDisplayName = $ManagementGroup.properties.displayName
        $managementGroupChildren = $ManagementGroup.properties.children
    }
    #endregion get management group details

    #region build scope details
    $thisNotScope = $null
    if ($null -ne $ParentScopeDetails) {
        # the root node is never not in scope or excluded
        if (!$IsInGlobalNotScope) {
            # optimized
            foreach ($globalNotScope in $PacEnvironment.globalNotScopesManagementGroups) {
                if ($managementGroupId -like $globalNotScope) {
                    $thisNotScope = $managementGroupId
                    $IsInGlobalNotScope = $true
                    $IsExcluded = $true
                    break
                }
            }
        }
        if (!$IsExcluded) {
            # optimized
            foreach ($globalExcludedScope in $PacEnvironment.desiredState.globalExcludedScopesManagementGroups) {
                if ($managementGroupId -like $globalExcludedScope) {
                    $IsExcluded = $true
                    break
                }
            }
        }
    }
    $scopeDetails = @{
        id                  = $managementGroupId
        type                = $managementGroupType
        name                = $managementGroupName
        displayName         = $managementGroupDisplayName
        parentTable         = $ParentTable
        childrenTable       = $childrenTable
        resourceGroupsTable = $resourceGroupsTable
        notScopesList       = $notScopesList
        notScopesTable      = $notScopesTable
        excludedScopesTable = $excludedScopesTable
        isExcluded          = $IsExcluded
        isInGlobalNotScope  = $IsInGlobalNotScope
        state               = "Enabled"
        location            = "global"
    }
    if ($IsExcluded) {
        if (-not [string]::IsNullOrWhiteSpace($managementGroupId)) {
            Write-Host "Add to excludedScopesTable: key=$managementGroupId value=$($scopeDetails | ConvertTo-Json -Depth 2)"
            if ($managementGroupId -eq $null) {
                Write-Host "ERROR: Null key detected for excludedScopesTable.Add. Value: $scopeDetails"
                continue
            }
            Write-Host "Add to excludedScopesTable: key=$managementGroupId, value=$scopeDetails"
            $null = $excludedScopesTable.Add($managementGroupId, $scopeDetails)
        }
        else {
            Write-ModernStatus -Message "Skipping adding excluded scope with null/empty id" -Status "warning" -Indent 4
        }
    }
    if ($IsInGlobalNotScope) {
        if (-not [string]::IsNullOrWhiteSpace($managementGroupId)) {
            Write-Host "Add to notScopesTable: key=$managementGroupId value=$($scopeDetails | ConvertTo-Json -Depth 2)"
            if ($managementGroupId -eq $null) {
                Write-Host "ERROR: Null key detected for notScopesTable.Add. Value: $scopeDetails"
                continue
            }
            Write-Host "Add to notScopesTable: key=$managementGroupId, value=$scopeDetails"
            $null = $notScopesTable.Add($managementGroupId, $scopeDetails)
        }
        else {
            Write-ModernStatus -Message "Skipping adding not-scope with null/empty id" -Status "warning" -Indent 4
        }
        if ($null -ne $thisNotScope) {
            Write-Host "Add to notScopesList: value=$thisNotScope"
            if ($thisNotScope -eq $null) {
                Write-Host "ERROR: Null value detected for notScopesList.Add."
                continue
            }
            Write-Host "Add to notScopesList: value=$thisNotScope"
            $null = $notScopesList.Add($thisNotScope)
        }
    }
    $myChildrensParentTable = $ParentTable.Clone()
    if (-not [string]::IsNullOrWhiteSpace($managementGroupId)) {
        Write-Host "Add to myChildrensParentTable: key=$managementGroupId value=$($scopeDetails | ConvertTo-Json -Depth 2)"
        if ($managementGroupId -eq $null) {
            Write-Host "ERROR: Null key detected for myChildrensParentTable.Add. Value: $scopeDetails"
            continue
        }
        Write-Host "Add to myChildrensParentTable: key=$managementGroupId, value=$scopeDetails"
        $null = $myChildrensParentTable.Add($managementGroupId, $scopeDetails)
    }
    #endregion build scope details

    #region recurse down the tree
    if ($null -ne $managementGroupChildren) {
        foreach ($child in $managementGroupChildren) {
            $childId = $child.id
            $childScopeDetails = $null
            if ($child.type -eq "/subscriptions") {
                $childScopeDetails = Build-ScopeTableForSubscription `
                    -SubscriptionId $child.name `
                    -SubscriptionName $child.displayName `
                    -ResourceGroupsBySubscriptionId $ResourceGroupsBySubscriptionId `
                    -PacEnvironment $PacEnvironment `
                    -ScopeTable $ScopeTable `
                    -IsExcluded $IsExcluded `
                    -IsInGlobalNotScope $IsInGlobalNotScope `
                    -ParentTable $myChildrensParentTable `
                    -ParentScopeDetails $scopeDetails
            }
            else {
                $childScopeDetails = Build-ScopeTableForManagementGroup `
                    -ManagementGroup $child `
                    -ResourceGroupsBySubscriptionId $ResourceGroupsBySubscriptionId `
                    -PacEnvironment $PacEnvironment `
                    -ScopeTable $ScopeTable `
                    -IsExcluded $IsExcluded `
                    -IsInGlobalNotScope $IsInGlobalNotScope `
                    -ParentTable $myChildrensParentTable `
                    -ParentScopeDetails $scopeDetails
            }
            if ([string]::IsNullOrWhiteSpace($childId)) {
                Write-ModernStatus -Message "Skipping child with null or empty id under $managementGroupId" -Status "warning" -Indent 4
            }
            else {
                Write-Host "Add to ScopeTable: key=$childId value=$($childScopeDetails | ConvertTo-Json -Depth 2)"
                if ($childId -eq $null) {
                    Write-Host "ERROR: Null key detected for ScopeTable.Add. Value: $childScopeDetails"
                    continue
                }
                Write-Host "Add to ScopeTable: key=$childId, value=$childScopeDetails"
                $null = $ScopeTable.Add($childId, $childScopeDetails)
            }
        }
    }
    #endregion recurse down the tree

    #region augment this parents scope's details with this management group's details
    if ($null -ne $ParentScopeDetails) {
        $parentScopeChildrenTable = $ParentScopeDetails.childrenTable
        $parentScopeResourceGroupsTable = $ParentScopeDetails.resourceGroupsTable
        $parentScopeNotScopesList = $ParentScopeDetails.notScopesList
        $parentScopeNotScopesTable = $ParentScopeDetails.notScopesTable
        $parentScopeExcludedScopesTable = $ParentScopeDetails.excludedScopesTable


        foreach ($child in $childrenTable.Keys) {
            if (-not [string]::IsNullOrWhiteSpace($child)) {
                Write-Host "Add to parentScopeChildrenTable: key=$child value=$($childrenTable.$child | ConvertTo-Json -Depth 2)"
                if ($child -eq $null) {
                    Write-Host "ERROR: Null key detected for parentScopeChildrenTable.Add. Value: $childrenTable.$child"
                    continue
                }
                Write-Host "Add to parentScopeChildrenTable: key=$child, value=$childrenTable.$child"
                $null = $parentScopeChildrenTable.Add($child, $childrenTable.$child)
            }
            else {
                Write-ModernStatus -Message "Skipping adding child with null/empty key to parent children table" -Status "warning" -Indent 4
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($managementGroupId)) {
            Write-Host "Add to parentScopeChildrenTable: key=$managementGroupId value=$($scopeDetails | ConvertTo-Json -Depth 2)"
            if ($managementGroupId -eq $null) {
                Write-Host "ERROR: Null key detected for parentScopeChildrenTable.Add. Value: $scopeDetails"
                continue
            }
            Write-Host "Add to parentScopeChildrenTable: key=$managementGroupId, value=$scopeDetails"
            $null = $parentScopeChildrenTable.Add($managementGroupId, $scopeDetails)
        }
        else {
            Write-ModernStatus -Message "Skipping adding this management group to parent children table due to null/empty id" -Status "warning" -Indent 4
        }

        foreach ($resourceGroup in $resourceGroupsTable.Keys) {
            if (-not [string]::IsNullOrWhiteSpace($resourceGroup)) {
                Write-Host "Add to parentScopeResourceGroupsTable: key=$resourceGroup value=$($resourceGroupsTable.$resourceGroup | ConvertTo-Json -Depth 2)"
                if ($resourceGroup -eq $null) {
                    Write-Host "ERROR: Null key detected for parentScopeResourceGroupsTable.Add. Value: $resourceGroupsTable.$resourceGroup"
                    continue
                }
                Write-Host "Add to parentScopeResourceGroupsTable: key=$resourceGroup, value=$resourceGroupsTable.$resourceGroup"
                $null = $parentScopeResourceGroupsTable.Add($resourceGroup, $resourceGroupsTable.$resourceGroup)
            }
            else {
                Write-ModernStatus -Message "Skipping adding resource group with null/empty id to parent resource groups table" -Status "warning" -Indent 4
            }
        }

        Write-Host "AddRange to parentScopeNotScopesList: values=$($notScopesList | ConvertTo-Json -Depth 2)"
        $null = $parentScopeNotScopesList.AddRange($notScopesList)
        foreach ($notScope in $notScopesTable.Keys) {
            if (-not [string]::IsNullOrWhiteSpace($notScope)) {
                Write-Host "Add to parentScopeNotScopesTable: key=$notScope value=$($notScopesTable.$notScope | ConvertTo-Json -Depth 2)"
                if ($notScope -eq $null) {
                    Write-Host "ERROR: Null key detected for parentScopeNotScopesTable.Add. Value: $notScopesTable.$notScope"
                    continue
                }
                Write-Host "Add to parentScopeNotScopesTable: key=$notScope, value=$notScopesTable.$notScope"
                $null = $parentScopeNotScopesTable.Add($notScope, $notScopesTable.$notScope)
            }
            else {
                Write-ModernStatus -Message "Skipping adding not-scope with null/empty id to parent not-scopes table" -Status "warning" -Indent 4
            }
        }

        foreach ($excludedScope in $excludedScopesTable.Keys) {
            if (-not [string]::IsNullOrWhiteSpace($excludedScope)) {
                Write-Host "Add to parentScopeExcludedScopesTable: key=$excludedScope value=$($excludedScopesTable.$excludedScope | ConvertTo-Json -Depth 2)"
                if ($excludedScope -eq $null) {
                    Write-Host "ERROR: Null key detected for parentScopeExcludedScopesTable.Add. Value: $excludedScopesTable.$excludedScope"
                    continue
                }
                Write-Host "Add to parentScopeExcludedScopesTable: key=$excludedScope, value=$excludedScopesTable.$excludedScope"
                $null = $parentScopeExcludedScopesTable.Add($excludedScope, $excludedScopesTable.$excludedScope)
            }
            else {
                Write-ModernStatus -Message "Skipping adding excluded-scope with null/empty id to parent excluded-scopes table" -Status "warning" -Indent 4
            }
        }
    }
    #endregion augment this parents scope's details with this management group's details

    return $scopeDetails
}