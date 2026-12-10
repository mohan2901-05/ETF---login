[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('Rehearse','Promote','Start','Activate','Cancel','Resolve')][string]$Action,
      [switch]$Rehearsal, [switch]$Handover, [switch]$LegacySource, [switch]$ResumePromotion, [string]$ResumeBackup,
      [guid]$Borrower, [guid]$Payment, [guid]$Application,
      [ValidateSet('succeeded','failed')][string]$Outcome,
      [ValidateSet('operator_cancelled','missed_first_due_date')][string]$Reason = 'operator_cancelled')

$ErrorActionPreference = 'Stop'
if ($Handover -and ($Rehearsal -or $LegacySource -or $Action -in @('Rehearse','Promote'))) {
    throw 'Select the handover target by itself for startup and operator actions.'
}
$root = Split-Path -Parent $PSScriptRoot
$storage = if ($Handover) { '.local-dev/handover' } else { '.local-dev/persistent-dev' }
$private = (Resolve-Path (Join-Path $root $storage)).Path
$data = Join-Path $private 'postgres'
$pg = Join-Path $env:ProgramFiles 'PostgreSQL\18\bin'
$runtime = if ($Handover) { 'etf_qa_handover_runtime' } else { 'borrower_dev_runtime' }
$database = 'etf_borrower_dev'
$clone = 'etf_be08_rehearsal'
$admin = 'borrower_dev_admin'
$port = if ($LegacySource) { 55439 } else { 5432 }
if (!$LegacySource -and $Action -in @('Rehearse','Promote')) {
    throw 'V8-to-V9 upgrade commands belong to the preserved legacy source. The 5432 databases already contain V9.'
}
$credentials = Import-Clixml (Join-Path $private $(if ($Handover) { 'credentials.clixml' } else { 'persistent-dev.clixml' }))
$ownerFiles = if ($Handover) { Get-Content -LiteralPath (Join-Path $private 'classpath.txt') } else { Join-Path $root '.local-dev/qa07a/owner/BOOT-INF' }
$java = Join-Path $env:JAVA_HOME 'bin/java.exe'
$migration = Join-Path $root 'etf-loans-backend/src/main/resources/db/loan-payments-local'
$grantFile = Join-Path $root 'docs/BE-08-V9-runtime-grants-proposed.sql'

function Invoke-Pg($Tool, $Db, $Role, $Secret, $Options, [string]$Sql) {
    $old = $env:PGPASSWORD
    try {
        $env:PGPASSWORD = [Net.NetworkCredential]::new('', $Secret).Password
        $exe = Join-Path $pg "$Tool.exe"
        $common = @('-w','-h','127.0.0.1','-p',$port,'-U',$Role,'-d',$Db)
        if ($Tool -eq 'psql') { $Sql | & $exe @common -XqAt -v ON_ERROR_STOP=1 @Options }
        else { & $exe @common @Options }
        if ($LASTEXITCODE -ne 0) { throw "$Tool failed on $Db (exit $LASTEXITCODE)." }
    } finally { $env:PGPASSWORD = $old }
}

function Admin-Sql($Db, [string]$Sql) {
    Invoke-Pg psql $Db $admin $credentials.admin @() $Sql
}

function Snapshot($Db) {
    Admin-Sql $Db @'
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL TIME ZONE 'UTC';
SELECT format($q$SELECT %L || '|' || count(*) || '|' ||
  md5(coalesce(string_agg(j, '' ORDER BY j COLLATE "C"), ''))
  FROM (SELECT to_jsonb(t)::text j FROM public.%I t %s) rows$q$,
  tablename, tablename, CASE WHEN tablename = 'flyway_schema_history' THEN 'WHERE installed_rank <= 8' ELSE '' END)
FROM pg_tables WHERE schemaname = 'public' AND tablename NOT IN
    ('synthetic_payment_attempts','synthetic_loan_closures','borrower_notifications','account_deletion_requests')
ORDER BY tablename \gexec
COMMIT;
'@
}

