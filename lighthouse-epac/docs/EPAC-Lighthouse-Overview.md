# EPAC Lighthouse Overview

This is a high-level visual for this repository's EPAC Lighthouse operating model and deployment flow.

```mermaid
flowchart TB
    classDef source fill:#f6f1e7,stroke:#b9852f,stroke-width:2px,color:#1f1f1f
    classDef pipeline fill:#edf4ff,stroke:#4e7db8,stroke-width:2px,color:#1f1f1f
    classDef stage fill:#ffffff,stroke:#4e7db8,stroke-width:2px,color:#1f1f1f
    classDef customer fill:#eef8ef,stroke:#5e8b61,stroke-width:2px,color:#1f1f1f
    classDef msp fill:#fbefe8,stroke:#b86c4c,stroke-width:2px,color:#1f1f1f
    classDef outcome fill:#eaf7f0,stroke:#3d8a67,stroke-width:2px,color:#1f1f1f
    classDef accent fill:#fff8e1,stroke:#d4a62a,stroke-width:2px,color:#1f1f1f,stroke-dasharray: 6 4

    subgraph SRC[Source and governance]
        MAIN[Main branch]
        DEF[EPAC definitions\nPolicies and assignments]
    end

    subgraph ADO[Azure DevOps pipeline]
        PLAN[Plan]
        DEPLOY[Deploy policies]
        ROLES[Deploy roles]
        SANITY[Audit Lighthouse]
        RESET[Reset stale delegations\nwhen needed]
        REMEDIATE[Start remediation]
    end

    subgraph CUSTOMER[Customer tenant]
        MG[Management group\nAuthoritative EPAC scope]
        SUBS[Subscriptions]
        LIGHTHOUSE[Azure Lighthouse\ndeployed across in-scope subscriptions]
    end

    subgraph MSP[MSP tenant]
        ACCESS[Standing access\nand eligible access]
    end

    OUTCOME[Secure delegated operations\nthrough EPAC-managed Azure Lighthouse]:::outcome

    MAIN --> DEF
    DEF --> PLAN
    PLAN --> DEPLOY --> ROLES --> SANITY
    SANITY --> RESET --> REMEDIATE
    SANITY --> REMEDIATE

    REMEDIATE --> MG --> SUBS --> LIGHTHOUSE
    LIGHTHOUSE --> ACCESS
    ACCESS --> OUTCOME

    NOTE[Repository intent\nOne EPAC environment, one management-group policy model, subscription-level Lighthouse execution]:::accent
    DEF -.-> NOTE

    class MAIN,DEF source
    class PLAN,DEPLOY,ROLES,SANITY,RESET,REMEDIATE stage
    class MG,SUBS,LIGHTHOUSE customer
    class ACCESS msp
```

## Visual narrative

- Source-controlled EPAC definitions drive the Azure DevOps pipeline.
- The pipeline plans first, deploys policy and role changes, audits current Lighthouse state, resets stale delegations only when necessary, and then starts remediation.
- The customer management group is the authoritative scope, while child subscriptions receive the Azure Lighthouse delegation outcome.
- The MSP tenant receives delegated operational access through the deployed Lighthouse configuration.