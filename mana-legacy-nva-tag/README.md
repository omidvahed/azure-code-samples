# Prepare firewall VMs for Azure MANA with the LegacyVMNVA tag

Article: [LegacyVMNVA Tag and Azure MANA: How to Prepare Your NVAs](https://vakhsha.com/blog/blog-19.html). It explains when the tag helps, when it does not, and until when Microsoft honours it. Read that first.

1. Run `find-candidates.kql` in Azure Resource Graph Explorer to list the appliance VMs.
2. Run `./apply-tag.sh <resource-group> <vm-name>` for each VM that needs the tag.
3. Run `validate.kql` to see the result.
