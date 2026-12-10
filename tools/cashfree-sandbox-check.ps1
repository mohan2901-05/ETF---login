#Requires -Version 5.1
[CmdletBinding()]
param([ValidateSet('All','Pan','Bank','Payouts')][string]$Check = 'All')

$ErrorActionPreference = 'Stop'

function Invoke-SandboxCheck($Label, $Prefix, $Path, $Version, $Body) {
    $headers = @{
        'x-client-id' = [Environment]::GetEnvironmentVariable($Prefix + 'CLIENT_ID', 'Process')
        'x-client-secret' = [Environment]::GetEnvironmentVariable($Prefix + 'CLIENT_SECRET', 'Process')
        'x-api-version' = $Version
    }
    $request = @{
        Uri = 'https://sandbox.cashfree.com' + $Path
        Headers = $headers
        UseBasicParsing = $true
        MaximumRedirection = 0
        TimeoutSec = 20
    }
    if ($null -ne $Body) {
        $request.Method = 'Post'
        $request.ContentType = 'application/json'
        $request.Body = ConvertTo-Json -InputObject $Body -Compress
    }
    try {
        $response = Invoke-WebRequest @request
        $status = [int]$response.StatusCode
        $content = $response.Content
    } catch {
        $response = $_.Exception.Response
        if ($null -eq $response) {
            Write-Output "$Label transport=$($_.Exception.GetType().Name) status=$($_.Exception.Status)"
            return
        }
        $status = [int]$response.StatusCode
        $content = $_.ErrorDetails.Message
        if (!$content) {
            $stream = $response.GetResponseStream()
            if ($stream) {
                $reader = [IO.StreamReader]::new($stream)
                try { $content = $reader.ReadToEnd() } finally { $reader.Dispose() }
            }
        }
    }
    $fields = @()
    if ($content) {
        try { $result = ConvertFrom-Json -InputObject $content } catch { $result = $null }
        foreach ($field in 'code','status','pan_status','account_status','account_status_code','status_code','valid','name_match_result') {
            $value = $result.$field
            if ($value -is [bool] -or ($value -is [string] -and $value -cmatch '^[A-Za-z][A-Za-z0-9_]{0,79}$')) {
                # Only emit token-shaped outcome fields, never raw responses or request data.
                if ($value -is [string] -and (
                    $value -imatch '^(?:[A-Z]{5}[0-9]{4}[A-Z]|[A-Z]{4}0[A-Z0-9]{6})$' -or
                    $value -ceq $headers['x-client-id'] -or $value -ceq $headers['x-client-secret'])) { continue }
                $fields += "$field=$value"
            }
        }
        if ($result.type -cin 'validation_error','invalid_request_error','authentication_error','api_error') {
            $fields += "type=$($result.type)"
        }
        if ($status -ge 400) {
            # Retain only known error vocabulary. Provider messages can echo submitted data.
            $words = 'a','access','account','activated','api','apis','bank','cashfree','client','contact',
                'disabled','enable','enabled','for','id','invalid','ip','is','merchant','not','on','pan',
                'please','product','request','service','support','the','this','to','verification',
                'version','whitelisted','with','your','feature','kindly','details','type','transfer_id',
                'does','exist','found','suite','module','facility','functionality','capability','vrs','services',
                'api(s)','product(s)','feature(s)','service(s)'
            if ($result.message -is [string]) {
                $message = [regex]::Replace($result.message, '[^\s]+', {
                    param($token)
                    if ($token.Value.TrimEnd('.', ',', '!', ':') -in $words) { $token.Value } else { '[redacted]' }
                })
                $fields += 'message=' + ($message -replace '\s+', ' ').Trim()
            }
        }
    }
    Write-Output "$Label HTTP=$status $($fields -join ' ')"
}

$credentials = Join-Path $PSScriptRoot 'provider-credentials.ps1'
if ($Check -in 'All','Pan','Bank') {
    & $credentials -Action Load -Product CashfreeSecureId -Run {
        $prefix = 'ETF_PROVIDERS_PROVIDER_SANDBOX_CASHFREE_SECURE_ID_'
        # Published sandbox examples from the installed Secure ID skill.
        if ($Check -in 'All','Pan') {
            Invoke-SandboxCheck 'PAN' $prefix '/verification/pan' '2024-12-01' @{ pan = 'ABCPV1234D' }
        }
        if ($Check -in 'All','Bank') {
            Invoke-SandboxCheck 'Bank' $prefix '/verification/bank-account/sync' '2024-12-01' @{
                bank_account = '026291800001191'; ifsc = 'YESB0000262'; name = 'John Doe'; phone = '9999999999'
            }
        }
    }
}
if ($Check -in 'All','Payouts') {
    & $credentials -Action Load -Product CashfreePayouts -Run {
        # Cashfree Payouts Get Transfer Status V2 documents this sample lookup ID.
        Invoke-SandboxCheck 'Payouts status lookup' 'ETF_PROVIDERS_PROVIDER_SANDBOX_CASHFREE_PAYOUTS_' `
            '/payout/transfers?transfer_id=Sample_test' '2024-01-01' $null
    }
}
