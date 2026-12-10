[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Rotate','Resume','Recover','Get','Connect','Health')][string]$Action,
    [ValidateSet('owner','runtime','operator')][string]$Role = 'runtime',
    [switch]$LegacySource, [switch]$Handover
)

$ErrorActionPreference = 'Stop'
if ($Handover -and ($LegacySource -or $Action -notin @('Get','Connect','Health') -or $Role -eq 'owner')) {
    throw 'Handover supports only runtime/operator Get, Connect and Health.'
}
$storage = if ($Handover) { '.local-dev/handover' } else { '.local-dev/persistent-dev' }
$private = (Resolve-Path (Join-Path (Split-Path -Parent $PSScriptRoot) $storage)).Path
$active = Join-Path $private $(if ($Handover) { 'credentials.clixml' } else { 'persistent-dev.clixml' })
$staged = Join-Path $private 'qa08c-credentials-staged.clixml'
$psql = if ($Handover) { (Get-Command psql.exe).Source } else { Join-Path $env:ProgramFiles 'PostgreSQL/18/bin/psql.exe' }
$roles = @{owner='borrower_dev_admin';runtime='borrower_dev_runtime';operator='borrower_dev_operator'}
if ($Handover) { $roles = @{runtime='etf_qa_handover_runtime';operator='etf_qa_handover_operator'} }
$keys = @{owner='admin';runtime='runtime';operator='operator'}
$port = if ($LegacySource) { 55439 } else { 5432 }
$database = if ($Handover) { 'etf_qa_handover' } else { 'etf_borrower_dev' }
$pgTarget = "host=127.0.0.1 port=$port dbname=$database sslmode=disable connect_timeout=4"

function Assert-Private([string]$Path) {
    $acl = Get-Acl -LiteralPath $Path
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $allowed = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) |
        Where-Object AccessControlType -eq Allow | ForEach-Object { $_.IdentityReference.Value } | Select-Object -Unique)
    if ($allowed.Count -ne 1 -or $allowed[0] -ne $identity) { throw 'Credential path ACL is not private.' }
}

