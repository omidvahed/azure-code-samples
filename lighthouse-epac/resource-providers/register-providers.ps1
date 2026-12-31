$rootMgId = "alz"

$providers = @(
    "Microsoft.PolicyInsights",
    "Microsoft.ManagedServices"
)

function Get-MgTree {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ManagementGroupId
    )

    az account management-group show `
        --name $ManagementGroupId `
        --expand `
        --recurse `
        -o json | ConvertFrom-Json
}

function Collect-MgAndSubscriptionIds {
    param(
        [Parameter(Mandatory = $true)]
        $Node,

        [Parameter(Mandatory = $true)]
        [ref]$ManagementGroups,

        [Parameter(Mandatory = $true)]
        [ref]$Subscriptions
    )

    if (-not $Node) {
        return
    }

    # Current management group
    if ($Node.name) {
        [void]$ManagementGroups.Value.Add($Node.name)
    }

    # Child collection is usually under properties.children
    $children = $null
    if ($Node.properties -and $Node.properties.children) {
        $children = $Node.properties.children
    }
    elseif ($Node.children) {
        $children = $Node.children
    }

    if (-not $children) {
        return
    }

    foreach ($child in $children) {
        $childType = $null
        if ($child.type) {
            $childType = $child.type
        }
        elseif ($child.properties -and $child.properties.type) {
            $childType = $child.properties.type
        }
        elseif ($child.childType) {
            $childType = $child.childType
        }

        $childName = $null
        if ($child.name) {
            $childName = $child.name
        }
        elseif ($child.properties -and $child.properties.name) {
            $childName = $child.properties.name
        }

        $childId = $null
        if ($child.id) {
            $childId = $child.id
        }
        elseif ($child.properties -and $child.properties.id) {
            $childId = $child.properties.id
        }

        $isSubscription = $false
        $isManagementGroup = $false

        if ($childType -match "subscription" -or $childId -match "/subscriptions/") {
            $isSubscription = $true
        }
        elseif ($childType -match "managementgroup" -or $childId -match "/managementGroups/") {
            $isManagementGroup = $true
        }

        if ($isSubscription) {
            $subId = $null

            if ($childName -match '^[0-9a-fA-F-]{36}$') {
                $subId = $childName
            }
            elseif ($childId -match "/subscriptions/([^/]+)$") {
                $subId = $matches[1]
            }

            if ($subId) {
                [void]$Subscriptions.Value.Add($subId)
            }
            else {
                Write-Warning "Could not determine subscription ID from child: $($child | ConvertTo-Json -Depth 20 -Compress)"
            }
        }
        elseif ($isManagementGroup) {
            Collect-MgAndSubscriptionIds -Node $child -ManagementGroups $ManagementGroups -Subscriptions $Subscriptions
        }
    }
}

Write-Host "Loading management group hierarchy from root: $rootMgId"
$tree = Get-MgTree -ManagementGroupId $rootMgId

$mgSet = New-Object 'System.Collections.Generic.HashSet[string]'
$subSet = New-Object 'System.Collections.Generic.HashSet[string]'

Collect-MgAndSubscriptionIds -Node $tree -ManagementGroups ([ref]$mgSet) -Subscriptions ([ref]$subSet)

if ($mgSet.Count -eq 0) {
    Write-Error "No management groups discovered under root '$rootMgId'."
    exit 1
}

Write-Host ""
Write-Host "Management groups discovered:"
$mgSet | Sort-Object | ForEach-Object { Write-Host "- $_" }

Write-Host ""
Write-Host "Subscriptions discovered:"
$subSet | Sort-Object | ForEach-Object { Write-Host "- $_" }

# 1) Attempt registration at management-group scope for every MG in the hierarchy
Write-Host ""
Write-Host "Registering providers at management-group scope..."
foreach ($mgId in ($mgSet | Sort-Object)) {
    foreach ($providerNamespace in $providers) {
        Write-Host "Registering $providerNamespace on management group: $mgId"
        az provider register `
            --namespace $providerNamespace `
            --management-group-id $mgId `
            --wait

        if ($LASTEXITCODE -ne 0) {
            Write-Warning "Management-group registration failed for $providerNamespace on $mgId. Continuing."
        }
    }
}

# 2) Register in every subscription under the hierarchy
Write-Host ""
Write-Host "Registering providers in subscriptions..."
foreach ($subId in ($subSet | Sort-Object)) {
    foreach ($providerNamespace in $providers) {
        Write-Host "Registering $providerNamespace in subscription: $subId"
        az provider register `
            --namespace $providerNamespace `
            --subscription $subId `
            --wait

        if ($LASTEXITCODE -ne 0) {
            Write-Warning "Subscription registration failed for $providerNamespace in $subId"
        }
    }
}

# 3) Verify subscription registrations
Write-Host ""
Write-Host "Per-subscription registration state:"
foreach ($subId in ($subSet | Sort-Object)) {
    foreach ($providerNamespace in $providers) {
        $state = az provider show `
            --namespace $providerNamespace `
            --subscription $subId `
            --query registrationState `
            -o tsv

        Write-Host "$subId : $providerNamespace : $state"
    }
}
