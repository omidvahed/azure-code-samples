# Azure SRE Agent and a NetworkPolicy outage in AKS

Article: [Azure SRE Agent and AKS: Healthy Pods, NetworkPolicy Outage](https://vakhsha.com/blog/blog-20.html).

All pods are healthy, and still the application is down. A NetworkPolicy blocks the traffic, and Azure SRE Agent has to find it.

Start with the free checks in `checks/`.

Set `$env:POC_SUBSCRIPTION_ID` to your test subscription and run the scripts in `scripts/` in order, from `01` to `08`. `09-cleanup.ps1` removes everything. The article shows what each step should return and what the setup costs.
