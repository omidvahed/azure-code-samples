. (Join-Path $PSScriptRoot '00-variables.ps1')

$RegistryServer = az acr show --name $RegistryName --query loginServer --output tsv
(Get-Content (Join-Path $SourceRoot 'kubernetes/negative-test-pods.yaml') -Raw).Replace('REGISTRY_FQDN', $RegistryServer) |
    kubectl apply --filename -
if ($LASTEXITCODE -ne 0) { throw 'Negative-test pods were not created.' }

kubectl wait --for=condition=Ready pod/wrong-app-label --namespace frontend --timeout=120s
kubectl wait --for=condition=Ready pod/wrong-namespace --namespace unauthorized --timeout=120s
if ($LASTEXITCODE -ne 0) { throw 'Negative-test pods are not ready.' }

$TcpProbe = @'
import socket
try:
    socket.create_connection(("network-demo-backend.backend.svc.cluster.local", 3001), timeout=3).close()
    print("TCP_CONNECTED")
except OSError as error:
    print("TCP_FAILED", type(error).__name__)
'@

foreach ($Source in @(
    @{ Namespace = 'frontend'; Pod = 'wrong-app-label'; Expected = 'TCP_FAILED' },
    @{ Namespace = 'unauthorized'; Pod = 'wrong-namespace'; Expected = 'TCP_FAILED' },
    @{ Namespace = 'frontend'; Pod = 'deployment/network-demo-frontend'; Expected = 'TCP_CONNECTED' }
)) {
    $Labels = if ($Source.Pod -like 'deployment/*') { 'app=network-demo-frontend' } else {
        kubectl get pod $Source.Pod --namespace $Source.Namespace --output jsonpath='{.metadata.labels.app}'
    }
    $Result = ((kubectl exec --namespace $Source.Namespace $Source.Pod -- python -c $TcpProbe 2>&1) -join ' ').Trim()
    [pscustomobject]@{
        SourceNamespace = $Source.Namespace
        SourcePod = $Source.Pod
        AppLabel = $Labels
        Result = $Result
        AsExpected = $Result.StartsWith($Source.Expected)
    }
}
