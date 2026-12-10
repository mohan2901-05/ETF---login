[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Initialize', 'Verify', 'Report', 'Build', 'SetGitHubSecrets')]
    [string]$Action
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$private = Join-Path $env:LOCALAPPDATA 'ETF-Loans-Android-QA'
$keystore = Join-Path $private 'borrower-qa.p12'
$protectedPassword = Join-Path $private 'signing-password.clixml'
$pin = Join-Path $root 'etf-loans-flutter/android/qa-signing.sha256'
$alias = 'etf-loans-qa'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent().User

function Assert-Private([string]$Path) {
    if ((Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'QA signing paths cannot be reparse points.'
    }
    $acl = Get-Acl -LiteralPath $Path
    $allowed = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) |
        Where-Object AccessControlType -eq Allow |
        ForEach-Object { $_.IdentityReference.Value } | Select-Object -Unique)
    if ($allowed.Count -ne 1 -or $allowed[0] -ne $identity.Value) {
        throw 'QA signing material must be accessible only to the current Windows user.'
    }
}

if (!(Test-Path -LiteralPath $private)) {
    if ($Action -ne 'Initialize' -or (Test-Path -LiteralPath $pin)) {
        throw 'Restore the existing QA signing key and password from protected storage.'
    }
    $acl = [Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    $rule = [Security.AccessControl.FileSystemAccessRule]::new(
        $identity, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
    $acl.AddAccessRule($rule)
    [IO.Directory]::CreateDirectory($private, $acl) | Out-Null
}
Assert-Private $private

$lock = [IO.File]::Open((Join-Path $private 'signing.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
try {
    if (!(Test-Path -LiteralPath $protectedPassword)) {
        if ($Action -ne 'Initialize' -or (Test-Path -LiteralPath $pin) -or (Test-Path -LiteralPath $keystore)) {
            throw 'Restore the original QA signing password.'
        }
        $bytes = [byte[]]::new(48)
        $random = [Security.Cryptography.RandomNumberGenerator]::Create()
        try {
            $random.GetBytes($bytes)
            ConvertTo-SecureString ([Convert]::ToBase64String($bytes)) -AsPlainText -Force |
                Export-Clixml -LiteralPath $protectedPassword
        } finally {
            $random.Dispose()
            [Array]::Clear($bytes, 0, $bytes.Length)
        }
    }
    Assert-Private $protectedPassword
    $secret = Import-Clixml -LiteralPath $protectedPassword
    $previous = @{
        ETF_QA_STORE_PASSWORD = $env:ETF_QA_STORE_PASSWORD
        ETF_QA_KEYSTORE = $env:ETF_QA_KEYSTORE
        ETF_QA_SIGNING = $env:ETF_QA_SIGNING
        ORG_GRADLE_PROJECT_etfArm64Only = $env:ORG_GRADLE_PROJECT_etfArm64Only
    }
    $env:ETF_QA_STORE_PASSWORD = [Net.NetworkCredential]::new('', $secret).Password
    try {
        if (!(Test-Path -LiteralPath $keystore)) {
            if ($Action -ne 'Initialize' -or (Test-Path -LiteralPath $pin)) {
                throw 'Restore the original QA signing keystore.'
            }
            $generate = @('-genkeypair', '-storetype', 'PKCS12', '-keystore', $keystore, '-alias', $alias,
                '-storepass:env', 'ETF_QA_STORE_PASSWORD', '-keyalg', 'RSA', '-keysize', '3072',
                '-validity', '10950', '-dname', 'CN=ETF Loans Android QA,O=ETF Loans,C=IN')
            & keytool.exe @generate
            if ($LASTEXITCODE -ne 0) { throw 'QA key generation failed.' }
        }
        Assert-Private $keystore
        $entry = & keytool.exe '-J-Duser.language=en' -list -v -storetype PKCS12 -keystore $keystore -alias $alias -storepass:env ETF_QA_STORE_PASSWORD
        if ($LASTEXITCODE -ne 0 -or !($entry -cmatch '^Entry type: PrivateKeyEntry$')) {
            throw 'QA signing private key entry could not be verified.'
        }
        $certificate = @($entry | Select-String '^\s*SHA256:\s*([A-F0-9:]+)$')
        if ($certificate.Count -ne 1) { throw 'Could not read exactly one QA certificate fingerprint.' }
        $fingerprint = $certificate[0].Matches[0].Groups[1].Value.Replace(':', '').ToLowerInvariant()
        if ($fingerprint -cnotmatch '^[0-9a-f]{64}$') { throw 'Invalid QA certificate fingerprint.' }
        if (Test-Path -LiteralPath $pin) {
            if ((Get-Content -Raw -LiteralPath $pin).Trim() -cne $fingerprint) {
                throw 'Local key does not match the repository QA certificate.'
            }
        } elseif ($Action -ne 'Initialize') {
            throw 'The repository QA certificate fingerprint is missing.'
        }
        Write-Output "QA certificate SHA-256: $fingerprint"

        if ($Action -eq 'SetGitHubSecrets') {
            $repo = 'mohan2901-05/ETF---login'
            $environmentId = & gh.exe api "repos/$repo/environments/android-qa" --jq .id
            if ($LASTEXITCODE -ne 0 -or !$environmentId) { throw 'Create the android-qa environment first.' }
            $encoded = [Convert]::ToBase64String([IO.File]::ReadAllBytes($keystore))
            @("ETF_QA_STORE_PASSWORD=$env:ETF_QA_STORE_PASSWORD", "ETF_QA_KEYSTORE_BASE64=$encoded") |
                & gh.exe secret set --env-file - --env android-qa --repo $repo
            if ($LASTEXITCODE -ne 0) { throw 'GitHub rejected the QA signing secrets.' }
        }
        if ($Action -in 'Report', 'Build') {
            $env:ETF_QA_KEYSTORE = $keystore
            $env:ETF_QA_SIGNING = 'true'
            $env:ORG_GRADLE_PROJECT_etfArm64Only = 'true'
            Push-Location (Join-Path $root 'etf-loans-flutter')
            try {
                if ($Action -eq 'Report') {
                    cmd /c android\gradlew.bat -p android --offline --no-daemon :app:signingReport
                } else {
                    cmd /c flutter build apk --debug --no-pub --target-platform=android-arm64 --dart-define-from-file=tool/qa_android_defines.json
                }
                if ($LASTEXITCODE -ne 0) { throw "Android QA signing $Action failed." }
            } finally { Pop-Location }
        }
    } finally {
        foreach ($name in $previous.Keys) {
            [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
        }
    }
} finally { $lock.Dispose() }
