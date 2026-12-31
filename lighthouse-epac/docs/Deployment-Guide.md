# Azure Lighthouse Deployment with EPAC

This repository deploys and maintains Azure Lighthouse delegation for a customer environment by using Enterprise Policy as Code (EPAC) and Azure DevOps.

Scope model for this repository:

- the authoritative deployment scope is the EPAC `deploymentRootScope`, which is expected to be a management group
- policy definitions, initiatives, and policy assignments are managed from that management-group root, not authored as separate per-subscription assignments
- subscriptions under that management group inherit the management-group policy assignment
- the pipeline still enumerates child subscriptions for execution details such as Lighthouse sanity checks, provider registration, remediation targeting, and subscription-scoped Azure Lighthouse resource deployment
- in other words, the pipeline targets the management group first and then operates on in-scope subscriptions underneath that management group where Azure Lighthouse execution requires subscription-level actions

It is scoped to one EPAC environment:

- `pacSelector`: `pacbaseline`
- customer deployment root: `/providers/Microsoft.Management/managementGroups/MSP-Delegated`
- Lighthouse policy definition: `Definitions/policyDefinitions/Azure Lighthouse/Deploy-AzureLighthouse.json`
- Lighthouse policy assignment: `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc`
- deployment pipeline: `.azure-pipelines/epac-dev-pipeline.yml`

The pipeline performs the following sequence:

1. Build EPAC deployment plans.
2. Deploy policy changes.
3. Deploy role assignment changes.
4. Audit existing Azure Lighthouse delegations.
5. Reset stale Lighthouse delegations only when the sanity stage recommends it.
6. Create remediation tasks in non-blocking mode.

This README is written for production use in a real MSP and customer model. It intentionally avoids the lab-style shortcuts of using one shared identity for everything.

## Table of Contents

