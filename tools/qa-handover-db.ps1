[CmdletBinding()]
param([ValidatePattern('^[A-Za-z_][A-Za-z0-9_]*$')][string]$AdminUser = 'postgres',
      [switch]$PromptForPassword, [switch]$Offline)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path $root '.local-dev/handover'
$credentialPath = Join-Path $work 'credentials.clixml'
$psql = (Get-Command psql.exe).Source
$java = Join-Path $env:JAVA_HOME 'bin/java.exe'
$backend = Join-Path $root 'etf-loans-backend'
$jar = Join-Path $backend 'target/etf-loans-backend-1.0.0.jar'
$database = 'etf_qa_handover'

function Assert-Private([string]$Path) {
    $acl = Get-Acl -LiteralPath $Path
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $allowed = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) |
        Where-Object AccessControlType -eq Allow | ForEach-Object { $_.IdentityReference.Value } | Select-Object -Unique)
    if ($allowed.Count -ne 1 -or $allowed[0] -ne $sid.Value) { throw 'Handover credential path ACL is not private.' }
}

function Invoke-Admin([string]$Db, [string]$Sql) {
    $target = "host=127.0.0.1 port=5432 dbname=$Db user=$AdminUser sslmode=disable connect_timeout=4"
    $result = $Sql | & $psql -XwqAt -v ON_ERROR_STOP=1 $target
    if ($LASTEXITCODE -ne 0) { throw "PostgreSQL administration failed for $Db (psql exit $LASTEXITCODE)." }
    $result
}

function New-Secret {
    $random = [Security.Cryptography.RandomNumberGenerator]::Create()
    $bytes = [byte[]]::new(48)
    try {
        $random.GetBytes($bytes)
        ConvertTo-SecureString ([Convert]::ToBase64String($bytes)) -AsPlainText -Force
    } finally {
        $random.Dispose()
        [Array]::Clear($bytes, 0, $bytes.Length)
    }
}

function Get-ScramVerifier([securestring]$Secret) {
    $password = [Net.NetworkCredential]::new('', $Secret).Password
    $derive = [Security.Cryptography.Rfc2898DeriveBytes]::new(
        $password, 16, 4096, [Security.Cryptography.HashAlgorithmName]::SHA256)
    $mac = $null
    $sha = $null
    try {
        $mac = [Security.Cryptography.HMACSHA256]::new($derive.GetBytes(32))
        $sha = [Security.Cryptography.SHA256]::Create()
        $stored = $sha.ComputeHash($mac.ComputeHash([Text.Encoding]::ASCII.GetBytes('Client Key')))
        $server = $mac.ComputeHash([Text.Encoding]::ASCII.GetBytes('Server Key'))
        'SCRAM-SHA-256$4096:{0}${1}:{2}' -f [Convert]::ToBase64String($derive.Salt),
            [Convert]::ToBase64String($stored), [Convert]::ToBase64String($server)
    } finally {
        $derive.Dispose()
        if ($mac) { $mac.Dispose() }
        if ($sha) { $sha.Dispose() }
    }
}

