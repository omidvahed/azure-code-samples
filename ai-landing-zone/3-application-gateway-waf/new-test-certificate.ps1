param(
    [Parameter(Mandatory)][string]$DnsName,
    [string]$PfxPath = ".\appgw-test.pfx"
)

# Self-signed, for a test environment only.
$cert = New-SelfSignedCertificate -DnsName $DnsName -CertStoreLocation Cert:\LocalMachine\My -FriendlyName "AppGW Test Cert"

$PfxPassword = Read-Host -AsSecureString "Password for the PFX file"

Export-PfxCertificate -Cert $cert -FilePath $PfxPath -Password $PfxPassword