- [Production Design Principles](#production-design-principles)
- [Repository Files You Must Understand](#repository-files-you-must-understand)
- [Required Tenant Preparation](#required-tenant-preparation)
- [CI/CD Identity Model for Production](#cicd-identity-model-for-production)
	- [Azure DevOps service connections](#azure-devops-service-connections)
- [Files to Edit Before First Production Deployment](#files-to-edit-before-first-production-deployment)
	- [1. Update `Definitions/global-settings.jsonc`](#1-update-definitionsglobal-settingsjsonc)
	- [2. Update `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc`](#2-update-definitionspolicyassignmentspacbaselinealzdeploy-azurelighthousejsonc)
	- [3. Review `Definitions/policyDefinitions/Azure Lighthouse/Deploy-AzureLighthouse.json`](#3-review-definitionspolicydefinitionsazure-lighthousedeploy-azurelighthousejson)
	- [4. Update `.azure-pipelines/epac-dev-pipeline.yml`](#4-update-azure-pipelinesepac-dev-pipelineyml)
	- [5. Keep the policy assignment name aligned with pipeline templates](#5-keep-the-policy-assignment-name-aligned-with-pipeline-templates)
- [Worked Example: Onboard a New Customer](#worked-example-onboard-a-new-customer)
	- [File 1. `Definitions/global-settings.jsonc`](#file-1-definitionsglobal-settingsjsonc)
	- [File 2. `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc`](#file-2-definitionspolicyassignmentspacbaselinealzdeploy-azurelighthousejsonc)
	- [File 3. `.azure-pipelines/epac-dev-pipeline.yml`](#file-3-azure-pipelinesepac-dev-pipelineyml)
	- [File 4. `.azure-pipelines/templates/sanity-lighthouse.yml` and `.azure-pipelines/templates/reset-lighthouse.yml`](#file-4-azure-pipelinestemplatessanity-lighthouseyml-and-azure-pipelinestemplatesreset-lighthouseyml)
- [New Customer Change Map](#new-customer-change-map)
- [Operator Safety Rules](#operator-safety-rules)
- [Deployment Procedure](#deployment-procedure)
	- [Phase 1. Prepare the MSP tenant](#phase-1-prepare-the-msp-tenant)
	- [Phase 2. Prepare the customer tenant](#phase-2-prepare-the-customer-tenant)
	- [Phase 3. Create the three CI/CD applications and service connections](#phase-3-create-the-three-cicd-applications-and-service-connections)
	- [Phase 4. Update the repository](#phase-4-update-the-repository)
	- [Phase 5. Validate locally before pipeline execution](#phase-5-validate-locally-before-pipeline-execution)
	- [Phase 6. Run the pipeline](#phase-6-run-the-pipeline)
- [Post-Deployment Validation](#post-deployment-validation)
	- [In the customer tenant](#in-the-customer-tenant)
	- [In the MSP managing tenant](#in-the-msp-managing-tenant)
- [Customer Onboarding Checklist](#customer-onboarding-checklist)
- [Operating Model After Go-Live](#operating-model-after-go-live)
	- [Normal changes](#normal-changes)
	- [Remediation strategy](#remediation-strategy)
	- [Drift and stale delegation cleanup](#drift-and-stale-delegation-cleanup)
- [Known Constraints and Important Notes](#known-constraints-and-important-notes)
- [Recommended Rollout Approach](#recommended-rollout-approach)
- [Summary](#summary)

<a id="production-design-principles"></a>
## Production Design Principles

- The customer tenant owns the Azure management group hierarchy, subscriptions, and Azure DevOps service connections used to run this pipeline.
- The MSP managing tenant owns the Microsoft Entra security groups and service principals that receive delegated access through Azure Lighthouse.
- Standing access should be minimal. In this repo, the baseline design is Reader access plus time-bound eligible access for operational roles.
- Use Microsoft Entra security groups instead of assigning individual users directly.
- Use least privilege for both Lighthouse authorizations and CI/CD service principals.
- Use separate CI/CD identities for planning, policy deployment, and role deployment in production.
- Prefer workload identity federation or certificate-based authentication over long-lived client secrets.

<a id="repository-files-you-must-understand"></a>
## Repository Files You Must Understand

| Path | Purpose | Typical action |
| --- | --- | --- |
| `.azure-pipelines/epac-dev-pipeline.yml` | Main Azure DevOps pipeline | Update service connection names and environment settings |
| `.azure-pipelines/templates/plan.yml` | Runs `Build-DeploymentPlans.ps1` | Usually no change |
| `.azure-pipelines/templates/deploy-policy.yml` | Runs `Deploy-PolicyPlan.ps1` | Usually no change |
| `.azure-pipelines/templates/deploy-roles.yml` | Runs `Deploy-RolesPlan.ps1` | Usually no change |
| `.azure-pipelines/templates/sanity-lighthouse.yml` | Audits current Lighthouse state | Update only if assignment name changes |
| `.azure-pipelines/templates/reset-lighthouse.yml` | Removes stale delegations when needed | Update only if assignment name changes |
| `.azure-pipelines/templates/remediate.yml` | Starts remediation tasks | Usually no change |
| `Definitions/global-settings.jsonc` | EPAC environment definition | Update tenant, scope, and region values |
| `Definitions/policyDefinitions/Azure Lighthouse/Deploy-AzureLighthouse.json` | DeployIfNotExists policy definition that creates the Lighthouse registration | Review location and policy metadata |
| `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` | Source of truth for MSP tenant, display names, group object IDs, standing roles, and eligible roles | Update for each production customer |

<a id="required-tenant-preparation"></a>
## Required Tenant Preparation

<a id="phase-prep-msp-managing-tenant"></a>
### 1. MSP managing tenant

Create the Microsoft Entra security groups and automation principals that will be delegated into the customer tenant.

At minimum, review and confirm every `principalId` referenced in `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc`.

Important production requirements:

- All group-based authorizations must use Security groups, not Microsoft 365 groups.
- Every object ID in `managedByAuthorizations` and `eligibleAuthorizations` must exist in the MSP managing tenant.
- The Reader group should be present so operators can see delegated subscriptions in Azure Lighthouse.
- Include the Managed Services Registration Assignment Delete authorization so stale delegations can be removed safely later.
- Eligible authorizations require the correct Microsoft Entra licensing. If the managing tenant does not support eligible authorizations, set `eligibleAuthorizations` to an empty array instead of forcing the deployment to fail.
- Service principals cannot use eligible authorizations. Eligible access is for user or group-based access elevation.

<a id="phase-prep-customer-tenant"></a>
### 2. Customer tenant

Prepare the target Azure scope before the first EPAC deployment.

- Confirm the target management group exists. In the current repo it is `alz`.
- Confirm all subscriptions that should receive Lighthouse are under that management group.
- Ensure the Azure resource provider `Microsoft.ManagedServices` can be used in the customer subscriptions.
- Ensure `Microsoft.PolicyInsights` is registered where remediation tasks will run. At management group scope, EPAC remediation can fail if Policy Insights is not registered for the management group chain.
- Confirm the customer platform team accepts the delegated roles defined in the assignment file.

<a id="cicd-identity-model-for-production"></a>
## CI/CD Identity Model for Production

This is the main difference between a lab and a production deployment.

EPAC guidance recommends separate service principals for the major deployment steps. For this repository, use three Microsoft Entra applications and three Azure DevOps service connections:

1. `epac-plan` or equivalent
	Role: `Reader`
	Scope: customer tenant root or the broadest scope required for accurate plan generation
2. `epac-policy-deploy` or equivalent
	Role: `Resource Policy Contributor`
	Scope: `/providers/Microsoft.Management/managementGroups/alz`
3. `epac-role-deploy` or equivalent
	Role: `Role Based Access Control Administrator`
	Scope: `/providers/Microsoft.Management/managementGroups/alz`

Why three applications are recommended:

- planning does not need deployment rights
- policy deployment does not need RBAC administrator rights
- role deployment is the most sensitive stage and should be isolated
- approval, monitoring, rotation, and incident response are cleaner when duties are separated

For non-production or tightly isolated development environments, EPAC allows a simplified model where one principal carries both policy and role permissions. That is acceptable for a lab. It is not the preferred production model.

<a id="azure-devops-service-connections"></a>
### Azure DevOps service connections

Create one Azure DevOps service connection for each of the three applications above.

Recommended naming pattern:

- `sc-epac-customer-alz-plan`
- `sc-epac-customer-alz-policy`
- `sc-epac-customer-alz-roles`

Then update `.azure-pipelines/epac-dev-pipeline.yml`.

The pipeline file now uses the following production-aligned variables:

```yaml
planServiceConnection: "sc-epac-customer-alz-plan"
deployServiceConnection: "sc-epac-customer-alz-policy"
rolesServiceConnection: "sc-epac-customer-alz-roles"
```

Recommended management-group roles for those three service connections:

1. `planServiceConnection` = `sc-epac-customer-alz-plan`
	- Role: `Reader`
	- Scope: the customer deployment root management group, or broader only if plan generation must read above that scope
	- Use this identity only for `Build-DeploymentPlans.ps1` and other read-only validation steps.
2. `deployServiceConnection` = `sc-epac-customer-alz-policy`
	- Role: `Resource Policy Contributor`
	- Scope: the customer deployment root management group
	- Use this identity for policy definitions, policy sets, assignments, exemptions, Lighthouse sanity checks, reset, and remediation execution.
3. `rolesServiceConnection` = `sc-epac-customer-alz-roles`
	- Role: `Role Based Access Control Administrator`
	- Scope: the customer deployment root management group
	- Use this identity only for RBAC changes such as managed identity remediation roles and other role assignment deployment tasks.

Least-privilege production guidance:

- keep RBAC write permissions isolated to `rolesServiceConnection`
- do not grant `Owner` unless your operating model explicitly requires it
- do not give `deployServiceConnection` RBAC administrator rights in production unless you intentionally want the policy deployment stage to repair RBAC during execution

Azure Lighthouse note:

- the `Deploy-AzureLighthouse` policy assignment managed identity must already have the policy-required remediation roles at the management group before remediation runs
- for this repository's Lighthouse policy, that means `Contributor` and `User Access Administrator` for the assignment managed identity at the deployment root management group
- the preferred production pattern is to provision those role assignments through the roles pipeline or an equivalent bootstrap process, not during the policy deployment stage

Management group IAM condition note:

- if the `deployServiceConnection` or lab service principal has a `User Access Administrator` assignment with an IAM role assignment condition, review `Access control (IAM)` on the management group and open `View/Edit` for that assignment
- in `Add role assignment condition`, do not keep `User Access Administrator` in the excluded roles list under `Allow all except specific roles` if you expect that identity to create or repair remediation role assignments
- if that condition excludes `User Access Administrator`, Azure blocks `Microsoft.Authorization/roleAssignments/write` even though the service principal appears to have `User Access Administrator`
- the safest production approach is to avoid needing RBAC repair in the policy deployment stage; if you intentionally allow that behavior, remove the blocking exclusion or delete the condition on that assignment

If you adopt a customer-specific naming convention, keep the same separation of duties. Do not collapse these three connections into one for production.

<a id="files-to-edit-before-first-production-deployment"></a>
## Files to Edit Before First Production Deployment

<a id="1-update-definitionsglobal-settingsjsonc"></a>
### 1. Update `Definitions/global-settings.jsonc`

Review and update these values:

- `tenantId`: customer tenant ID
- `deploymentRootScope`: customer management group scope
- `managedIdentityLocation`: Azure region to use for policy assignments that require identity-backed remediation
- `pacOwnerId`: your EPAC ownership identifier

Current values are valid only for the present customer baseline and should not be assumed correct for another customer.

<a id="2-update-definitionspolicyassignmentspacbaselinealzdeploy-azurelighthousejsonc"></a>
### 2. Update `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc`

This is the primary operator file.

Review and update:

- `assignment.displayName`
- `assignment.description`
- `parameters.managedByTenantId`
- `parameters.managedByName`
- `parameters.managedByDescription`
- every `principalId`
- every `principalIdDisplayName`
- every delegated role assignment in `managedByAuthorizations`
- every JIT role assignment in `eligibleAuthorizations`
- `managedIdentityLocations`
- `scope.pacbaseline`

This file currently implements a Reader plus JIT model:

- standing access via `managedByAuthorizations`
- eligible access via `eligibleAuthorizations`

That is the intended production access posture for this repository.

<a id="3-review-definitionspolicydefinitionsazure-lighthousedeploy-azurelighthousejson"></a>
### 3. Review `Definitions/policyDefinitions/Azure Lighthouse/Deploy-AzureLighthouse.json`

Most customers will keep the structure of the policy definition intact, but you should review:

- `properties.description`
- `properties.metadata.version`
- `properties.policyRule.then.details.deployment.location`

The policy currently uses `westeurope` for deployment location. If your platform standard uses another region for policy assignment managed identities or deployment metadata, update the policy definition and the assignment file together.

<a id="4-update-azure-pipelinesepac-dev-pipelineyml"></a>
### 4. Update `.azure-pipelines/epac-dev-pipeline.yml`

Review and update:

- `planServiceConnection`
- `deployServiceConnection`
- `rolesServiceConnection`
- `pacEnvironmentSelector`

This repository currently expects `pacEnvironmentSelector: pacbaseline`.

<a id="5-keep-the-policy-assignment-name-aligned-with-pipeline-templates"></a>
### 5. Keep the policy assignment name aligned with pipeline templates

The assignment name in `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` is currently:

```json
"name": "Deploy-AzureLighthouse"
```

The Lighthouse audit and reset templates use that same name as their default `policyAssignmentName`.

If you rename the assignment, also update the matching defaults in:

- `.azure-pipelines/templates/sanity-lighthouse.yml`
- `.azure-pipelines/templates/reset-lighthouse.yml`

Do not change only one side.

<a id="worked-example-onboard-a-new-customer"></a>
## Worked Example: Onboard a New Customer

This section shows a realistic example for onboarding a new customer named Contoso.

Example assumptions:

- customer name: `Contoso`
- customer tenant ID: `11111111-2222-3333-4444-555555555555`
- customer management group: `contoso-platform`
- MSP tenant ID: `22222222-2222-2222-2222-222222222222`
- standing Reader group object ID in MSP tenant: `aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee`
- policy automation service principal object ID in MSP tenant: `11111111-aaaa-bbbb-cccc-222222222222`
- User Access Administrator service principal object ID in MSP tenant: `33333333-aaaa-bbbb-cccc-444444444444`

Rule: `tenantId` in `Definitions/global-settings.jsonc` is the customer tenant. `managedByTenantId` in the assignment file is the MSP tenant. These are not the same value.

<a id="file-1-definitionsglobal-settingsjsonc"></a>
### File 1. `Definitions/global-settings.jsonc`

Change the EPAC environment so it points to the Contoso tenant and its management group.

Fields to update:

- `pacEnvironments[0].tenantId`
- `pacEnvironments[0].deploymentRootScope`
- `pacEnvironments[0].managedIdentityLocation`

Example:

```json
{
	"pacEnvironments": [
		{
			"pacSelector": "pacbaseline",
			"tenantId": "11111111-2222-3333-4444-555555555555",
			"deploymentRootScope": "/providers/Microsoft.Management/managementGroups/contoso-platform",
			"managedIdentityLocation": "northeurope"
		}
	]
}
```

What each field means:

- `tenantId`: the customer Microsoft Entra tenant where EPAC will deploy policy resources
- `deploymentRootScope`: the customer scope EPAC will control
- `managedIdentityLocation`: Azure region used when policy assignments need a managed identity for remediation

Do not change unless you intentionally redesign the repo:

- `pacSelector`
- `desiredState` values

<a id="file-2-definitionspolicyassignmentspacbaselinealzdeploy-azurelighthousejsonc"></a>
### File 2. `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc`

This file defines what the customer will see and which MSP identities receive access.

Fields to update in the `assignment` block:

- `assignment.name`
- `assignment.displayName`
- `assignment.description`

Example:

```json
"assignment": {
	"name": "Lighthouse-Contoso",
	"displayName": "Deploy Azure Lighthouse for Contoso",
	"description": "Enforces Azure Lighthouse delegation for Contoso to the MSP tenant"
}
```

What each field means:

- `name`: Azure Policy assignment resource name used by scripts and pipeline logic
- `displayName`: human-readable name shown to operators
- `description`: plain-language explanation of the assignment

Fields to update in the `parameters` block:

- `parameters.managedByTenantId`
- `parameters.managedByName`
- `parameters.managedByDescription`

Example:

```json
"parameters": {
	"managedByTenantId": "22222222-2222-2222-2222-222222222222",
	"managedByName": "Fabrikam - Contoso",
	"managedByDescription": "Fabrikam managed services for Contoso",
```

What each field means:

- `managedByTenantId`: MSP managing tenant ID, not the customer tenant ID
- `managedByName`: customer-visible Azure Lighthouse offer name
- `managedByDescription`: customer-visible offer description

Fields to update in `managedByAuthorizations`:

- every `principalId`
- every `principalIdDisplayName` if your naming standard is customer-specific
- review every `roleDefinitionId`
- review `delegatedRoleDefinitionIds` where User Access Administrator is used

Example:

```json
"managedByAuthorizations": [
	{
		"principalId": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
		"roleDefinitionId": "acdd72a7-3385-48ef-bd42-f606fba81ae7",
		"principalIdDisplayName": "Azure Lighthouse - Reader"
	},
	{
		"principalId": "11111111-aaaa-bbbb-cccc-222222222222",
		"roleDefinitionId": "cfd33db0-3dd1-45e3-aa9d-cdbdf3b6f24e",
		"principalIdDisplayName": "Azure Lighthouse - Support requests"
	},
	{
		"principalId": "33333333-aaaa-bbbb-cccc-444444444444",
		"principalIdDisplayName": "Azure Lighthouse - Automation (role assignment)",
		"roleDefinitionId": "18d7d88d-d35e-4fb5-a5c3-7773c20a72d9",
		"delegatedRoleDefinitionIds": [
			"b24988ac-6180-42a0-ab88-20f7382dd24c",
			"92aaf0da-9dab-42b6-94a3-d43ce8d16293"
		]
	}
]
```

What the operator must understand:

- `principalId` must be the object ID of a group or service principal in the MSP tenant
- `principalId` is not the application ID and not the customer tenant object ID
- `roleDefinitionId` is the Azure built-in role being delegated to that MSP principal
- `delegatedRoleDefinitionIds` limits what the User Access Administrator authorization may assign to managed identities

Fields to update in `eligibleAuthorizations`:

- every `principalId`
- every `principalIdDisplayName`
- review every `roleDefinitionId`
- review `maximumActivationDuration` if your access policy differs

Example:

```json
"eligibleAuthorizations": [
	{
		"principalId": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
		"principalIdDisplayName": "Azure Lighthouse - Reader",
		"roleDefinitionId": "cfd33db0-3dd1-45e3-aa9d-cdbdf3b6f24e",
		"justInTimeAccessPolicy": {
			"multiFactorAuthProvider": "Azure",
			"maximumActivationDuration": "PT8H"
		}
	}
]
```

Fields to update near the bottom of the file:

- `managedIdentityLocations`
- `scope.pacbaseline`

Example:

```json
"managedIdentityLocations": {
	"*": "northeurope"
},
"scope": {
	"pacbaseline": [
		"/providers/Microsoft.Management/managementGroups/contoso-platform"
	]
}
```

What each field means:

- `managedIdentityLocations`: default region for assignment managed identity deployment metadata
- `scope.pacbaseline`: where the Lighthouse assignment will actually be created in the customer tenant

<a id="file-3-azure-pipelinesepac-dev-pipelineyml"></a>
### File 3. `.azure-pipelines/epac-dev-pipeline.yml`

If you use customer-specific service connection names, update the variables at the top of the pipeline file.

Example:

```yaml
planServiceConnection: "sc-epac-contoso-plan"
deployServiceConnection: "sc-epac-contoso-policy"
rolesServiceConnection: "sc-epac-contoso-roles"
pacEnvironmentSelector: pacbaseline
```

What each field means:

- `planServiceConnection`: identity used for `Build-DeploymentPlans.ps1`
- `deployServiceConnection`: identity used for policy deployment, Lighthouse sanity, reset, and remediation stages
- `rolesServiceConnection`: identity used for RBAC role deployment stage
- `pacEnvironmentSelector`: EPAC environment name that must match the selector in `Definitions/global-settings.jsonc`

<a id="file-4-azure-pipelinestemplatessanity-lighthouseyml-and-azure-pipelinestemplatesreset-lighthouseyml"></a>
### File 4. `.azure-pipelines/templates/sanity-lighthouse.yml` and `.azure-pipelines/templates/reset-lighthouse.yml`

Only update these if you changed `assignment.name` in the assignment file.

Example:

```yaml
default: Lighthouse-Contoso
```

Where to change it:

- `parameters.policyAssignmentName.default` in `.azure-pipelines/templates/sanity-lighthouse.yml`
- `parameters.policyAssignmentName.default` in `.azure-pipelines/templates/reset-lighthouse.yml`

If these files still point to the old assignment name, the pipeline will deploy the policy assignment but the sanity and reset stages will search for the wrong resource.

<a id="new-customer-change-map"></a>
## New Customer Change Map

When onboarding a new customer, these are the values that normally change.

| File | Property | Replace with | Why |
| --- | --- | --- | --- |
| `Definitions/global-settings.jsonc` | `tenantId` | customer tenant ID | tells EPAC which customer tenant to target |
| `Definitions/global-settings.jsonc` | `deploymentRootScope` | customer management group path | tells EPAC where to deploy |
| `Definitions/global-settings.jsonc` | `managedIdentityLocation` | approved Azure region | needed for remediation-capable assignments |
| `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` | `assignment.name` | resource name, at most 24 characters, such as `Lighthouse-Contoso` | pipeline lookup and Azure resource name |
| `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` | `assignment.displayName` | readable title such as `Deploy Azure Lighthouse for Contoso` | operator-facing label |
| `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` | `assignment.description` | customer-specific description | operator-facing description |
| `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` | `managedByTenantId` | MSP tenant ID | identifies the managing tenant |
| `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` | `managedByName` | offer name visible to customer | customer-visible Lighthouse offer |
| `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` | `managedByDescription` | offer description visible to customer | customer-visible explanation |
| `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` | `principalId` values | MSP group or service principal object IDs | determines who gets access |
| `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` | `principalIdDisplayName` values | your naming standard | helps operators understand who each authorization is for |
| `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` | `scope.pacbaseline` | customer management group path | determines where assignment is applied |
| `.azure-pipelines/epac-dev-pipeline.yml` | service connection variables | customer-specific service connection names if used | tells Azure DevOps which identities run each stage |
| `.azure-pipelines/templates/sanity-lighthouse.yml` | `policyAssignmentName.default` | same value as `assignment.name` | lets sanity stage find the assignment |
| `.azure-pipelines/templates/reset-lighthouse.yml` | `policyAssignmentName.default` | same value as `assignment.name` | lets reset stage find the assignment |

<a id="operator-safety-rules"></a>
## Operator Safety Rules

Before the first deployment for a new customer, check these rules.

- Do not put the customer tenant ID into `managedByTenantId`.
- Do not put the MSP tenant ID into `tenantId`.
- Do not use application IDs where the file requires object IDs.
- Do not change `assignment.name` without also changing the two pipeline templates.
- Do not assume a copied object ID from another customer is still correct.
- Do not remove the delete authorization unless you accept manual cleanup later.
- Do not keep old customer names in `displayName`, `managedByName`, or `managedByDescription`.

<a id="deployment-procedure"></a>
## Deployment Procedure

<a id="phase-1-prepare-the-msp-tenant"></a>
### Phase 1. Prepare the MSP tenant

1. Create or validate the MSP security groups referenced in the assignment file.
2. Add the correct MSP operators to those groups.
3. Confirm privileged groups use your approved access review and PIM process.
4. Collect the object IDs for every group and service principal referenced in the Lighthouse assignment.
5. Validate that any role intended for JIT is placed in `eligibleAuthorizations`, not in standing access.

<a id="phase-2-prepare-the-customer-tenant"></a>
### Phase 2. Prepare the customer tenant

1. Confirm the customer management group hierarchy and target subscriptions.
2. Confirm the deployment root scope that EPAC should own.
3. Validate that customer governance owners approve the proposed Lighthouse delegations.
4. Validate resource provider readiness for `Microsoft.ManagedServices` and `Microsoft.PolicyInsights`.
5. Decide whether the first rollout should be a limited pilot under a lower management group before broad rollout at `alz`.

<a id="phase-3-create-the-three-cicd-applications-and-service-connections"></a>
### Phase 3. Create the three CI/CD applications and service connections

1. Create the planning application.
2. Create the policy deployment application.
3. Create the role deployment application.
4. Prefer federated credentials for Azure DevOps where your operating model supports it.
5. Create three Azure DevOps service connections mapped to those applications.
6. Lock down who can use each service connection.

<a id="phase-4-update-the-repository"></a>
### Phase 4. Update the repository

1. Edit `Definitions/global-settings.jsonc`.
2. Edit `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc`.
3. Review `Definitions/policyDefinitions/Azure Lighthouse/Deploy-AzureLighthouse.json`.
4. Edit `.azure-pipelines/epac-dev-pipeline.yml` to use the production service connections.
5. If required, update the default `policyAssignmentName` in the Lighthouse templates.

<a id="phase-5-validate-locally-before-pipeline-execution"></a>
### Phase 5. Validate locally before pipeline execution

Use a privileged operator account in the customer tenant and run the EPAC planning script locally.

```powershell
./Scripts/Deploy/Build-DeploymentPlans.ps1 -PacEnvironmentSelector pacbaseline -DefinitionsRootFolder ./Definitions -OutputFolder ./Output -DevOpsType ado -InformationAction Continue
```

This validates the repo structure, schema, and assignment composition before Azure DevOps is introduced into the change path.

<a id="phase-6-run-the-pipeline"></a>
### Phase 6. Run the pipeline

Queue `.azure-pipelines/epac-dev-pipeline.yml`.

Expected runtime flow:

1. `Plan`
	Builds `policy-plan.json` and `roles-plan.json`.
2. `Deploy`
	Deploys policy resources first, then role assignments when changes exist.
3. `SanityLighthouse`
	Audits current Azure Lighthouse delegations and publishes a Lighthouse sanity report.
4. `ResetLighthouse`
	Runs only when the sanity output says reset is required because the delegated principal state has drifted.
5. `Remediate`
	Creates Azure Policy remediation tasks with `-NoWait` so the pipeline does not block on long-running remediation.

<a id="post-deployment-validation"></a>
## Post-Deployment Validation

<a id="in-the-customer-tenant"></a>
### In the customer tenant

Validate all of the following:

- the policy assignment exists at the expected scope
- remediation tasks are created where applicable
- the customer can see the MSP offer on the Azure Lighthouse service provider view
- no unexpected additional authorizations were introduced

<a id="in-the-msp-managing-tenant"></a>
### In the MSP managing tenant

Validate all of the following:

- delegated subscriptions appear under Azure Lighthouse
- baseline Reader access works for the Reader group
- eligible access can be activated for the intended operational groups
- the delete authorization exists so stale delegations can be removed later

<a id="customer-onboarding-checklist"></a>
## Customer Onboarding Checklist

Use this as the minimum handoff checklist before the first production run for a new customer.

- customer tenant ID is confirmed
- target management group and in-scope subscriptions are confirmed
- `Definitions/global-settings.jsonc` is updated for the customer scope
- `Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc` is updated with the correct MSP tenant ID, group object IDs, display names, and delegated roles
- MSP security groups exist and contain the correct operators
- customer governance owner approved the Lighthouse delegation model
- Azure DevOps service connections `sc-epac-customer-alz-plan`, `sc-epac-customer-alz-policy`, and `sc-epac-customer-alz-roles` exist and are authorized for the pipeline
- `Microsoft.ManagedServices` and `Microsoft.PolicyInsights` prerequisites are validated
- local `Build-DeploymentPlans.ps1` validation completed successfully
- pilot rollout scope and rollback owner are agreed before broad deployment

<a id="operating-model-after-go-live"></a>
## Operating Model After Go-Live

<a id="normal-changes"></a>
### Normal changes

Use pull requests and run the EPAC pipeline for these changes:

- adding or removing MSP groups
- changing delegated roles
- adjusting JIT eligible roles
- changing offer display names and descriptions
- expanding or reducing target scope

<a id="remediation-strategy"></a>
### Remediation strategy

Use remediation deliberately.

- During initial rollout, prefer controlled onboarding waves.
- Review the potential impact of DeployIfNotExists and Modify-style policies before scheduling recurring remediation.
- Keep automatic remediation for steady-state operations after the customer environment is stable.

<a id="drift-and-stale-delegation-cleanup"></a>
### Drift and stale delegation cleanup

This repository includes a Lighthouse sanity stage and a conditional reset stage specifically to deal with stale Azure Lighthouse delegations when MSP principal state changes.

That means you should not manually delete Lighthouse resources as a normal operating model. Update the assignment source of truth, rerun the pipeline, and let the sanity and reset stages handle drift.

<a id="known-constraints-and-important-notes"></a>
## Known Constraints and Important Notes

- Azure Lighthouse does not support the `Owner` role in delegations.
- Azure Lighthouse does not support roles with `DataActions`.
- The User Access Administrator authorization is supported only for the limited delegated-role scenarios Microsoft documents.
- If eligible authorizations are not supported in the managing tenant, deployments will fail until you remove or redesign that portion.
- `Microsoft.PolicyInsights` registration can block remediation at management group scope.
- The policy assignment name and the pipeline template defaults must stay aligned.

<a id="recommended-rollout-approach"></a>
## Recommended Rollout Approach

For a production MSP implementation, do not start by onboarding every customer subscription at once.

Recommended sequence:

1. Pilot on one non-critical customer management group or a limited subscription set.
2. Validate Reader visibility and JIT activation from the MSP tenant.
3. Validate remediation behavior and operational approvals.
4. Roll out to the broader `alz` hierarchy only after the pilot is stable.

<a id="summary"></a>
## Summary

This repository is intentionally compact. The core operator workflow is:

1. prepare MSP groups and customer tenant scope
2. create three CI/CD applications and three Azure DevOps service connections
3. update the EPAC configuration files in `Definitions`
4. update `.azure-pipelines/epac-dev-pipeline.yml`
5. run the pipeline
6. validate delegation, Reader visibility, and JIT activation

If you keep the MSP authorizations accurate in `Deploy-AzureLighthouse.jsonc` and keep the pipeline identities separated by duty, this repo is suitable as a production Azure Lighthouse onboarding and maintenance pattern for an MSP-managed customer environment.