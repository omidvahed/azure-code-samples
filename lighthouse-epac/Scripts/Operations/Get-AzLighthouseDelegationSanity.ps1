#Requires -PSEdition Core

<#!
.SYNOPSIS
Generates a sanity report for Azure Lighthouse delegations across the EPAC deployment scope.

.DESCRIPTION
This script inventories subscription-level Azure Lighthouse registrations and compares delegations
from the configured managing tenant against the desired EPAC policy assignment. It is intended to
run before reset/remediation so a pipeline can report whether subscriptions are already clean,
need a reset, or contain foreign Lighthouse delegations that will be left untouched.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false, Position = 0)]
    [string] $PacEnvironmentSelector,

    [Parameter(Mandatory = $false)]
    [string] $DefinitionsRootFolder,

    [Parameter(Mandatory = $false)]
    [bool] $Interactive = $true,

    [Parameter(Mandatory = $false)]
    [string] $PolicyAssignmentName = 'Deploy-AzureLighthouse',

    [Parameter(Mandatory = $false)]
    [string] $OutputPath
)

. "$PSScriptRoot/../Helpers/Add-HelperScripts.ps1"

function Convert-ArmPathToUri {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path
    )

    if ($Path -match '^https://') {
        return $Path
    }

    if ($Path[0] -ne '/') {
        $Path = "/$Path"
    }

    $pathParts = $Path -split '\?', 2
    $resourcePath = $pathParts[0]
    $uriBuilder = [System.UriBuilder]::new('https://management.azure.com')
    $uriBuilder.Path = $resourcePath

    if ($pathParts.Count -gt 1 -and -not [string]::IsNullOrWhiteSpace($pathParts[1])) {
        $uriBuilder.Query = $pathParts[1]
    }

    return $uriBuilder.Uri.AbsoluteUri
}

function Get-ArmAuthHeader {
    [CmdletBinding()]
    param()

    $token = Get-AzAccessToken -ResourceUrl 'https://management.azure.com/'
    $accessToken = $token.Token
    if ($accessToken -is [System.Security.SecureString]) {
        $accessToken = [System.Net.NetworkCredential]::new('', $accessToken).Password
    }

    return @{ Authorization = "Bearer $accessToken" }
}

function Get-HttpExceptionDetails {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [System.Management.Automation.ErrorRecord] $ErrorRecord
    )

    $statusCode = $null
    $content = ''
    $response = $ErrorRecord.Exception.Response

    if ($null -ne $response) {
        if ($response.PSObject.Properties.Name -contains 'StatusCode') {
            $rawStatusCode = $response.StatusCode
            if ($rawStatusCode -is [int]) {
                $statusCode = $rawStatusCode
            }
            elseif ($rawStatusCode.PSObject.Properties.Name -contains 'value__') {
                $statusCode = $rawStatusCode.value__
            }
            else {
                $statusCode = [string]$rawStatusCode
            }
        }

        if ($response.PSObject.Properties.Name -contains 'Content' -and $null -ne $response.Content) {
            try {
                $content = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            }
            catch {
                $content = ''
            }
        }
        elseif ($response.PSObject.Methods.Name -contains 'GetResponseStream') {
            try {
                $reader = New-Object System.IO.StreamReader($response.GetResponseStream())
                $content = $reader.ReadToEnd()
            }
            catch {
                $content = ''
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($content) -and $ErrorRecord.ErrorDetails) {
        $content = $ErrorRecord.ErrorDetails.Message
    }

    return @{
        StatusCode = $statusCode
        Content = $content
    }
}

function Invoke-ArmGetJson {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path
    )

    $uri = Convert-ArmPathToUri -Path $Path
    try {
        $response = Invoke-WebRequest -Uri $uri -Method GET -Headers (Get-ArmAuthHeader)
    }
    catch {
        $httpError = Get-HttpExceptionDetails -ErrorRecord $_
        throw "ARM GET failed for URI '$uri': $($httpError.StatusCode) $($httpError.Content)"
    }

    return $response.Content | ConvertFrom-Json -Depth 100
}

function Convert-AuthorizationToComparableString {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [psobject] $Authorization
    )

    $delegated = @($Authorization.delegatedRoleDefinitionIds | Sort-Object)
    $normalized = [ordered]@{
        principalId = [string]$Authorization.principalId
        principalIdDisplayName = [string]$Authorization.principalIdDisplayName
        roleDefinitionId = [string]$Authorization.roleDefinitionId
        delegatedRoleDefinitionIds = $delegated
    }
    return ($normalized | ConvertTo-Json -Compress -Depth 10)
}

