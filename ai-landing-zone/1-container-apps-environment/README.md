# 1. Container Apps environment

Article: [Container Apps Environment Networking and Workload Profiles](https://vakhsha.com/blog/blog-06.html).

`main.bicep` creates a Consumption environment that logs to an existing Log Analytics workspace.

```bash
az deployment group create --resource-group "<resource group>" --template-file main.bicep \
  --parameters logAnalyticsWorkspaceName="<workspace name>"
```
