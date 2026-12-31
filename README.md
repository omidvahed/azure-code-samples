# Azure code samples

The code behind my articles on [vakhsha.com](https://vakhsha.com) and the videos on my [YouTube channel](https://www.youtube.com/@omidvahedv). One folder per article or series. The article explains why the design works, what it costs and which trap to avoid. The folder gives you the code, ready to copy.

| Folder | What it does | Article | Video |
|---|---|---|---|
| [network-manager-hub-spoke](network-manager-hub-spoke) | Hub and spoke over two tenants with Azure Virtual Network Manager: connectivity, routing through the firewall, central RDP block (Bicep) | [Azure Network Manager](https://vakhsha.com/blog/blog-02.html) | [Watch](https://www.youtube.com/watch?v=K8yp0mt86kg) |
| [ai-landing-zone](ai-landing-zone) | Networking for an AI landing zone in four parts: Container Apps, firewall, Application Gateway with WAF, private Foundry (Bicep, KQL, PowerShell) | [Part 1](https://vakhsha.com/blog/blog-06.html), [2](https://vakhsha.com/blog/blog-08.html), [3](https://vakhsha.com/blog/blog-14.html), [4](https://vakhsha.com/blog/blog-15.html) | |
| [aks-sre-agent](aks-sre-agent) | AKS with a NetworkPolicy outage that Azure SRE Agent has to find: images, cluster, fault, tests, cleanup (PowerShell, Python, YAML) | [Azure SRE Agent and AKS](https://vakhsha.com/blog/blog-20.html) | |
| [mana-legacy-nva-tag](mana-legacy-nva-tag) | Find the firewall VMs that need the LegacyVMNVA tag, apply it and check it (KQL, Azure CLI) | [LegacyVMNVA Tag and Azure MANA](https://vakhsha.com/blog/blog-19.html) | |
| [expressroute-resilience](expressroute-resilience) | Two routers with one preferred path, BFD, and the availability query (Cisco IOS XE, KQL) | [Azure ExpressRoute Part 1](https://vakhsha.com/blog/blog-23.html) | |
| [lighthouse-epac](lighthouse-epac) | Azure Lighthouse as policy, with the full Azure DevOps pipeline: plan, deploy, check, reset, remediate (JSON, YAML, PowerShell) | [Azure Lighthouse with EPAC](https://vakhsha.com/blog/blog-16.html) | |

## Before you deploy

- Use a test subscription. Several folders create resources that are billed per hour (Azure Firewall, Bastion, AKS, VMs).
- Read the cleanup step in the folder first, and run it when you are done.
- Never put a password in a file. The templates read it from an environment variable or ask for it.

Something does not work? [Open an issue](../../issues) with the error message and the folder name.

MIT license, except the Microsoft scripts in `lighthouse-epac/Scripts`, which have their own MIT license file. By [Omid Vahed Vakhshori](https://vakhsha.com).