function Convert-EligibleAuthorizationToComparableString {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [psobject] $Authorization
    )

    $jit = $Authorization.justInTimeAccessPolicy
    $normalized = [ordered]@{
        principalId = [string]$Authorization.principalId
        principalIdDisplayName = [string]$Authorization.principalIdDisplayName
        roleDefinitionId = [string]$Authorization.roleDefinitionId
        multiFactorAuthProvider = [string]$jit.multiFactorAuthProvider
        maximumActivationDuration = [string]$jit.maximumActivationDuration
    }
    return ($normalized | ConvertTo-Json -Compress -Depth 10)
}

function Compare-JsonStringCollections {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string[]] $Desired,

        [Parameter(Mandatory = $true)]
        [string[]] $Current
    )

    $desiredSorted = @($Desired | Sort-Object)
    $currentSorted = @($Current | Sort-Object)

    if ($desiredSorted.Count -ne $currentSorted.Count) {
        return $false
    }

    for ($index = 0; $index -lt $desiredSorted.Count; $index++) {
        if ($desiredSorted[$index] -ne $currentSorted[$index]) {
            return $false
        }
    }

    return $true
}

$InformationPreference = 'Continue'

Write-ModernHeader -Title 'Enterprise Policy as Code (EPAC)' -Subtitle 'Azure Lighthouse Sanity Check' -HeaderColor Cyan -SubtitleColor DarkCyan

$pacEnvironment = Select-PacEnvironment $PacEnvironmentSelector -DefinitionsRootFolder $DefinitionsRootFolder -Interactive $Interactive
$null = Set-AzCloudTenantSubscription -Cloud $pacEnvironment.cloud -TenantId $pacEnvironment.tenantId -Interactive $pacEnvironment.interactive -DeploymentDefaultContext $pacEnvironment.defaultContext

$assignmentPath = "$($pacEnvironment.deploymentRootScope)/providers/Microsoft.Authorization/policyAssignments/${PolicyAssignmentName}?api-version=2022-06-01"
$policyAssignment = Invoke-ArmGetJson -Path $assignmentPath

$managedByName = [string]$policyAssignment.properties.parameters.managedByName.value
$managedByTenantId = [string]$policyAssignment.properties.parameters.managedByTenantId.value
$desiredAuthorizations = @($policyAssignment.properties.parameters.managedByAuthorizations.value | ForEach-Object { Convert-AuthorizationToComparableString -Authorization $_ })
$desiredEligibleAuthorizations = @($policyAssignment.properties.parameters.eligibleAuthorizations.value | ForEach-Object { Convert-EligibleAuthorizationToComparableString -Authorization $_ })

if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $outputFolder = if ($env:PAC_OUTPUT_FOLDER) { $env:PAC_OUTPUT_FOLDER } else { 'Output' }
    if (-not [System.IO.Path]::IsPathRooted($outputFolder)) {
        $outputFolder = Join-Path (Get-Location) $outputFolder
    }
    $OutputPath = Join-Path $outputFolder ("lighthouse-sanity-{0}.json" -f $pacEnvironment.pacEnvironmentSelector)
}

$outputDirectory = Split-Path -Path $OutputPath -Parent
if (-not (Test-Path -Path $outputDirectory)) {
    $null = New-Item -Path $outputDirectory -ItemType Directory -Force
}

$scopeTable = Build-ScopeTableForDeploymentRootScope -PacEnvironment $pacEnvironment
$subscriptionEntries = @($scopeTable.Values | Where-Object { $_.type -eq '/subscriptions' -and -not $_.isExcluded } | Group-Object id | ForEach-Object { $_.Group[0] })

$results = [System.Collections.ArrayList]::new()

