#Requires -PSEdition Core

<#
.SYNOPSIS
Deletes Azure Lighthouse delegations from the managing tenant when the deployed registrations differ from the desired EPAC policy assignment.

.DESCRIPTION
This script is intended to run after Deploy-PolicyPlan and before remediation. Azure Lighthouse
delegations deployed through DeployIfNotExists are not updated when only authorization arrays change,
because the policy existence condition only checks tenant and offer name. In real customer estates,
subscriptions can also contain multiple stale or inconsistent Lighthouse registrations from the same MSP
tenant. When this script detects that the deployed registrationDefinitions for the managing tenant do not
match the EPAC policy assignment parameters, it deletes the matching registrationAssignments and
registrationDefinitions for that managing tenant so remediation can recreate the desired state.

.PARAMETER PacEnvironmentSelector
The EPAC environment selector from Definitions/global-settings.jsonc.

.PARAMETER DefinitionsRootFolder
Definitions folder path. Defaults to environment variable PAC_DEFINITIONS_FOLDER or ./Definitions.

.PARAMETER Interactive
Set to false when running in pipeline/non-interactive mode.

.PARAMETER PolicyAssignmentName
Management-group policy assignment name to inspect. Defaults to Deploy-AzureLighthouse.

.PARAMETER FailOnDeleteError
If set, the script throws when one or more Lighthouse delegations cannot be deleted.
#>

[CmdletBinding(SupportsShouldProcess = $true)]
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
    [switch] $FailOnDeleteError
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

function Invoke-ArmDelete {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path
    )

    $uri = Convert-ArmPathToUri -Path $Path
    try {
        $null = Invoke-WebRequest -Uri $uri -Method DELETE -Headers (Get-ArmAuthHeader)
    }
    catch {
        $httpError = Get-HttpExceptionDetails -ErrorRecord $_
        throw "ARM DELETE failed for URI '$uri': $($httpError.StatusCode) $($httpError.Content)"
    }
}

function Get-RegistrationAssignmentsForSubscription {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $SubscriptionId
    )

    $assignmentsPath = "/subscriptions/$SubscriptionId/providers/Microsoft.ManagedServices/registrationAssignments?api-version=2022-10-01"
    $assignmentsResponse = Invoke-ArmGetJson -Path $assignmentsPath
    return @($assignmentsResponse.value)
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

Write-ModernHeader -Title 'Enterprise Policy as Code (EPAC)' -Subtitle 'Reset Azure Lighthouse Delegations' -HeaderColor Magenta -SubtitleColor DarkMagenta

$pacEnvironment = Select-PacEnvironment $PacEnvironmentSelector -DefinitionsRootFolder $DefinitionsRootFolder -Interactive $Interactive
$null = Set-AzCloudTenantSubscription -Cloud $pacEnvironment.cloud -TenantId $pacEnvironment.tenantId -Interactive $pacEnvironment.interactive -DeploymentDefaultContext $pacEnvironment.defaultContext

$assignmentPath = "$($pacEnvironment.deploymentRootScope)/providers/Microsoft.Authorization/policyAssignments/${PolicyAssignmentName}?api-version=2022-06-01"
$policyAssignment = Invoke-ArmGetJson -Path $assignmentPath

$managedByName = [string]$policyAssignment.properties.parameters.managedByName.value
$managedByTenantId = [string]$policyAssignment.properties.parameters.managedByTenantId.value
$desiredAuthorizations = @($policyAssignment.properties.parameters.managedByAuthorizations.value | ForEach-Object { Convert-AuthorizationToComparableString -Authorization $_ })
$desiredEligibleAuthorizations = @($policyAssignment.properties.parameters.eligibleAuthorizations.value | ForEach-Object { Convert-EligibleAuthorizationToComparableString -Authorization $_ })

