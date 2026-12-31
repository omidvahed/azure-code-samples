# Tests of the two apps and the Kubernetes files. Nothing is deployed.

$SourceRoot = Split-Path $PSScriptRoot -Parent
$Python = 'python'  # from an environment with requirements-test.txt installed
$env:PYTHONDONTWRITEBYTECODE = '1'
 
& $Python -m pytest `
    (Join-Path $SourceRoot 'network-demo-frontend/tests') `
    (Join-Path $SourceRoot 'network-demo-backend/tests') `
    (Join-Path $SourceRoot 'tests') `
    -q -p no:cacheprovider --import-mode=importlib
if ($LASTEXITCODE -ne 0) { throw 'Source tests failed' }