if (!(Test-Path -LiteralPath $work)) {
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $acl = Get-Acl -LiteralPath $work
    $acl.SetAccessRuleProtection($true, $false)
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl.SetAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
        $sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
    Set-Acl -LiteralPath $work -AclObject $acl
}
Assert-Private $work
$lock = [IO.File]::Open((Join-Path $work 'setup.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
$previous = $env:PGPASSWORD
$previousOptions = $env:PGOPTIONS
try {
    if ($PromptForPassword) {
        $adminPassword = Read-Host "Local PostgreSQL password for $AdminUser" -AsSecureString
        $env:PGPASSWORD = [Net.NetworkCredential]::new('', $adminPassword).Password
    }
    $env:PGOPTIONS = $null
    $authorized = Invoke-Admin postgres @'
SELECT rolsuper AND inet_server_addr() = '127.0.0.1'::inet
       AND inet_server_port() = 5432 AND NOT pg_is_in_recovery()
FROM pg_roles WHERE rolname = current_user;
'@
    if ($authorized -cne 't') { throw 'Use a local PostgreSQL superuser on port 5432.' }

    if (!(Test-Path -LiteralPath $credentialPath)) {
        $collision = Invoke-Admin postgres @'
SELECT EXISTS (SELECT FROM pg_database WHERE datname = 'etf_qa_handover')
    OR EXISTS (SELECT FROM pg_roles WHERE rolname IN ('etf_qa_handover_owner',
        'etf_qa_handover_admin', 'etf_qa_handover_runtime', 'etf_qa_handover_operator'));
'@
        if ($collision -cne 'f') { throw 'Handover names are already in use. Restore the protected credentials for this checkout or ask the local DBA to review the target.' }
        @{admin=(New-Secret); runtime=(New-Secret); operator=(New-Secret); otpKey=(New-Secret)} |
            Export-Clixml -LiteralPath $credentialPath
    }
    Assert-Private $credentialPath
    $credentials = Import-Clixml -LiteralPath $credentialPath
    $initialize = @'
BEGIN;
SELECT pg_advisory_xact_lock(hashtextextended('etf-qa-handover-bootstrap', 0));
SET LOCAL log_statement = 'none';
SET LOCAL log_duration = off;
SET LOCAL log_min_error_statement = 'panic';
SET LOCAL log_min_duration_statement = -1;
SET LOCAL log_min_duration_sample = -1;
SET LOCAL log_transaction_sample_rate = 0;
SET LOCAL track_activities = off;
SELECT 'CREATE ROLE etf_qa_handover_owner NOLOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'etf_qa_handover_owner') \gexec
'@
    foreach ($role in 'admin','runtime','operator') {
        $verifier = Get-ScramVerifier $credentials[$role]
        $name = "etf_qa_handover_$role"
        $initialize += @"

SELECT 'CREATE ROLE $name LOGIN NOINHERIT PASSWORD ''$verifier'''
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$name') \gexec
"@
    }
    $initialize += @'

GRANT etf_qa_handover_owner TO etf_qa_handover_admin WITH INHERIT FALSE, SET TRUE;
COMMIT;
SELECT 'CREATE DATABASE etf_qa_handover OWNER etf_qa_handover_owner TEMPLATE template0'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'etf_qa_handover') \gexec
GRANT CONNECT ON DATABASE etf_qa_handover TO etf_qa_handover_admin;
'@
    Invoke-Admin postgres $initialize | Out-Null
    $env:PGPASSWORD = $previous

    Push-Location $backend
    try {
        $maven = @('-q','-DskipTests','package')
        if ($Offline) { $maven = @('-o') + $maven }
        cmd.exe /d /c mvn @maven
        if ($LASTEXITCODE -ne 0) { throw 'Handover Maven package failed.' }
    } finally { Pop-Location }

    $hash = (Get-FileHash -LiteralPath $jar).Hash
    $extracted = Join-Path $work $hash
    if (!(Test-Path -LiteralPath (Join-Path $extracted '.extracted'))) {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($jar)
        try {
            foreach ($entry in $archive.Entries) {
                if (!$entry.Name -or $entry.FullName -cnotmatch '^BOOT-INF/(classes|lib)/') { continue }
                $destination = [IO.Path]::GetFullPath((Join-Path $extracted $entry.FullName))
                if (!$destination.StartsWith($extracted + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
                    throw 'Unexpected path in the backend JAR.'
                }
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destination, $true)
            }
        } finally { $archive.Dispose() }
        New-Item -ItemType File -Path (Join-Path $extracted '.extracted') | Out-Null
    }
    $classpath = Join-Path $extracted 'BOOT-INF'
    $env:PGPASSWORD = [Net.NetworkCredential]::new('', $credentials.admin).Password
    & $java -cp "$classpath/classes;$classpath/lib/*" (Join-Path $PSScriptRoot 'MigrateBe08.java') --handover $root
    if ($LASTEXITCODE -ne 0) { throw 'Handover Flyway migration or privilege validation failed.' }
    Set-Content -LiteralPath (Join-Path $work 'classpath.txt') -Encoding UTF8 -Value $classpath
    Write-Output "Handover database $database at 127.0.0.1:5432 is ready at V9."
} finally {
    $env:PGPASSWORD = $previous
    $env:PGOPTIONS = $previousOptions
    $lock.Dispose()
}
