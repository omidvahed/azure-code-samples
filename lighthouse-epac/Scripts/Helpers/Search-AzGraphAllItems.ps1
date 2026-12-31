function Search-AzGraphAllItems {
    param (
        [string] $Query,
        [hashtable] $ScopeSplat = @{ UseTenantScope = $true },
        $ProgressItemName,
        $ProgressIncrement = 1000
    )

    function Get-GraphPageItems {
        param(
            $Page
        )

        if ($null -eq $Page) {
            return @()
        }

        if ($Page.PSObject.Properties.Name -contains 'Data' -and $null -ne $Page.Data) {
            return @($Page.Data)
        }

        return @($Page)
    }

    function Add-GraphItemsToList {
        param(
            [System.Collections.ArrayList] $TargetList,
            $Items
        )

        foreach ($item in @($Items)) {
            $null = $TargetList.Add($item)
        }
    }

    function Invoke-SearchAzGraphPage {
        param(
            [hashtable] $GraphSearchSplat,
            [string] $ItemName,
            [int] $MaxAttempts = 5
        )

        $attempt = 0
        $lastExceptionMessage = $null
        do {
            try {
                return Search-AzGraph @GraphSearchSplat -ErrorAction Stop
            }
            catch {
                $attempt++
                $lastExceptionMessage = $_.Exception.Message
                Write-ModernStatus -Message "Search-AzGraph attempt $attempt failed for ${ItemName}: $lastExceptionMessage" -Status "warning" -Indent 4
                if ($attempt -lt $MaxAttempts) {
                    Start-Sleep -Seconds ([Math]::Min($attempt * 2, 10))
                }
            }
        } until ($attempt -ge $MaxAttempts)

        throw "Search-AzGraph failed after $MaxAttempts attempts for ${ItemName}. Last error: $lastExceptionMessage"
    }

    $pageSize = [Math]::Max([int]$ProgressIncrement, 1)
    $searchSplat = @{
        Query = $Query
        First = $pageSize
    }

    if ($ScopeSplat.ManagementGroup) {
        $searchSplat.ManagementGroup = $ScopeSplat.ManagementGroup
    }
    elseif ($ScopeSplat.Subscription) {
        $searchSplat.Subscription = @($ScopeSplat.Subscription)
    }
    elseif ($ScopeSplat.ManagementGroups) {
        $searchSplat.ManagementGroup = $ScopeSplat.ManagementGroups[0]
    }
    elseif ($ScopeSplat.Subscriptions) {
        $searchSplat.Subscription = $ScopeSplat.Subscriptions
    }
    else {
        $searchSplat.UseTenantScope = $true
    }

    [System.Collections.ArrayList] $data = [System.Collections.ArrayList]::new()

    $page = Invoke-SearchAzGraphPage -GraphSearchSplat $searchSplat -ItemName $ProgressItemName
    while ($null -ne $page) {
        $pageItems = Get-GraphPageItems -Page $page
        if ($pageItems.Count -gt 0) {
            Add-GraphItemsToList -TargetList $data -Items $pageItems
            if ($data.Count % $pageSize -eq 0) {
                Write-ModernStatus -Message "Retrieved $($data.Count) $ProgressItemName" -Status "info" -Indent 4
            }
        }

        if ($null -eq $page.SkipToken -or [string]::IsNullOrWhiteSpace([string] $page.SkipToken)) {
            break
        }

        $searchSplat.SkipToken = $page.SkipToken
        $page = Invoke-SearchAzGraphPage -GraphSearchSplat $searchSplat -ItemName $ProgressItemName
    }

    if ($data.Count -gt 0) {
        if ($data.Count % $pageSize -ne 0) {
            Write-ModernStatus -Message "Retrieved $($data.Count) $ProgressItemName" -Status "success" -Indent 4
        }
    }
    else {
        Write-ModernStatus -Message "No $ProgressItemName found" -Status "info" -Indent 4
    }
    Write-Output $data -NoEnumerate
}
