$ErrorActionPreference = 'Stop'

if (-not $env:POC_SUBSCRIPTION_ID) {
    throw 'Set $env:POC_SUBSCRIPTION_ID to your test subscription ID first.'
}

$SubscriptionId = $env:POC_SUBSCRIPTION_ID
$ResourceGroup = 'rg-sre-np-poc-dev'
$NodeResourceGroup = 'rg-sre-np-poc-dev-nodes'
$Location = 'swedencentral'
# Registry names are global; override with $env:POC_REGISTRY_NAME if this one is taken.
$RegistryName = if ($env:POC_REGISTRY_NAME) { $env:POC_REGISTRY_NAME } else { 'acrsrenppocdev1108' }
$ClusterName = 'aks-sre-np-poc-dev'
$VnetName = 'vnet-sre-np-poc-dev'
$SubnetName = 'snet-aks-nodes'
$KubernetesVersion = '1.36.5'
$NodeSize = 'Standard_D4as_v7'
$ImageTag = '0.1.0'
$PythonBase = 'docker.io/library/python:3.12-slim-bookworm@sha256:935c3c5b12357a7e10caa9c1e6ca5692344d97cf229832ef584be2cec9fc03df'
$Tags = @('project=aks-networkpolicy-sre-poc', 'budget-eur=160', 'retention-hours=48')
$SourceRoot = Split-Path $PSScriptRoot -Parent

az account set --subscription $SubscriptionId
if ($LASTEXITCODE -ne 0) { throw 'Could not select the subscription.' }
$Account = az account show --output json | ConvertFrom-Json
if ($Account.id -ne $SubscriptionId -or $Account.state -ne 'Enabled') {
    throw 'Unexpected or disabled subscription context.'
}