function Upgrade($Db) {
    $old = $env:PGPASSWORD
    try {
        $env:PGPASSWORD = [Net.NetworkCredential]::new('', $credentials.admin).Password
        & $java -cp "$ownerFiles/classes;$ownerFiles/lib/*" (Join-Path $PSScriptRoot 'MigrateBe08.java') $Db $migration $grantFile
        if ($LASTEXITCODE -ne 0) { throw "Owner Flyway migration or grant application failed (exit $LASTEXITCODE)." }
    } finally { $env:PGPASSWORD = $old }
}

function Assert-Privileges($Db) {
    $result = Admin-Sql $Db (Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'be08-privileges.sql'))
    if ($result -cne 'true') { throw 'V9 ownership, integrity or privilege check failed.' }
}

function Wait-RuntimeDatabase([string]$Db) {
    $psql = if ($Handover) { (Get-Command psql.exe).Source } else { Join-Path $pg 'psql.exe' }
    $target = "host=127.0.0.1 port=$port dbname=$Db user=$runtime sslmode=disable connect_timeout=4"
    $sql = "select current_database(), current_user, inet_server_addr(), inet_server_port(), pg_is_in_recovery();"
    $oldPassword = $env:PGPASSWORD
    $oldOptions = $env:PGOPTIONS
    $deadline = [DateTime]::UtcNow.AddSeconds(25)
    try {
        $env:PGPASSWORD = [Net.NetworkCredential]::new('', $credentials.runtime).Password
        $env:PGOPTIONS = '-c statement_timeout=4000'
        do {
            $ErrorActionPreference = 'Continue'
            $result = @(& $psql -XwqAt -v ON_ERROR_STOP=1 $target -c $sql 2>&1)
            $exitCode = $LASTEXITCODE
            $ErrorActionPreference = 'Stop'
            if ($exitCode -eq 0) {
                if ($result -ceq "$Db|$runtime|127.0.0.1|$port|f") { return }
                throw 'Runtime query returned an unexpected database, role, listener, or recovery state.'
            }
            $diagnostic = $result -join ' '
            if ($diagnostic -match 'password authentication failed|no password supplied') {
                throw 'PostgreSQL rejected the protected BE-08 runtime credential.'
            }
            if ($exitCode -ne -1073741819 -and $diagnostic -notmatch 'recovery mode|starting up|Connection refused|timeout expired|server closed the connection|forcibly closed') {
                throw "BE-08 runtime connection to port $port failed (psql exit $exitCode)."
            }
            Start-Sleep -Seconds 1
        } while ([DateTime]::UtcNow -lt $deadline)
        throw 'BE-08 authenticated database readiness timed out. See be08-postgres.log.'
    } finally {
        $env:PGPASSWORD = $oldPassword
        $env:PGOPTIONS = $oldOptions
    }
}

function Start-LegacySource {
    $listener = [Net.Sockets.TcpClient]::new()
    try {
        try { $listener.Connect('127.0.0.1', 55439) } catch [Net.Sockets.SocketException] {}
        $listening = $listener.Connected
    } finally { $listener.Dispose() }
    if (!$listening) {
        $pgLog = Join-Path $private 'be08-postgres.log'
        $arguments = @('-D',('"' + $data + '"'),'-l',('"' + $pgLog + '"'),'-w','-t','45',
            '-o','"-h 127.0.0.1 -p 55439 -c io_method=sync -c shared_buffers=32MB"','start')
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            $priorLines = if (Test-Path -LiteralPath $pgLog) { @(Get-Content -LiteralPath $pgLog).Count } else { 0 }
            $launcher = Start-Process "$pg\pg_ctl.exe" -ArgumentList $arguments -WindowStyle Hidden -PassThru
            if (!$launcher.WaitForExit(50000)) {
                throw 'PostgreSQL startup did not finish. See the private BE-08 server log.'
            }
            if ($launcher.ExitCode -eq 0) { break }

            $newLog = if (Test-Path -LiteralPath $pgLog) {
                Get-Content -LiteralPath $pgLog | Select-Object -Skip $priorLines
            }
            $nativeFailure = $launcher.ExitCode -eq -1073741819 -or
                ($newLog -match 'terminated by exception 0xC0000005|CreateProcess\(\) call failed.*error code 5')
            if (!$nativeFailure -or $attempt -eq 3 -or (Test-Path -LiteralPath (Join-Path $data 'postmaster.pid'))) {
                throw "PostgreSQL startup failed (attempt $attempt, pg_ctl exit $($launcher.ExitCode)). See the private BE-08 server log."
            }
            Write-Warning "PostgreSQL hit a Windows native process failure. Retrying the stopped BE-08 cluster (attempt $($attempt + 1) of 3)."
            Start-Sleep -Seconds 1
        }
    }
    $pidFile = @(Get-Content -LiteralPath (Join-Path $data 'postmaster.pid') -TotalCount 4)
    if ($pidFile.Count -ne 4 -or $pidFile[0] -notmatch '^[0-9]+$' -or $pidFile[3] -ne "$port" -or
        $pidFile[1].Replace([char]92, '/') -ine $data.Replace([char]92, '/')) {
        throw 'Unexpected BE-08 postmaster scope.'
    }
    $postmaster = Get-Process -Id ([int]$pidFile[0]) -ErrorAction Stop
    if ($postmaster.Path -ine (Join-Path $pg 'postgres.exe')) { throw "Unexpected PostgreSQL executable on port $port." }
}

