# Hub and spoke with Azure Virtual Network Manager

The scenario of the video [Azure Virtual Network Manager in Minutes, Part 1](https://www.youtube.com/watch?v=K8yp0mt86kg) and the article [Azure Network Manager](https://vakhsha.com/blog/blog-02.html).

![Diagram of the scenario](images/diagram.png)

`T01` and `T02` are two tenants. You can also run it in one tenant: leave out `T02-S01-R1` and the two remote parameters.

> **This is the older scenario, from the first video.** A new video with completely overhauled code and a new repository structure is coming in the next months. If you need something now, use this one. Otherwise, wait for the new version.
>
> In December 2026 the exported ARM templates from the video were replaced by the Bicep files below, because the templates contained circular references. Names and address ranges are the same. The files compile, and this version has not been run in Azure yet, so check it with `what-if` first.

| File | Creates |
|---|---|
| `network.bicep` | Spokes with a test VM each and, for the first group, the hub with Azure Firewall and Bastion |
| `T01-S01-R1.bicepparam` | Hub, `10.31.0.0/16` and `172.18.0.0/16` in West Europe |
| `T01-S02-R2.bicepparam` | `10.32.0.0/16` and `172.19.0.0/16` in Sweden Central |
| `T02-S01-R1.bicepparam` | `10.21.0.0/16` and `172.21.0.0/16` in East US |
| `network-manager.bicep` | Network Manager, network group, connectivity, routing and the RDP block |

## 1. Deploy the networks

```bash
git clone https://github.com/omidvahed/azure-code-samples.git
cd azure-code-samples/network-manager-hub-spoke

read -rs VM_ADMIN_PASSWORD && export VM_ADMIN_PASSWORD

az account set --subscription "<subscription 1>"
az group create --name T01-S01-R1 --location westeurope
az deployment group create --resource-group T01-S01-R1 --parameters T01-S01-R1.bicepparam

az account set --subscription "<subscription 2>"
az group create --name T01-S02-R2 --location swedencentral
az deployment group create --resource-group T01-S02-R2 --parameters T01-S02-R2.bicepparam
```

For the second tenant, sign in with `az login --tenant "<tenant 2>"` and do the same with `T02-S01-R1` in `eastus`.

## 2. Deploy Network Manager

```bash
az account set --subscription "<subscription 1>"
az deployment group create --resource-group T01-S01-R1 --template-file network-manager.bicep \
  --parameters scopeSubscriptionIds='["<subscription 1>","<subscription 2>"]' \
               hubVnetId="<resource ID of T01-vnet-H01>" \
               spokeVnetIds='["<resource ID of spoke 1>","<resource ID of spoke 2>"]'
```

A spoke in the other tenant also needs `remoteTenantId` and `remoteSubscriptionId`, and the other tenant must accept the connection on its side before its networks can join the group.

## 3. Commit, or nothing happens

A configuration does nothing until you deploy it to a region. This is the step people forget.

```bash
az network manager post-commit --resource-group T01-S01-R1 --network-manager-name ANM01 \
  --commit-type "Connectivity" \
  --configuration-ids "<connectivityConfigurationId from the output>" \
  --target-locations "westeurope" "swedencentral"
```

Do the same for `Routing` and `SecurityAdmin` with their own configuration IDs. Commit `SecurityAdmin` last: it blocks RDP in every spoke, also through Bastion.

## 4. Clean up

Azure Firewall and Bastion are billed for every hour that they exist.

```bash
az group delete --name T01-S01-R1
az group delete --name T01-S02-R2
```
