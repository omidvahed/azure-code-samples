# EPAC Lighthouse Architecture

This document is tailored to this repository and reflects the current EPAC Lighthouse implementation, deployment scope, and Azure DevOps execution flow.

## 1. Purpose and operating model

```mermaid
flowchart LR
    classDef repo fill:#f4f1e8,stroke:#8a6d1d,color:#1f1f1f
    classDef pipe fill:#e8f0fb,stroke:#3b6ea5,color:#1f1f1f
    classDef customer fill:#eef6ea,stroke:#4c7a3d,color:#1f1f1f
    classDef msp fill:#fbefe8,stroke:#a55b3b,color:#1f1f1f
    classDef note fill:#f7f7f7,stroke:#777,color:#1f1f1f,stroke-dasharray: 4 4

    subgraph Repo[Repository source of truth]
        GS[Definitions/global-settings.jsonc\npacSelector: pacbaseline\ndeploymentRootScope: alz\nmanagedIdentityLocation: westeurope]
        PD[Definitions/policyDefinitions/Azure Lighthouse/Deploy-AzureLighthouse.json\nDeployIfNotExists policy definition]
        PA[Definitions/policyAssignments/pacbaseline/ALZ/Deploy-AzureLighthouse.jsonc\nassignment: Deploy-AzureLighthouse]
    end

    subgraph Customer[Customer tenant execution scope]
        MG[Management group root\n/providers/Microsoft.Management/managementGroups/alz]
        ASG[Policy assignment with system-assigned identity\nEPAC authoritative scope]
        SUBS[Child subscriptions under the management group\nexecution targets for Lighthouse resources]
        LH[Azure Lighthouse registration + assignment resources\nMicrosoft.ManagedServices]
        REM[Remediation path\nprovider registration, policy remediation, drift cleanup]
    end

    subgraph MSP[MSP managing tenant]
        MT[managedByTenantId\n22222222-2222-2222-2222-222222222222]
        ST[Standing access\nReader\nPolicy-related service principal access\nUser Access Administrator with delegated roles]
        JIT[Eligible access with PIM\nContributor, Network Contributor, Backup Operator, Security Reader\nmaximumActivationDuration: PT8H]
    end

    subgraph Intent[Project purpose]
        GOAL[Use EPAC to enforce and maintain Azure Lighthouse delegation\nfrom one management-group policy assignment\nacross all in-scope subscriptions]
    end

    GOAL --> GS
    GS --> MG
    PD --> ASG
    PA --> ASG
    MG --> ASG --> SUBS --> LH
    ASG --> REM
    MT --> ST
    MT --> JIT
    PA --> MT
    LH -.delegates customer subscriptions to.-> ST
    LH -.enables eligible elevation for.-> JIT

    NOTE[Key repo behavior\nPolicies and assignments are authored at management-group scope.\nThe pipeline still enumerates subscriptions for sanity checks, reset, remediation, and subscription-level Lighthouse deployment details.]:::note
    MG -.-> NOTE

    class GS,PD,PA repo
    class MG,ASG,SUBS,LH,REM customer
    class MT,ST,JIT msp
    class GOAL pipe
```

## 2. Azure DevOps pipeline structure

```mermaid
flowchart TB
    classDef trigger fill:#f4f1e8,stroke:#8a6d1d,color:#1f1f1f
    classDef stage fill:#e8f0fb,stroke:#3b6ea5,color:#1f1f1f
    classDef artifact fill:#eef6ea,stroke:#4c7a3d,color:#1f1f1f
    classDef decision fill:#fbefe8,stroke:#a55b3b,color:#1f1f1f
    classDef note fill:#f7f7f7,stroke:#777,color:#1f1f1f,stroke-dasharray: 4 4

    TR[Trigger\nbranches: main, feature/*\npaths: Definitions, Scripts, .azure-pipelines]:::trigger
    YAML[.azure-pipelines/epac-dev-pipeline.yml\npacEnvironmentSelector: pacbaseline]:::trigger
    SC[Current YAML service connections\nplanServiceConnection = sc-epac-customer-alz\ndeployServiceConnection = sc-epac-customer-alz\nrolesServiceConnection = sc-epac-customer-alz]:::note
    PROD[README production guidance\nuse three separate identities for plan, policy deploy, and role deploy]:::note

    PLAN[Stage 1: Plan\ntemplates/plan.yml\nBuild-DeploymentPlans.ps1]:::stage
    PLANART[Artifact: plans-pacbaseline\nPolicy plan JSON\nRole plan JSON\nOutput flags:\ndeployPolicyChanges\ndeployRoleChanges]:::artifact

    DPOL[Stage 2a: Deploy Policy\ntemplates/deploy-policy.yml\nDeploy-PolicyPlan.ps1]:::stage
    DROL[Stage 2b: Deploy Roles\ntemplates/deploy-roles.yml\nDeploy-RolesPlan.ps1]:::stage

    SAN[Stage 3: SanityLighthouse\ntemplates/sanity-lighthouse.yml\nGet-AzLighthouseDelegationSanity.ps1]:::stage
    SANART[Artifact: lighthouse-sanity-pacbaseline.json\nIncludes recommendation for reset path]:::artifact

    RESETQ{Sanity recommends reset?\nlighthouseResetRecommended = true}:::decision
    RESET[Stage 4: ResetLighthouse\ntemplates/reset-lighthouse.yml\nReset-AzLighthouseDelegations.ps1]:::stage

    REM[Stage 5: Remediate\ntemplates/remediate.yml\nNew-AzRemediationTasks.ps1\nNoWait mode]:::stage

    TR --> YAML --> PLAN --> PLANART
    YAML --> SC
    SC -.current state.-> PLAN
    SC -.current state.-> DPOL
    SC -.current state.-> DROL
    PROD -.target operating model.-> SC

    PLANART -->|deployPolicyChanges = yes| DPOL
    DPOL -->|if role changes exist| DROL
    PLANART -->|deployRoleChanges = yes| DROL

    DPOL --> SAN
    DROL --> SAN
    SAN --> SANART --> RESETQ
    RESETQ -->|yes| RESET
    RESETQ -->|no| REM
    RESET --> REM

    OUT[Outcome\n1. EPAC plans built from Definitions and Scripts\n2. Management-group policy assignment updated\n3. Role assignments applied when needed\n4. Existing delegations audited\n5. Stale delegations reset only when recommended\n6. Remediation tasks created for in-scope subscriptions]:::artifact
    REM --> OUT
```

## 3. Reading guide

- The repository manages one EPAC environment: `pacbaseline`.
- The authoritative Azure scope is the management group `alz`.
- Azure Lighthouse is enforced by the `Deploy-AzureLighthouse` policy assignment and propagated to child subscriptions.
- The current pipeline YAML uses one shared Azure DevOps service connection value for planning, policy deployment, and role deployment.
- The README documents a stronger production model with separate identities for those three responsibilities.