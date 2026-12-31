# 4. Private endpoint for Microsoft Foundry

Article: [Azure AI Foundry Private Endpoint and Private DNS Setup](https://vakhsha.com/blog/blog-15.html).

Foundry answers on three service names, so one private endpoint needs three private DNS zones. `main.bicep` creates the endpoint and the zones, and links the zones to every virtual network that has to resolve them. Miss one link, and that network keeps using the public name.

```bash
az deployment group create --resource-group "<resource group>" --template-file main.bicep \
  --parameters foundryName="<foundry resource>" subnetId="<subnet resource ID>" \
               linkedVnetIds='["<AI spoke ID>","<apps spoke ID>","<hub ID>"]'
```

When it works, turn off public access on the Foundry resource.
