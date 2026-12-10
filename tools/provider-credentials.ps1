#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Setup','Check','Load')][string]$Action,
    [Parameter(Mandatory)][ValidateSet('Twilio','CashfreeSecureId','CashfreePayments','CashfreePayouts','FirebaseAdmin','FirebasePushKeys')][string]$Product,
    [string]$ServiceAccountFile,
    [scriptblock]$Run
)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Use Windows PowerShell (powershell.exe) for DPAPI setup.' }
if ($Action -eq 'Load' -and ($Product -eq 'CashfreePayments' -or !$Run)) {
    throw 'Load requires a supported product and a command supplied with -Run.'
}
if ($ServiceAccountFile -and ($Product -ne 'FirebaseAdmin' -or $Action -ne 'Setup')) {
    throw 'ServiceAccountFile is only used for FirebaseAdmin Setup.'
}

$fields = switch ($Product) {
    'Twilio' { 'account-sid'; 'api-key-sid'; 'api-key-secret'; 'verify-service-sid'; 'trial-recipient' }
    'FirebaseAdmin' { 'service-account-json' }
    'FirebasePushKeys' { 'encryption-key'; 'fingerprint-key' }
    default { 'client-id'; 'client-secret' }
}
$productNames = @{Twilio='twilio'; CashfreeSecureId='cashfree-secure-id'; CashfreePayments='cashfree-payments'; CashfreePayouts='cashfree-payouts'; FirebaseAdmin='firebase-admin'; FirebasePushKeys='firebase-push-keys'}
$local = Join-Path (Split-Path -Parent $PSScriptRoot) '.local-dev'
$vault = Join-Path $local 'provider-sandbox'
$destination = Join-Path $vault ($productNames[$Product] + '.clixml')
$identity = [Security.Principal.WindowsIdentity]::GetCurrent().User

function Assert-RegularPath([string]$Path) {
    if ((Get-Item -Force -LiteralPath $Path).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Credential paths must be ordinary local files and directories.'
    }
}

function Assert-Private([string]$Path) {
    Assert-RegularPath $Path
    $acl = Get-Acl -LiteralPath $Path
    $allowed = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) |
        Where-Object AccessControlType -eq Allow | ForEach-Object { $_.IdentityReference.Value } | Select-Object -Unique)
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -ne $identity.Value -or
        $allowed.Count -ne 1 -or $allowed[0] -ne $identity.Value) {
        throw 'Credential path ACL is not private.'
    }
}

function Assert-Fields {
    if ($values -isnot [hashtable] -or $values.Count -ne $fields.Count) { throw 'Unexpected credential fields.' }
    foreach ($field in $fields) {
        if ($values[$field] -isnot [securestring] -or $values[$field].Length -eq 0) {
            throw 'Missing or unreadable credential field.'
        }
    }
    if ($Product -eq 'FirebaseAdmin') {
        $account = [Net.NetworkCredential]::new('', $values['service-account-json']).Password | ConvertFrom-Json
        if ($account.type -cne 'service_account' -or $account.project_id -cne 'etf-loans-qa' -or
            $account.token_uri -cne 'https://oauth2.googleapis.com/token' -or
            !$account.private_key -or !$account.client_email) {
            throw 'Expected a Firebase QA service account with the Google OAuth token endpoint.'
        }
    }
    if ($Product -eq 'Twilio') {
        $patterns = @{
            'account-sid'='^AC[0-9a-fA-F]{32}$'; 'api-key-sid'='^SK[0-9a-fA-F]{32}$'
            'api-key-secret'='^[!-~]{1,512}$'; 'verify-service-sid'='^VA[0-9a-fA-F]{32}$'
            'trial-recipient'='^\+91[6-9][0-9]{9}$'
        }
        foreach ($field in $fields) {
            if ([Net.NetworkCredential]::new('', $values[$field]).Password -cnotmatch $patterns[$field]) {
                throw "$field has an invalid format."
            }
        }
    }
}

