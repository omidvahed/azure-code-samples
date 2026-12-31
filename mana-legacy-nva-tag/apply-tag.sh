#!/usr/bin/env bash
# Usage: ./apply-tag.sh <resource-group> <vm-name>
# Read the article first: the tag is for appliances that do not support MANA yet.
set -euo pipefail
rg="$1"; vm="$2"
vmId=$(az vm show --resource-group "$rg" --name "$vm" --query id --output tsv)
az tag update --resource-id "$vmId" --operation Merge --tags "LegacyVMNVA=" --only-show-errors
az vm reapply --resource-group "$rg" --name "$vm"
