# Resource providers for Azure Lighthouse and Azure Policy

Article: [Azure Lighthouse Deployment with EPAC and Azure DevOps](https://vakhsha.com/blog/blog-16.html).

- `check-providers.ps1`: shows the registration state in every subscription you can reach. Changes nothing.
- `register-providers.ps1`: registers both providers in a whole management group tree. Set `$rootMgId` first.
