# 2. Outbound traffic through the firewall

Article: [Azure Container Apps: VNet Integration, Central Firewall Traffic Logs](https://vakhsha.com/blog/blog-08.html).

`main.bicep` creates the apps spoke with a subnet that is delegated to Container Apps, and a route table that sends everything to the firewall in the hub.

Peer the spoke with the hub, and use an environment with workload profiles: a Consumption only environment does not support your own route table. Test from the console of the app with `wget https://vakhsha.com` and look for the request in the firewall log.
