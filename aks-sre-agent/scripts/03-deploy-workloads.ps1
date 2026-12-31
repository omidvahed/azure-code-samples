. (Join-Path $PSScriptRoot '00-variables.ps1')

$RegistryServer = az acr show --name $RegistryName --query loginServer --output tsv
if (-not $RegistryServer) { throw 'Registry login server not found.' }
$Manifests = Join-Path $SourceRoot 'kubernetes'

kubectl apply --filename (Join-Path $Manifests 'namespaces.yaml')
if ($LASTEXITCODE -ne 0) { throw 'Namespace deployment failed.' }

(Get-Content (Join-Path $Manifests 'workloads.yaml') -Raw).Replace('REGISTRY_FQDN', $RegistryServer) |
    kubectl apply --filename -
if ($LASTEXITCODE -ne 0) { throw 'Workload deployment failed.' }

kubectl rollout status deployment/network-demo-backend --namespace backend --timeout=180s
kubectl rollout status deployment/network-demo-frontend --namespace frontend --timeout=180s
if ($LASTEXITCODE -ne 0) { throw 'Workloads did not become ready.' }

kubectl get pods,services,endpointslices --namespace frontend --output wide
kubectl get pods,services,endpointslices --namespace backend --output wide
