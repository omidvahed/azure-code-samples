. (Join-Path $PSScriptRoot '00-variables.ps1')

# The query command ships in a preview CLI extension; install it once without prompting.
az extension add --name log-analytics --allow-preview true --only-show-errors

$WorkspaceId = az monitor log-analytics workspace list `
    --resource-group $ResourceGroup --query '[0].customerId' --output tsv
if (-not $WorkspaceId) { throw 'Log Analytics workspace not found.' }

# ContainerLogV2 stores each JSON log line from the frontend in LogMessage.
$Query = @'
ContainerLogV2
| where TimeGenerated > ago(2h)
| where PodNamespace == "frontend" and ContainerName == "frontend"
| extend Event = tostring(LogMessage.event), ErrorId = tostring(LogMessage.error_id)
| where Event startswith "dependency"
| summarize Requests = count() by bin(TimeGenerated, 1m), Event, ErrorId
| order by TimeGenerated asc
'@

az monitor log-analytics query `
    --workspace $WorkspaceId `
    --analytics-query $Query `
    --query "[].{Minute:TimeGenerated, Event:Event, ErrorId:ErrorId, Requests:Requests}" `
    --output table
