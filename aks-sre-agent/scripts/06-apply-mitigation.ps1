$ErrorActionPreference = 'Stop'
$SourceRoot = Split-Path $PSScriptRoot -Parent

$Applied = (Get-Date).ToUniversalTime().ToString('o')
kubectl apply --filename (Join-Path $SourceRoot 'kubernetes/allow-frontend-backend.yaml')
if ($LASTEXITCODE -ne 0) { throw 'Allow policy was not applied.' }
"MITIGATION_APPLIED_UTC=$Applied"

kubectl get networkpolicies --namespace backend
