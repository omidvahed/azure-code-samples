# Free checks before you create anything. Run them block by block and read each result.

# --- Working context
$SubscriptionId = Read-Host 'Enter your test subscription ID'
$ResourceGroup = 'rg-sre-np-poc-dev'
$Location = 'swedencentral'
 
az account set --subscription $SubscriptionId
az account show --query '{name:name,id:id,state:state}' --output json

# --- Price of the node size
$Filter = [uri]::EscapeDataString(
    "armRegionName eq '$Location' and armSkuName eq 'Standard_D4as_v7'")
$Prices = Invoke-RestMethod -Uri (
    "https://prices.azure.com/api/retail/prices?currencyCode='EUR'&" +
    '$filter=' + $Filter)
 
$Prices.Items |
    Where-Object {
        $_.type -eq 'Consumption' -and
        $_.skuName -notmatch 'Spot|Low Priority' -and
        $_.productName -notmatch 'Windows'
    } |
    Select-Object retailPrice, currencyCode, unitOfMeasure, effectiveStartDate

# --- Price of the SRE Agent
$SrePrices = Invoke-RestMethod -Uri (
    'https://azure.microsoft.com/api/v3/pricing/sre-agent/calculator/' +
    '?culture=en-us&discount=mosp&currency=EUR')
 
$SrePrices.offers.'sre-agent-active-and-always-on-flow'.prices.
    peragentunit.'sweden-central'

# --- vCPU quota
$Usage = az vm list-usage --location $Location --output json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'Quota lookup failed' }
 
$Usage |
    Where-Object { $_.name.value -match '^(cores|standardDasv7Family)$' } |
    Select-Object @{Name='Quota'; Expression={$_.name.value}}, currentValue, limit

# --- AKS versions in the region
az aks get-versions --location $Location --output json
if ($LASTEXITCODE -ne 0) { throw 'AKS version lookup failed' }

# --- What the installed CLI supports
$PoolHelp = az aks nodepool update --help | Out-String
[pscustomobject]@{
    MaxSurgeSupported = $PoolHelp.Contains('--max-surge')
    MaxUnavailableSupported = $PoolHelp.Contains('--max-unavailable')
}

# --- Resource providers
$Providers = @(
    'Microsoft.ContainerService'
    'Microsoft.ContainerRegistry'
    'Microsoft.Network'
    'Microsoft.OperationalInsights'
    'Microsoft.Insights'
)
 
foreach ($Provider in $Providers) {
    az provider show --namespace $Provider `
        --query '{provider:namespace,state:registrationState}' --output json
    if ($LASTEXITCODE -ne 0) { throw "Provider lookup failed: $Provider" }
}

# --- Python base image on Docker Hub
$BaseTag = Invoke-RestMethod -Uri (
    'https://hub.docker.com/v2/repositories/library/python/tags/3.12-slim-bookworm/')
$BaseImage = @($BaseTag.images | Where-Object {
    $_.architecture -eq 'amd64' -and $_.os -eq 'linux'
})
if ($BaseImage.Count -ne 1) { throw 'Review the base-image platform selection' }
$PythonBase = 'docker.io/library/python:3.12-slim-bookworm@' + $BaseTag.digest
 
[pscustomobject]@{
    PinnedBase = $PythonBase
    Amd64Digest = $BaseImage[0].digest
    Updated = $BaseTag.last_updated
}

# --- Digest of that image
$RegistryToken = (Invoke-RestMethod -Uri (
    'https://auth.docker.io/token?service=registry.docker.io&' +
    'scope=repository:library/python:pull')).token
$Headers = @{
    Authorization = 'Bearer ' + $RegistryToken
    Accept = 'application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json'
}
$Manifest = Invoke-RestMethod -Headers $Headers -Uri (
    'https://registry-1.docker.io/v2/library/python/manifests/' + $BaseImage[0].digest)
$ImageConfig = Invoke-RestMethod -Headers $Headers -Uri (
    'https://registry-1.docker.io/v2/library/python/blobs/' + $Manifest.config.digest)
 
$ImageConfig.config.Env | Where-Object { $_ -match '^PYTHON_VERSION=' }