function Invoke-Database([string]$Login, [securestring]$Password, [string]$Sql, [switch]$AssumeOwner, [switch]$Write) {
    if ($Sql) {
        $info = [Diagnostics.ProcessStartInfo]::new()
        $info.FileName = $psql
        $info.Arguments = "-XwqAt -v ON_ERROR_STOP=1 `"$pgTarget user=$Login`""
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.EnvironmentVariables['PGPASSWORD'] = [Net.NetworkCredential]::new('', $Password).Password
        $info.EnvironmentVariables['PGOPTIONS'] = if ($AssumeOwner) { '-c role=borrower_dev_owner' } else { '' }
        for ($attempt = 0; $attempt -le 1; $attempt++) {
            $process = [Diagnostics.Process]::Start($info)
            try {
                $stdout = $process.StandardOutput.ReadToEndAsync()
                $stderr = $process.StandardError.ReadToEndAsync()
                try { $process.StandardInput.WriteLine($Sql); $process.StandardInput.Close() }
                catch [IO.IOException] { }
                if (!$process.WaitForExit(15000)) {
                    $process.Kill()
                    throw "Scoped PostgreSQL command timed out for $Login."
                }
                $diagnostic = $stderr.GetAwaiter().GetResult()
                if ($process.ExitCode -eq 0) {
                    return $stdout.GetAwaiter().GetResult().TrimEnd([char]13, [char]10) -split '\r?\n'
                }
                if ($diagnostic -match 'password authentication failed') {
                    throw [Security.Authentication.AuthenticationException]::new("PostgreSQL rejected the credential for $Login.")
                }
                $transient = $process.ExitCode -eq -1073741819 -or
                    $diagnostic -match 'server closed the connection unexpectedly|in recovery mode|Connection refused'
                if ($Write -or !$transient -or $attempt -eq 1) {
                    throw "Scoped PostgreSQL command failed for $Login (exit $($process.ExitCode))."
                }
            } finally { $process.Dispose() }
            Start-Sleep -Milliseconds 1200
        }
    }
    $previous = $env:PGPASSWORD
    $options = $env:PGOPTIONS
    try {
        $env:PGPASSWORD = [Net.NetworkCredential]::new('', $Password).Password
        $env:PGOPTIONS = if ($AssumeOwner) { '-c role=borrower_dev_owner' } else { $null }
        & $psql -Xw "$pgTarget user=$Login"
        if ($LASTEXITCODE -ne 0) { throw "Interactive PostgreSQL connection failed for $Login." }
    } finally {
        $env:PGPASSWORD = $previous
        $env:PGOPTIONS = $options
    }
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

function Password-Statements($Config) {
    foreach ($name in 'owner','runtime','operator') {
        $secret = [Net.NetworkCredential]::new('', $Config[$keys[$name]]).Password
        if ($secret -notmatch '^[A-Za-z0-9+/]{64}$') { throw 'Unexpected staged credential format.' }
        "ALTER ROLE $($roles[$name]) PASSWORD '$secret';"
    }
}

function Assert-Healthy([securestring]$Password) {
    $expected = (Join-Path $private 'postgres').Replace([char]92, '/')
    $health = Invoke-Database $roles.owner $Password @'
SELECT replace(current_setting('data_directory'), chr(92), '/'),
       current_database(), inet_server_addr(), inet_server_port(), pg_is_in_recovery(),
       (SELECT max(version::int) FROM public.flyway_schema_history WHERE success);
SELECT pg_sleep(3);
SELECT pg_is_in_recovery(), current_setting('io_method'), current_setting('shared_buffers'),
       current_setting('shared_preload_libraries');
'@
    if ($health[0] -ine "$expected|etf_borrower_dev|127.0.0.1|55439|f|9" -or $health[-1] -cne 'f|sync|32MB|') {
        throw 'Unexpected database scope, recovery state, runtime settings or preload configuration.'
    }
    $integrity = Invoke-Database $roles.owner $Password (Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'be08-privileges.sql'))
    if ($integrity -cne 'true') { throw 'V9 privilege or integrity validation failed.' }
}

function Role-State([securestring]$Password) {
    Invoke-Database $roles.owner $Password @'
SELECT rolname, rolcanlogin, rolsuper, rolcreatedb, rolcreaterole, rolinherit,
       rolreplication, rolbypassrls
FROM pg_roles
WHERE rolname IN ('borrower_dev_admin','borrower_dev_owner','borrower_dev_runtime','borrower_dev_operator')
ORDER BY rolname;
'@
}

function Assert-RoleAccess($Config) {
    $owner = Invoke-Database $roles.owner $Config.admin "select session_user, current_user;" -AssumeOwner
    $runtime = Invoke-Database $roles.runtime $Config.runtime @'
SELECT current_user, has_function_privilege(current_user, 'public.be08_start_payment(uuid,uuid,smallint,uuid,text)', 'EXECUTE');
'@
    $operator = Invoke-Database $roles.operator $Config.operator @'
SELECT current_user,
       has_function_privilege(current_user, 'public.be08_resolve_payment(uuid,uuid,text)', 'EXECUTE'),
       has_table_privilege(current_user, 'public.synthetic_loans', 'INSERT');
'@
    if ($owner -cne 'borrower_dev_admin|borrower_dev_owner' -or $runtime -cne 'borrower_dev_runtime|t' -or
        $operator -cne 'borrower_dev_operator|t|t') { throw 'Role authentication or scoped privileges failed.' }
}

function Recover-Offline($Config) {
    $data = Join-Path $private 'postgres'
    $version = Get-Content -LiteralPath (Join-Path $data 'PG_VERSION') -Raw
    if ($version.Trim() -ne '18') { throw 'Unexpected PostgreSQL data version.' }
    $pidPath = Join-Path $data 'postmaster.pid'
    if (Test-Path -LiteralPath $pidPath) {
        $postmaster = @(Get-Content -LiteralPath $pidPath -TotalCount 4)
        if ($postmaster.Count -ne 4 -or $postmaster[1].Replace([char]92, '/') -ine $data.Replace([char]92, '/') -or
            $postmaster[3] -ne '55439') { throw 'Unexpected PostgreSQL postmaster scope.' }
        & (Join-Path (Split-Path -Parent $psql) 'pg_ctl.exe') -D $data -m fast -t 15 -w stop
        if ($LASTEXITCODE -ne 0 -or (Test-Path -LiteralPath $pidPath)) { throw 'PostgreSQL did not shut down cleanly.' }
    }
    $changes = @(Password-Statements $Config)
    $guard = @'
DO $$ BEGIN IF current_database() <> 'etf_borrower_dev'
OR EXISTS(SELECT FROM pg_roles WHERE rolname = 'borrower_dev_owner' AND rolcanlogin)
OR (SELECT max(version::int) FROM public.flyway_schema_history WHERE success) <> 9
THEN RAISE EXCEPTION 'Unexpected credential recovery scope'; END IF; END $$;
'@
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = Join-Path (Split-Path -Parent $psql) 'postgres.exe'
    $info.Arguments = "--single -D `"$data`" -c log_statement=none -c log_min_messages=panic -c log_min_error_statement=panic -c logging_collector=off -c track_activities=off -c password_encryption=scram-sha-256 etf_borrower_dev"
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($info)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        $process.StandardInput.WriteLine("BEGIN; $($guard -replace '\r?\n',' ') $($changes -join ' ') SELECT 'QA08C_CREDENTIALS_WRITTEN'; COMMIT;")
        $process.StandardInput.Close()
        if (!$process.WaitForExit(20000)) { throw 'Single-user PostgreSQL did not finish. Check the cluster before resuming.' }
        $stderr.GetAwaiter().GetResult() | Out-Null
        if ($process.ExitCode -ne 0 -or $stdout.GetAwaiter().GetResult() -notmatch 'QA08C_CREDENTIALS_WRITTEN') {
            throw 'Single-user password recovery did not complete. Staged credentials were retained.'
        }
    } finally { $process.Dispose() }
    Write-Output 'Single-user password recovery completed. Start the existing cluster and use Resume to verify and publish the protected configuration.'
}

