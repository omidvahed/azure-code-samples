. (Join-Path $PSScriptRoot '00-variables.ps1')

$Existing = az acr list --resource-group $ResourceGroup --query "[?name=='$RegistryName'].name" --output tsv
if (-not $Existing) {
    $Available = az acr check-name --name $RegistryName --query nameAvailable --output tsv
    if ($Available -ne 'true') { throw "Registry name '$RegistryName' is not available." }

    az acr create `
        --resource-group $ResourceGroup `
        --name $RegistryName `
        --location $Location `
        --sku Basic `
        --admin-enabled false `
        --tags $Tags `
        --output none
    if ($LASTEXITCODE -ne 0) { throw 'Registry creation failed.' }
}

Push-Location $SourceRoot
try {
    foreach ($Service in 'network-demo-frontend', 'network-demo-backend') {
        $Log = Join-Path $HOME "acr-build-$Service.log"
        az acr build `
            --registry $RegistryName `
            --image "${Service}:$ImageTag" `
            --file "$Service/Dockerfile" `
            --build-arg "PYTHON_BASE=$PythonBase" `
            --platform linux/amd64 `
            . *> $Log
        if ($LASTEXITCODE -ne 0) {
            Get-Content $Log -Tail 40
            throw "Cloud build failed for $Service."
        }
        "Built ${Service}:$ImageTag (log: $Log)"
    }
}
finally {
    Pop-Location
}

foreach ($Service in 'network-demo-frontend', 'network-demo-backend') {
    az acr repository show `
        --name $RegistryName `
        --image "${Service}:$ImageTag" `
        --query '{image:name,digest:digest,created:createdTime}' `
        --output json
}