Write-ModernSection -Title 'Desired Lighthouse State' -Color Blue
Write-ModernStatus -Message "Assignment: $PolicyAssignmentName" -Status 'info' -Indent 2
Write-ModernStatus -Message "Registration Name: $managedByName" -Status 'info' -Indent 2
Write-ModernStatus -Message "Managing Tenant: $managedByTenantId" -Status 'info' -Indent 2

$scopeTable = Build-ScopeTableForDeploymentRootScope -PacEnvironment $pacEnvironment
$subscriptionEntries = @($scopeTable.Values | Where-Object { $_.type -eq '/subscriptions' -and -not $_.isExcluded } | Group-Object id | ForEach-Object { $_.Group[0] })

$results = [System.Collections.ArrayList]::new()
$deletedCount = 0
$failedCount = 0

foreach ($subscriptionEntry in $subscriptionEntries) {
    $subscriptionId = $subscriptionEntry.id -replace '^/subscriptions/', ''
    Write-Information ""
    Write-Information "▶ Subscription: $subscriptionId"
    Write-Information "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    try {
        $definitionsPath = "/subscriptions/$subscriptionId/providers/Microsoft.ManagedServices/registrationDefinitions?api-version=2022-10-01"
        $definitionsResponse = Invoke-ArmGetJson -Path $definitionsPath
        $tenantDefinitions = @($definitionsResponse.value | Where-Object {
            $_.properties.managedByTenantId -eq $managedByTenantId
        })

        if ($tenantDefinitions.Count -eq 0) {
            Write-ModernStatus -Message 'No existing Lighthouse registration found; nothing to delete.' -Status 'info' -Indent 2
            $null = $results.Add([pscustomobject]@{
                subscriptionId = $subscriptionId
                action = 'none'
                reason = 'no-existing-registration'
            })
            continue
        }

        $desiredNameDefinitions = @($tenantDefinitions | Where-Object {
            $_.properties.registrationDefinitionName -eq $managedByName
        })

        $cleanupReason = $null
        $definitionsToDelete = @()

        if ($tenantDefinitions.Count -gt 1) {
            $cleanupReason = 'multiple-tenant-registrations'
            $definitionsToDelete = $tenantDefinitions
        }
        elseif ($desiredNameDefinitions.Count -eq 0) {
            $cleanupReason = 'tenant-registration-name-mismatch'
            $definitionsToDelete = $tenantDefinitions
        }
        elseif ($desiredNameDefinitions.Count -gt 1) {
            $cleanupReason = 'duplicate-desired-registrations'
            $definitionsToDelete = $tenantDefinitions
        }
        else {
            $currentDefinition = $desiredNameDefinitions[0]
            $currentAuthorizations = @($currentDefinition.properties.authorizations | ForEach-Object { Convert-AuthorizationToComparableString -Authorization $_ })
            $currentEligibleAuthorizations = @($currentDefinition.properties.eligibleAuthorizations | ForEach-Object { Convert-EligibleAuthorizationToComparableString -Authorization $_ })

            $authorizationsMatch = Compare-JsonStringCollections -Desired $desiredAuthorizations -Current $currentAuthorizations
            $eligibleMatch = Compare-JsonStringCollections -Desired $desiredEligibleAuthorizations -Current $currentEligibleAuthorizations

            if ($authorizationsMatch -and $eligibleMatch) {
                Write-ModernStatus -Message 'Deployed Lighthouse registration already matches EPAC assignment; no reset needed.' -Status 'success' -Indent 2
                $null = $results.Add([pscustomobject]@{
                    subscriptionId = $subscriptionId
                    action = 'none'
                    reason = 'already-matches'
                })
                continue
            }

            $cleanupReason = 'principal-or-jit-drift'
            $definitionsToDelete = @($currentDefinition)
        }

        if ($definitionsToDelete.Count -eq 0) {
            Write-ModernStatus -Message 'Deployed Lighthouse registration already matches EPAC assignment; no reset needed.' -Status 'success' -Indent 2
            $null = $results.Add([pscustomobject]@{
                subscriptionId = $subscriptionId
                action = 'none'
                reason = 'already-matches'
            })
            continue
        }

        Write-ModernStatus -Message "Lighthouse registration state differs from EPAC assignment ($cleanupReason); deleting current delegation(s) from managing tenant before remediation." -Status 'warning' -Indent 2

        $assignmentsResponse = Get-RegistrationAssignmentsForSubscription -SubscriptionId $subscriptionId

        foreach ($definition in $definitionsToDelete) {
            $matchingAssignments = @($assignmentsResponse | Where-Object {
                $_.properties.registrationDefinitionId -eq $definition.id
            })

            foreach ($assignment in $matchingAssignments) {
                if ($PSCmdlet.ShouldProcess($assignment.id, 'Delete Azure Lighthouse registrationAssignment')) {
                    Invoke-ArmDelete -Path "/subscriptions/$subscriptionId/providers/Microsoft.ManagedServices/registrationAssignments/$($assignment.name)?api-version=2022-10-01"
                }
            }

            if ($PSCmdlet.ShouldProcess($definition.id, 'Delete Azure Lighthouse registrationDefinition')) {
                $definitionDeleted = $false
                $maxDeleteAttempts = 24
                $deleteRetryDelaySeconds = 10
                for ($attempt = 1; $attempt -le $maxDeleteAttempts -and -not $definitionDeleted; $attempt++) {
                    $remainingAssignments = @(Get-RegistrationAssignmentsForSubscription -SubscriptionId $subscriptionId | Where-Object {
                        $_.properties.registrationDefinitionId -eq $definition.id
                    })

                    if ($remainingAssignments.Count -gt 0) {
                        Start-Sleep -Seconds $deleteRetryDelaySeconds
                        continue
                    }

                    try {
                        Invoke-ArmDelete -Path "/subscriptions/$subscriptionId/providers/Microsoft.ManagedServices/registrationDefinitions/$($definition.name)?api-version=2022-10-01"
                        $definitionDeleted = $true
                    }
                    catch {
                        if ($_.Exception.Message -match 'InvalidRegistrationDefinitionDeleteRequest' -and $attempt -lt $maxDeleteAttempts) {
                            Start-Sleep -Seconds $deleteRetryDelaySeconds
                            continue
                        }

                        throw
                    }
                }

                if (-not $definitionDeleted) {
                    throw "Timed out waiting for Azure Lighthouse registrationAssignments to clear before deleting registrationDefinition '$($definition.name)'."
                }
            }
        }

        $deletedCount++
        $null = $results.Add([pscustomobject]@{
            subscriptionId = $subscriptionId
            action = 'deleted'
            reason = $cleanupReason
        })
    }
    catch {
        $failedCount++
        Write-ModernStatus -Message $_.Exception.Message -Status 'error' -Indent 2
        $null = $results.Add([pscustomobject]@{
            subscriptionId = $subscriptionId
            action = 'failed'
            reason = $_.Exception.Message
        })
    }
}

Write-Information ''
Write-ModernSection -Title 'Reset Summary' -Color Blue
Write-ModernStatus -Message "Subscriptions evaluated: $($subscriptionEntries.Count)" -Status 'info' -Indent 2
Write-ModernStatus -Message "Delegations deleted: $deletedCount" -Status 'success' -Indent 2
if ($failedCount -gt 0) {
    Write-ModernStatus -Message "Delete failures: $failedCount" -Status 'error' -Indent 2
}

$resultsJson = $results | ConvertTo-Json -Depth 10 -Compress
Write-Output "##vso[task.setvariable variable=lighthouseResetResultsJson;isOutput=true]$resultsJson"
Write-Output "##vso[task.setvariable variable=lighthouseResetPerformed;isOutput=true]$((($deletedCount -gt 0).ToString()).ToLowerInvariant())"

if ($FailOnDeleteError -and $failedCount -gt 0) {
    Write-Error "One or more Lighthouse delegations could not be deleted ($failedCount)." -ErrorAction Stop
}