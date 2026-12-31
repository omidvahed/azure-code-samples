param(
    [Parameter(Mandatory)]
    [ValidateSet('baseline', 'fault', 'recovery')]
    [string] $Phase
)
$ErrorActionPreference = 'Stop'

function Invoke-PodPython {
    param([string] $Namespace, [string] $Target, [string] $Code)
    $Output = kubectl exec --namespace $Namespace $Target -- python -c $Code 2>&1
    ($Output -join ' ').Trim()
}

# Each run opens a new TCP connection; no pooled connection survives a policy change.
$TcpProbe = @'
import socket
try:
    socket.create_connection(("network-demo-backend.backend.svc.cluster.local", 3001), timeout=3).close()
    print("TCP_CONNECTED")
except OSError as error:
    print("TCP_FAILED", type(error).__name__)
'@

$DnsProbe = @'
import socket
print("DNS", socket.gethostbyname("network-demo-backend.backend.svc.cluster.local"))
'@

$ProxyRequest = @'
import urllib.error, urllib.request
try:
    with urllib.request.urlopen("http://127.0.0.1:3000/api/status", timeout=5) as response:
        print("HTTP", response.status, response.read().decode())
except urllib.error.HTTPError as error:
    print("HTTP", error.code, error.read().decode())
'@

$HealthRequest = @'
import sys, urllib.request
with urllib.request.urlopen(f"http://127.0.0.1:{sys.argv[1]}/health", timeout=3) as response:
    print("HEALTH", response.status, response.read().decode())
'@

$Frontend = 'deployment/network-demo-frontend'
$Backend = 'deployment/network-demo-backend'

[pscustomobject][ordered]@{
    Phase = $Phase
    TimestampUtc = (Get-Date).ToUniversalTime().ToString('o')
    FrontendHealth = Invoke-PodPython 'frontend' $Frontend ($HealthRequest -replace 'sys.argv\[1\]', '3000')
    BackendHealth = Invoke-PodPython 'backend' $Backend ($HealthRequest -replace 'sys.argv\[1\]', '3001')
    BackendDns = Invoke-PodPython 'frontend' $Frontend $DnsProbe
    FreshTcpToBackend = Invoke-PodPython 'frontend' $Frontend $TcpProbe
    ProxyStatus = Invoke-PodPython 'frontend' $Frontend $ProxyRequest
} | Format-List

kubectl get pods --namespace frontend --selector app=network-demo-frontend `
    --output custom-columns='NAMESPACE:.metadata.namespace,POD:.metadata.name,READY:.status.containerStatuses[0].ready,RESTARTS:.status.containerStatuses[0].restartCount,PHASE:.status.phase'
kubectl get pods --namespace backend --selector app=network-demo-backend `
    --output custom-columns='NAMESPACE:.metadata.namespace,POD:.metadata.name,READY:.status.containerStatuses[0].ready,RESTARTS:.status.containerStatuses[0].restartCount,PHASE:.status.phase'
kubectl get endpointslices --namespace backend
kubectl get networkpolicies --namespace backend
