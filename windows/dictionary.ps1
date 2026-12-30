# OpenWhispr's dictionary from the command line. OpenWhispr must be open.
#   powershell -ExecutionPolicy Bypass -File dictionary.ps1                        list words
#   powershell -ExecutionPolicy Bypass -File dictionary.ps1 add "Herdr" "Kubernetes"  add words
#   powershell -ExecutionPolicy Bypass -File dictionary.ps1 remove "word"           remove words
param(
    [ValidateSet('list', 'add', 'remove')][string]$Action = 'list',
    [Parameter(ValueFromRemainingArguments)][string[]]$Words
)
$ErrorActionPreference = 'Stop'
$bridge = Get-Content "$env:USERPROFILE\.openwhispr\cli-bridge.json" -Raw | ConvertFrom-Json
$url = "http://127.0.0.1:$($bridge.port)/v1/dictionary"
$headers = @{ Authorization = "Bearer $($bridge.token)" }
if ($Action -ne 'list') {
    if (-not $Words) { throw "Give at least one word to $Action." }
    $body = [Text.Encoding]::UTF8.GetBytes((@{ $Action = @($Words) } | ConvertTo-Json))
    $null = Invoke-RestMethod "$url/update" -Method Post -Headers $headers -ContentType 'application/json' -Body $body
}
$list = @((Invoke-RestMethod "$url/list" -Headers $headers).data | ForEach-Object { if ($_ -is [string]) { $_ } else { $_.word } })
"$($list.Count) words: $($list -join ', ')"