$staged = $null
$values = $null
$previous = @{}
$running = $false
try {
    if ($Action -eq 'Setup' -and !(Test-Path -LiteralPath $local)) {
        New-Item -ItemType Directory -Path $local | Out-Null
    }
    Assert-RegularPath $local
    if ($Action -eq 'Setup' -and !(Test-Path -LiteralPath $vault)) {
        $acl = [Security.AccessControl.DirectorySecurity]::new()
        $acl.SetOwner($identity)
        $acl.SetAccessRuleProtection($true, $false)
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($identity, 'FullControl',
            'ContainerInherit,ObjectInherit', 'None', 'Allow'))
        [IO.Directory]::CreateDirectory($vault, $acl) | Out-Null
    }
    Assert-Private $vault

    if ($Action -in 'Check','Load') {
        Assert-Private $destination
        $values = Import-Clixml -LiteralPath $destination
        Assert-Fields
        if ($Action -eq 'Check') {
            Write-Output "$Product sandbox credential file is readable by this Windows account."
        } else {
            if ($Product -eq 'FirebasePushKeys') {
                $prefix = 'ETF_FIREBASE_PUSH_'
                $variables = @{}
            } elseif ($Product -eq 'FirebaseAdmin') {
                $prefix = 'ETF_FIREBASE_'
                $variables = @{}
            } else {
                $prefix = 'ETF_PROVIDERS_PROVIDER_SANDBOX_' + $productNames[$Product].Replace('-', '_').ToUpperInvariant() + '_'
                $variables = @{ ETF_PROVIDERS_MODE = 'provider-sandbox' }
            }
            if ($Product -ne 'FirebasePushKeys') { $variables[$prefix + 'ENABLED'] = 'true' }
            if ($Product -eq 'Twilio') { $variables['ETF_OTP_MOCK_ENABLED'] = 'false' }
            foreach ($field in $fields) {
                $name = $prefix + $field.Replace('-', '_').ToUpperInvariant()
                $variables[$name] = [Net.NetworkCredential]::new('', $values[$field]).Password
            }
            foreach ($name in $variables.Keys) {
                $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
                [Environment]::SetEnvironmentVariable($name, $variables[$name], 'Process')
            }
            $variables.Clear()
            $running = $true
            & $Run
        }
        return
    }

    $values = @{}
    if ($Product -eq 'FirebasePushKeys') {
        if (Test-Path -LiteralPath $destination) {
            throw 'Push keys already exist. Their replacement requires an explicit key rotation.'
        }
        $random = [Security.Cryptography.RandomNumberGenerator]::Create()
        $bytes = [byte[]]::new(32)
        try {
            foreach ($field in $fields) {
                $random.GetBytes($bytes)
                $values[$field] = ConvertTo-SecureString ([Convert]::ToBase64String($bytes)) -AsPlainText -Force
            }
        } finally {
            [Array]::Clear($bytes, 0, $bytes.Length)
            $random.Dispose()
        }
    } elseif ($Product -eq 'FirebaseAdmin') {
        if (!$ServiceAccountFile) { throw 'Supply the downloaded Firebase service account with -ServiceAccountFile.' }
        Assert-RegularPath $ServiceAccountFile
        $values['service-account-json'] = ConvertTo-SecureString ([IO.File]::ReadAllText(
            (Resolve-Path -LiteralPath $ServiceAccountFile).ProviderPath)) -AsPlainText -Force
    } else {
        foreach ($field in $fields) {
            $values[$field] = Read-Host "$Product sandbox $field" -AsSecureString
            if ($values[$field].Length -eq 0) { throw 'Empty credential field.' }
        }
    }
    Assert-Fields
    $staged = Join-Path $vault ([Guid]::NewGuid().ToString() + '.clixml')
    $values | Export-Clixml -LiteralPath $staged
    Assert-Private $staged
    if ($Product -ne 'FirebasePushKeys' -and (Test-Path -LiteralPath $destination)) {
        Assert-Private $destination
        [IO.File]::Replace($staged, $destination, [NullString]::Value)
    } else {
        [IO.File]::Move($staged, $destination)
    }
    $staged = $null
    Write-Output "$Product sandbox credentials saved with Windows DPAPI."
} catch {
    if ($running) { throw }
    throw "$Product $Action failed. Check the input and the private local credential directory."
} finally {
    foreach ($name in $previous.Keys) {
        [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
    }
    if ($values -is [hashtable]) {
        foreach ($value in $values.Values) {
            if ($value -is [securestring]) { $value.Dispose() }
        }
    }
    if ($null -ne $staged -and (Test-Path -LiteralPath $staged)) {
        Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
    }
}
