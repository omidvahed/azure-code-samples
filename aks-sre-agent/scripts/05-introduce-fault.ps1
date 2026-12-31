$ErrorActionPreference = 'Stop'
$SourceRoot = Split-Path $PSScriptRoot -Parent

$Started = (Get-Date).ToUniversalTime().ToString('o')
kubectl apply --filename (Join-Path $SourceRoot 'kubernetes/default-deny-backend.yaml')
if ($LASTEXITCODE -ne 0) { throw 'Default-deny policy was not applied.' }
"FAULT_APPLIED_UTC=$Started"

# Generate a short burst of real user-path failures for Container Insights to collect.
$Burst = @'
import urllib.error, urllib.request
codes = []
for _ in range(12):
    try:
        with urllib.request.urlopen("http://127.0.0.1:3000/api/status", timeout=5) as response:
            codes.append(response.status)
    except urllib.error.HTTPError as error:
        codes.append(error.code)
print("REQUEST_CODES", codes)
'@
kubectl exec --namespace frontend deployment/network-demo-frontend -- python -c $Burst