Assert-Private $private
Assert-Private $active
$old = Import-Clixml -LiteralPath $active
if (!$LegacySource) {
    if ($Action -eq 'Health') {
        foreach ($name in 'runtime','operator') {
            $actual = Invoke-Database $roles[$name] $old[$keys[$name]] @'
SELECT current_user, current_database(), inet_server_addr(), inet_server_port(), pg_is_in_recovery();
'@
            if ($actual -cne "$($roles[$name])|$database|127.0.0.1|5432|f") {
                throw 'Unexpected consolidated database or runtime/operator identity.'
            }
        }
        Write-Output "Runtime and operator authentication passed for $database."
        return
    }
    if ($Action -notin @('Get','Connect') -or $Role -eq 'owner') {
        throw 'Consolidated database ownership and credential rotation are administered on the PostgreSQL 5432 service.'
    }
}
if ($Action -eq 'Get') { return [PSCredential]::new($roles[$Role], $old[$keys[$Role]]) }
if ($Action -eq 'Connect') {
    Invoke-Database $roles[$Role] $old[$keys[$Role]] -AssumeOwner:($Role -eq 'owner')
    return
}
if ($Action -eq 'Health') {
    Assert-Healthy $old.admin
    Assert-RoleAccess $old
    Write-Output 'Persistent V9 integrity, runtime/operator authentication, and owner assumption passed.'
    return
}

$lock = [IO.File]::Open((Join-Path $private 'be08-db.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
try {
    $old = Import-Clixml -LiteralPath $active
    if ($Action -eq 'Rotate') {
        if (Test-Path -LiteralPath $staged) { throw 'Protected rotation stage exists. Use Resume.' }
        Assert-Healthy $old.admin
        $baseline = @(Role-State $old.admin)
        if ($baseline.Count -ne 4 -or !($baseline -match '^borrower_dev_owner\|f\|f\|')) {
            throw 'Expected the existing non-login, non-superuser ownership role.'
        }
        @{
            admin=(New-Secret); runtime=(New-Secret); operator=(New-Secret); otpKey=$old.otpKey
            roleState=$baseline
        } | Export-Clixml -LiteralPath $staged
    }
    Assert-Private $staged
    $next = Import-Clixml -LiteralPath $staged
    if ($Action -eq 'Recover') {
        Recover-Offline $next
        return
    }
    $newLoginActive = $false
    if ($Action -eq 'Resume') {
        try {
            $newLoginActive = (Invoke-Database $roles.owner $next.admin 'select current_user;') -ceq $roles.owner
        } catch [Security.Authentication.AuthenticationException] {
            # Recheck via the current protected credential before any write.
            Assert-Healthy $old.admin
        }
    }
    if (!$newLoginActive) {
        if ((@(Role-State $old.admin) -join ';') -cne ($next.roleState -join ';')) { throw 'Role attributes changed during rotation.' }
        $commands = @(Password-Statements $next)
        $sql = @'
BEGIN;
SET LOCAL log_statement = 'none';
SET LOCAL log_duration = off;
SET LOCAL log_min_duration_statement = -1;
SET LOCAL log_min_duration_sample = -1;
SET LOCAL log_min_error_statement = 'panic';
SET LOCAL log_transaction_sample_rate = 0;
SET LOCAL track_activities = off;
SET LOCAL password_encryption = 'scram-sha-256';
'@ + [Environment]::NewLine + ($commands -join [Environment]::NewLine) + [Environment]::NewLine + 'COMMIT;'
        Invoke-Database $roles.owner $old.admin $sql -Write | Out-Null
    }
    Assert-RoleAccess $next
    if ((@(Role-State $next.admin) -join ';') -cne ($next.roleState -join ';')) { throw 'Post-rotation role attributes differ.' }
    [IO.File]::Replace($staged, $active, [NullString]::Value)
    Write-Output 'Protected credentials rotated. Owner remains NOLOGIN and is assumed by the authenticated admin.'
} finally { $lock.Dispose() }
