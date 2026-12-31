function Get-AzManagementGroupRestMethod {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)] [string] $GroupId,
        [switch] $Expand,
        [switch] $Recurse
    )

    # helper to call management group REST API
    function Get-ManagementGroup([string]$id) {
        $api = "/providers/Microsoft.Management/managementGroups/$id?api-version=2020-05-01"
        $resp = Invoke-AzRest -Path $api -Method GET -ErrorAction Stop
        return $resp.Content | ConvertFrom-Json
    }

    function Get-ManagementGroupChildren([string]$id) {
        $api = "/providers/Microsoft.Management/managementGroups/$id/children?api-version=2020-05-01"
        $resp = Invoke-AzRest -Path $api -Method GET -ErrorAction Stop
        $body = $resp.Content | ConvertFrom-Json
        if ($null -ne $body.value) { return $body.value } else { return @() }
    }

    try {
        $root = Get-ManagementGroup -id $GroupId
        if ($Recurse) {
            function Build-Children($mg) {
                $children = @()
                $rawChildren = Get-ManagementGroupChildren -id $mg.name
                foreach ($c in $rawChildren) {
                    if ($null -eq $c.id -or [string]::IsNullOrWhiteSpace($c.id)) {
                        Write-Host "Warning: skipping management-group child with missing id: $($c | ConvertTo-Json -Depth 2)"
                        continue
                    }
                    if ($null -eq $c.name -or [string]::IsNullOrWhiteSpace($c.name)) {
                        Write-Host "Warning: skipping management-group child with missing name: $($c | ConvertTo-Json -Depth 2)"
                        continue
                    }
                    $childObj = @{ id = $c.id; name = $c.name; displayName = $c.properties.displayName; type = $c.type; properties = $c.properties }
                    if ($Recurse) { $childObj.children = Build-Children -mg $c }
                    $children += $childObj
                }
                return $children
            }
            $rootChildren = Build-Children -mg $root
            # attach children into properties.children for compatibility
            if ($null -eq $root.properties) { $root | Add-Member -MemberType NoteProperty -Name properties -Value @{ } -Force }
            $root.properties.children = $rootChildren
        }
        return $root
    }
    catch {
        throw $_
    }
}