$targetDatabase = if ($Handover) { 'etf_qa_handover' } elseif ($Rehearsal) { $clone } else { $database }
if ($Action -eq 'Start' -and !$LegacySource) {
    Wait-RuntimeDatabase $targetDatabase
    return
}
$lock = [IO.File]::Open((Join-Path $private 'be08-db.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
try {
    if ($LegacySource) { Start-LegacySource }
    if ($Action -eq 'Start') {
        Wait-RuntimeDatabase $targetDatabase
        return
    }
    if ($Action -in @('Activate','Cancel','Resolve')) {
        Wait-RuntimeDatabase $targetDatabase
        $target = if ($Handover) { '--be08-handover' } elseif ($Rehearsal) { '--be08-rehearsal' } else { '--be08' }
        if ($Action -eq 'Resolve') {
            if (!$Outcome -or $Borrower -eq [guid]::Empty -or $Payment -eq [guid]::Empty) { throw 'Supply borrower, payment and outcome.' }
            $command = @($target, 'resolve', $Borrower.ToString(), $Payment.ToString(), $Outcome)
        } else {
            if ($Borrower -eq [guid]::Empty -or $Application -eq [guid]::Empty) { throw 'Supply borrower and application.' }
            $command = @($target, $Action.ToLowerInvariant(), $Borrower.ToString(), $Application.ToString())
            if ($Action -eq 'Cancel') { $command += $Reason }
        }
        $old = $env:BE07_OPERATOR_PASSWORD
        $oldPort = $env:BE08_OPERATOR_PORT
        try {
            $env:BE07_OPERATOR_PASSWORD = [Net.NetworkCredential]::new('', $credentials.operator).Password
            $env:BE08_OPERATOR_PORT = "$port"
            & $java -cp "$ownerFiles/classes;$ownerFiles/lib/*" (Join-Path $PSScriptRoot 'OperateBe07.java') @command
            if ($LASTEXITCODE -ne 0) { throw "BE-08 operator command failed (exit $LASTEXITCODE)." }
        } finally {
            $env:BE07_OPERATOR_PASSWORD = $old
            $env:BE08_OPERATOR_PORT = $oldPort
        }
        return
    }
    $scope = Admin-Sql postgres "select current_setting('data_directory'), inet_server_port(), current_user;"
    if ($scope.Replace([char]92, '/') -ine "$data|$port|$admin".Replace([char]92, '/')) {
        throw 'Unexpected persistent PostgreSQL instance.'
    }
    $version = Admin-Sql $database 'select max(version::int) from public.flyway_schema_history where success;'
    if ($Action -eq 'Promote' -and $ResumePromotion) {
        if ($version -cne '9') { throw 'Expected an already-applied V9 for promotion recovery.' }
    } elseif ($version -cne '8') { throw 'Expected the approved V8 baseline.' }
    $before = @(Snapshot $database)
    if ($before.Count -lt 12) { throw 'V8 snapshot is incomplete.' }
    $reviewCopy = Join-Path $root 'docs/BE-08-V9-proposed.sql'
    $migrationPath = Join-Path $migration 'V9__Synthetic_payments_and_account_management.sql'
    $sqlHash = (Get-FileHash -LiteralPath $migrationPath).Hash
    if ($sqlHash -cne (Get-FileHash -LiteralPath $reviewCopy).Hash) { throw 'V9 differs from the approved review copy.' }
    $grantsHash = (Get-FileHash -LiteralPath $grantFile).Hash
    $snapshotEvidence = Join-Path $private 'be08-rehearsal.json'

    if ($Action -eq 'Rehearse') {
        $acl = Get-Acl -LiteralPath $private
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $grantees = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) |
            Where-Object AccessControlType -eq Allow | Select-Object -ExpandProperty IdentityReference -Unique)
        if (!$acl.AreAccessRulesProtected -or $grantees.Count -ne 1 -or $grantees[0].Value -ne $identity) {
            throw 'Private backup directory ACL is unexpected.'
        }
        if ($ResumeBackup) {
            $backup = (Resolve-Path -LiteralPath (Join-Path $private "backups/$ResumeBackup")).Path
            if ((Split-Path -Parent $backup) -ine (Join-Path $private 'backups') -or
                (Split-Path -Leaf $backup) -notmatch '^be08-v8-[a-f0-9]{32}\.dump$') { throw 'Unexpected rehearsal backup path.' }
        } else {
            $backup = Join-Path $private ('backups/be08-v8-' + [guid]::NewGuid().ToString('N') + '.dump')
            Invoke-Pg pg_dump $database $admin $credentials.admin @('-Fc',"--file=$backup") $null
            if ((@(Snapshot $database) -join '|') -cne ($before -join '|')) { throw 'Persistent snapshot changed during backup.' }
            Admin-Sql postgres "create database $clone owner borrower_dev_owner;"
            Invoke-Pg pg_restore $clone $admin $credentials.admin @('--single-transaction','--exit-on-error',$backup) $null
        }
        Admin-Sql postgres "revoke all on database $clone from public; grant connect on database $clone to borrower_dev_runtime, borrower_dev_operator;"
        if ((@(Snapshot $clone) -join '|') -cne ($before -join '|')) { throw 'Restored V8 snapshot differs.' }
        Upgrade $clone
        if ((@(Snapshot $clone) -join '|') -cne ($before -join '|')) { throw 'V9 changed existing records.' }
        Assert-Privileges $clone
        @{ backup=$backup; archiveHash=(Get-FileHash $backup).Hash; sqlHash=$sqlHash; grantsHash=$grantsHash; snapshot=$before } |
            ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $snapshotEvidence
        Write-Output 'Disposable restore and V9 validation passed. Run focused lifecycle checks on the rehearsal database.'
        return
    }
    $evidence = Get-Content -Raw -LiteralPath $snapshotEvidence | ConvertFrom-Json
    if ($evidence.sqlHash -cne $sqlHash -or $evidence.grantsHash -cne $grantsHash -or
        $evidence.archiveHash -cne (Get-FileHash -LiteralPath $evidence.backup).Hash -or
        ($evidence.snapshot -join '|') -cne ($before -join '|')) { throw 'Rehearsal evidence no longer matches V8 and the approved SQL.' }
    $checks = Get-Content -Raw -LiteralPath (Join-Path $private 'be08-lifecycle.json') | ConvertFrom-Json
    if ($checks.sqlHash -cne $sqlHash -or $checks.checks -lt 20) { throw 'Focused rehearsal lifecycle evidence is missing.' }
    Assert-Privileges $clone
    Upgrade $database
    if ((@(Snapshot $database) -join '|') -cne ($before -join '|')) { throw 'Post-migration snapshot differs from V8.' }
    Assert-Privileges $database
    Write-Output 'Persistent V9 validated. Existing records and V1–V8 Flyway history match the backup.'
} finally { $lock.Dispose() }
