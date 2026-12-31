# ExpressRoute: one preferred path, fast failover, simple monitoring

Article: [Azure ExpressRoute Part 1](https://vakhsha.com/blog/blog-23.html).

- `router-1-primary.cfg` and `router-2-secondary.cfg`: local preference for traffic to Azure, a longer AS path for traffic from Azure, BFD, and a prefix list so that a default route is never announced by mistake.
- `circuit-traffic.ps1`: bits in and out on both connections.
- `availability.kql`: ARP and BGP availability over time.

The router configuration comes from documentation and was not run on a physical router. Change the addresses, the VLAN and the AS number before you use it.
