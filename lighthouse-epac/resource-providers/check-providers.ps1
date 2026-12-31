$providers = @(
    "Microsoft.ManagedServices",
    "Microsoft.PolicyInsights"
)

$originalContext = Get-AzContext

$results = foreach ($sub in (Get-AzSubscription | Where-Object { $_.State -eq "Enabled" })) {
    Set-AzContext -SubscriptionId $sub.Id | Out-Null

    foreach ($provider in $providers) {
        $rp = Get-AzResourceProvider -ProviderNamespace $provider

        [PSCustomObject]@{
            SubscriptionName  = $sub.Name
            SubscriptionId    = $sub.Id
            ProviderNamespace = $provider
            RegistrationState = $rp.RegistrationState
        }
    }
}

# Restore original context
if ($originalContext) {
    Set-AzContext -SubscriptionId $originalContext.Subscription.Id -TenantId $originalContext.Tenant.Id | Out-Null
}

$results | Format-Table -AutoSize
