# Networking for an AI landing zone

A chatbot on Azure Container Apps that talks to Microsoft Foundry, in a hub and spoke network. All traffic is private, and it passes a firewall and a WAF. Four articles, in this order:

| Part | What you build | Article |
|---|---|---|
| [1-container-apps-environment](1-container-apps-environment) | The environment, and the choice between Consumption and workload profiles | [Container Apps Environment Networking](https://vakhsha.com/blog/blog-06.html) |
| [2-outbound-through-firewall](2-outbound-through-firewall) | Outbound traffic through the firewall in the hub | [VNet Integration, Central Firewall Traffic Logs](https://vakhsha.com/blog/blog-08.html) |
| [3-application-gateway-waf](3-application-gateway-waf) | Inbound traffic through Application Gateway with WAF | [Behind Application Gateway with WAF](https://vakhsha.com/blog/blog-14.html) |
| [4-foundry-private-endpoint](4-foundry-private-endpoint) | A private path to the AI services, with three DNS zones | [Foundry Private Endpoint and Private DNS](https://vakhsha.com/blog/blog-15.html) |

The articles show the setup in the Azure portal. The Bicep files here are written afterwards for the same design: they compile, and they have not been run as one deployment. Check them with `what-if` first.
