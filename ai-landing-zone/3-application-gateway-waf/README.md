# 3. Container Apps behind Application Gateway with WAF

Article: [Azure Container Apps Behind Application Gateway with WAF](https://vakhsha.com/blog/blog-14.html).

- `private-dns-zone.txt`: wildcard record for the private IP address of the environment.
- `new-test-certificate.ps1`: self-signed certificate for a test listener. It asks for the password.
- `access-log.kql`: who called what, and which backend answered.
- `waf-detections.kql`: which clients trigger WAF rules in detection mode. Check this before you switch to prevention.