foreach ($subscriptionEntry in $subscriptionEntries) {
    $subscriptionId = $subscriptionEntry.id -replace '^/subscriptions/', ''
    Write-Information ''
    Write-Information "▶ Subscription: $subscriptionId"
    Write-Information '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━'

    $definitionsPath = "/subscriptions/$subscriptionId/providers/Microsoft.ManagedServices/registrationDefinitions?api-version=2022-10-01"
    $definitionsResponse = Invoke-ArmGetJson -Path $definitionsPath

    $allDefinitions = @($definitionsResponse.value)
    $tenantDefinitions = @($allDefinitions | Where-Object { $_.properties.managedByTenantId -eq $managedByTenantId })
    $foreignDefinitions = @($allDefinitions | Where-Object { $_.properties.managedByTenantId -ne $managedByTenantId })
    $desiredNameDefinitions = @($tenantDefinitions | Where-Object { $_.properties.registrationDefinitionName -eq $managedByName })

    $status = 'no-existing-registration'
    $actionNeeded = $false

    if ($tenantDefinitions.Count -eq 0) {
        if ($foreignDefinitions.Count -gt 0) {
            $status = 'foreign-registration-only'
        }
    }
    elseif ($tenantDefinitions.Count -gt 1) {
        $status = 'multiple-tenant-registrations'
        $actionNeeded = $true
    }
    elseif ($desiredNameDefinitions.Count -eq 0) {
        $status = 'tenant-registration-name-mismatch'
        $actionNeeded = $true
    }
    else {
        $currentDefinition = $desiredNameDefinitions[0]
        $currentAuthorizations = @($currentDefinition.properties.authorizations | ForEach-Object { Convert-AuthorizationToComparableString -Authorization $_ })
        $currentEligibleAuthorizations = @($currentDefinition.properties.eligibleAuthorizations | ForEach-Object { Convert-EligibleAuthorizationToComparableString -Authorization $_ })

        $authorizationsMatch = Compare-JsonStringCollections -Desired $desiredAuthorizations -Current $currentAuthorizations
        $eligibleMatch = Compare-JsonStringCollections -Desired $desiredEligibleAuthorizations -Current $currentEligibleAuthorizations

        if ($authorizationsMatch -and $eligibleMatch) {
            if ($foreignDefinitions.Count -gt 0) {
                $status = 'already-matches-with-foreign-registrations'
            }
            else {
                $status = 'already-matches'
            }
        }
        else {
            $status = 'principal-or-jit-drift'
            $actionNeeded = $true
        }
    }

    Write-ModernStatus -Message "Status: $status" -Status $(if ($actionNeeded) { 'warning' } else { 'info' }) -Indent 2
    Write-ModernStatus -Message "Tenant registrations: $($tenantDefinitions.Count)" -Status 'info' -Indent 2
    Write-ModernStatus -Message "Foreign registrations: $($foreignDefinitions.Count)" -Status 'info' -Indent 2

    $null = $results.Add([pscustomobject]@{
        subscriptionId = $subscriptionId
        status = $status
        actionNeeded = $actionNeeded
        totalRegistrationCount = $allDefinitions.Count
        tenantRegistrationCount = $tenantDefinitions.Count
        foreignRegistrationCount = $foreignDefinitions.Count
        tenantRegistrationNames = @($tenantDefinitions | ForEach-Object { $_.properties.registrationDefinitionName } | Sort-Object -Unique)
        foreignManagingTenants = @($foreignDefinitions | ForEach-Object { $_.properties.managedByTenantId } | Sort-Object -Unique)
        foreignRegistrationNames = @($foreignDefinitions | ForEach-Object { $_.properties.registrationDefinitionName } | Sort-Object -Unique)
    })
}

$summary = [ordered]@{}
foreach ($group in ($results | Group-Object status | Sort-Object Name)) {
    $summary[$group.Name] = $group.Count
}

$report = [ordered]@{
    generatedOn = (Get-Date).ToUniversalTime().ToString('o')
    pacEnvironmentSelector = $pacEnvironment.pacEnvironmentSelector
    deploymentRootScope = $pacEnvironment.deploymentRootScope
    policyAssignmentName = $PolicyAssignmentName
    managedByName = $managedByName
    managedByTenantId = $managedByTenantId
    subscriptionsEvaluated = $subscriptionEntries.Count
    resetRecommended = [bool]($results | Where-Object { $_.actionNeeded } | Select-Object -First 1)
    summary = $summary
    results = $results
}

$report | ConvertTo-Json -Depth 20 | Set-Content -Path $OutputPath -Encoding utf8

Write-Information ''
Write-ModernSection -Title 'Sanity Summary' -Color Cyan
Write-ModernStatus -Message "Subscriptions evaluated: $($subscriptionEntries.Count)" -Status 'info' -Indent 2
Write-ModernStatus -Message "Reset recommended: $([string]$report.resetRecommended)" -Status $(if ($report.resetRecommended) { 'warning' } else { 'success' }) -Indent 2
Write-ModernStatus -Message "Report written: $OutputPath" -Status 'info' -Indent 2

$reportJson = $report | ConvertTo-Json -Depth 20 -Compress
Write-Output "##vso[task.setvariable variable=lighthouseSanityResultsJson;isOutput=true]$reportJson"
Write-Output "##vso[task.setvariable variable=lighthouseResetRecommended;isOutput=true]$($report.resetRecommended.ToString().ToLowerInvariant())"
