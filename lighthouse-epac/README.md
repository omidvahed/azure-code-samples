# Azure Lighthouse with EPAC and Azure DevOps

Article: [Azure Lighthouse Deployment with EPAC and Azure DevOps](https://vakhsha.com/blog/blog-16.html).

A policy delegates every subscription under a management group to a managing tenant, and one Azure DevOps pipeline plans, deploys, checks and remediates it.

> All names and IDs are invented: Fabrikam is the managing tenant, Contoso is the customer. Replace every ID that starts with zeros, ones or twos. The list of roles is a short example, not a recommended access model.

| Path | What it is |
|---|---|
| `Definitions/global-settings.jsonc` | Tenant, management group and region |
| `Definitions/policyDefinitions` | The policy that creates the delegation |
| `Definitions/policyAssignments` | Who gets which role, permanent or only when activated |
| `.azure-pipelines` | The pipeline: plan, policy, roles, check, reset, remediate |
| `Scripts/Operations/Get-AzLighthouseDelegationSanity.ps1` | Compares the delegations in Azure with the code |
| `Scripts/Operations/Reset-AzLighthouseDelegations.ps1` | Removes a delegation that no longer matches, so that remediation creates it again |
| `resource-providers` | Check and register the providers that Lighthouse and Policy need |
| `docs/Deployment-Guide.md` | The full guide, step by step |

## How to use it

1. Copy this folder into the root of its own repository in Azure DevOps. The pipeline expects the paths from the root.
2. Follow [docs/Deployment-Guide.md](docs/Deployment-Guide.md).
3. Read the reset script before you run it: it deletes delegations.

`Scripts/Deploy`, `Scripts/Helpers` and `New-AzRemediationTasks.ps1` come from Microsoft's [Enterprise Azure Policy as Code](https://github.com/Azure/enterprise-azure-policy-as-code), partly changed for Lighthouse, under the license in `Scripts/LICENSE`. This is an older version; compare it with the current release before you use it in production.
