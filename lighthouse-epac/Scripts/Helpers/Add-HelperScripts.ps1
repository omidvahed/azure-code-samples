#Requires -PSEdition Core

# Load only the helpers used by the Lighthouse-only pipeline path.

# Core utilities
. "$PSScriptRoot/Get-DeepCloneAsOrderedHashtable.ps1"
. "$PSScriptRoot/Get-PolicyResourceProperties.ps1"
. "$PSScriptRoot/Get-ScrubbedString.ps1"
. "$PSScriptRoot/Split-ScopeId.ps1"
. "$PSScriptRoot/Split-ArrayIntoChunks.ps1"
. "$PSScriptRoot/Split-HashtableIntoChunks.ps1"
. "$PSScriptRoot/Split-AzPolicyResourceId.ps1"
. "$PSScriptRoot/Compare-SemanticVersion.ps1"
. "$PSScriptRoot/Get-ParameterNameFromValueString.ps1"
. "$PSScriptRoot/Confirm-NullOrEmptyValue.ps1"
. "$PSScriptRoot/Remove-NullFields.ps1"

# Conversion utilities
. "$PSScriptRoot/ConvertTo-ArrayList.ps1"
. "$PSScriptRoot/ConvertTo-DisplayString.ps1"
. "$PSScriptRoot/ConvertTo-HashTable.ps1"
. "$PSScriptRoot/Convert-PolicyToDetails.ps1"
. "$PSScriptRoot/Convert-PolicySetToDetails.ps1"
. "$PSScriptRoot/Convert-PolicyResourcesToDetails.ps1"
. "$PSScriptRoot/Convert-PolicyResourcesDetailsToFlatList.ps1"

# Error handling
. "$PSScriptRoot/New-ErrorInfo.ps1"
. "$PSScriptRoot/Add-ErrorMessage.ps1"
. "$PSScriptRoot/Write-ErrorsFromErrorInfo.ps1"

# Validation helpers
. "$PSScriptRoot/Confirm-EffectIsAllowed.ps1"
. "$PSScriptRoot/Confirm-ObjectValueEqualityDeep.ps1"
. "$PSScriptRoot/Confirm-PacOwner.ps1"
. "$PSScriptRoot/Confirm-MetadataMatches.ps1"
. "$PSScriptRoot/Confirm-DeleteForStrategy.ps1"
. "$PSScriptRoot/Confirm-ValidPolicyResourceName.ps1"
. "$PSScriptRoot/Confirm-ParametersDefinitionMatch.ps1"
. "$PSScriptRoot/Confirm-ParametersUsageMatches.ps1"
. "$PSScriptRoot/Confirm-PolicyDefinitionsMatch.ps1"
. "$PSScriptRoot/Confirm-PolicyDefinitionsParametersMatch.ps1"
. "$PSScriptRoot/Confirm-PolicyDefinitionsInPolicySetMatch.ps1"
. "$PSScriptRoot/Confirm-PolicyResourceExclusions.ps1"
. "$PSScriptRoot/Confirm-PolicyDefinitionUsedExists.ps1"
. "$PSScriptRoot/Confirm-PolicySetDefinitionUsedExists.ps1"

# Core data structures and assignment helpers
. "$PSScriptRoot/New-ExportNode.ps1"
. "$PSScriptRoot/Set-ExportNode.ps1"
. "$PSScriptRoot/Set-ExportNodeAncestors.ps1"
. "$PSScriptRoot/Merge-ExportNodeAncestors.ps1"
. "$PSScriptRoot/Merge-ExportNodeChild.ps1"
. "$PSScriptRoot/Set-UniqueRoleAssignmentScopes.ps1"
. "$PSScriptRoot/Merge-AssignmentParametersEx.ps1"
. "$PSScriptRoot/Add-SelectedPacValue.ps1"
. "$PSScriptRoot/Add-SelectedPacArray.ps1"
. "$PSScriptRoot/Build-AssignmentParameterObject.ps1"
. "$PSScriptRoot/Build-AssignmentIdentityChanges.ps1"
. "$PSScriptRoot/Build-AssignmentDefinitionEntry.ps1"
. "$PSScriptRoot/Build-AssignmentDefinitionAtLeaf.ps1"
. "$PSScriptRoot/Build-AssignmentDefinitionNode.ps1"
. "$PSScriptRoot/Build-AssignmentPlan.ps1"

# Environment and configuration
. "$PSScriptRoot/Get-GlobalSettings.ps1"
. "$PSScriptRoot/Get-PacFolders.ps1"
. "$PSScriptRoot/Get-SelectorArrays.ps1"
. "$PSScriptRoot/Select-PacEnvironment.ps1"
. "$PSScriptRoot/Set-AzCloudTenantSubscription.ps1"
. "$PSScriptRoot/Submit-EPACTelemetry.ps1"

# Policy discovery and planning
. "$PSScriptRoot/Search-AzGraphAllItems.ps1"
. "$PSScriptRoot/Build-ScopeTableForSubscription.ps1"
. "$PSScriptRoot/Build-ScopeTableForManagementGroup.ps1"
. "$PSScriptRoot/Build-ScopeTableForDeploymentRootScope.ps1"
. "$PSScriptRoot/Get-AzPolicyOrSetDefinitions.ps1"
. "$PSScriptRoot/Get-AzPolicyAssignments.ps1"
. "$PSScriptRoot/Get-AzPolicyExemptions.ps1"
. "$PSScriptRoot/Get-AzPolicyResources.ps1"
. "$PSScriptRoot/Get-CalculatedPolicyAssignmentsAndReferenceIds.ps1"
. "$PSScriptRoot/Get-DeploymentPlan.ps1"
. "$PSScriptRoot/Build-PolicyPlan.ps1"
. "$PSScriptRoot/Build-PolicySetPolicyDefinitionIds.ps1"
. "$PSScriptRoot/Build-PolicySetPlan.ps1"
. "$PSScriptRoot/Build-ExemptionsPlan.ps1"

# Output
. "$PSScriptRoot/Write-AssignmentDetails.ps1"
. "$PSScriptRoot/Write-DetailedDiff.ps1"
. "$PSScriptRoot/Write-ModernOutput.ps1"

# REST methods
. "$PSScriptRoot/RestMethods/Set-AzPolicyDefinitionRestMethod.ps1"
. "$PSScriptRoot/RestMethods/Set-AzPolicySetDefinitionRestMethod.ps1"
. "$PSScriptRoot/RestMethods/Set-AzPolicyAssignmentRestMethod.ps1"
. "$PSScriptRoot/RestMethods/Set-AzPolicyExemptionRestMethod.ps1"
. "$PSScriptRoot/RestMethods/Remove-AzResourceByIdRestMethod.ps1"
. "$PSScriptRoot/RestMethods/Get-AzPolicyAssignmentRestMethod.ps1"
. "$PSScriptRoot/RestMethods/Set-AzRoleAssignmentRestMethod.ps1"
. "$PSScriptRoot/RestMethods/Remove-AzRoleAssignmentRestMethod.ps1"
. "$PSScriptRoot/RestMethods/Get-AzManagementGroupRestMethod.ps1"
. "$PSScriptRoot/Find-AzNonCompliantResources.ps1"