[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Setup', 'Start', 'Verify', 'Stop', 'Activate', 'Cancel')][string]$Action,
    [ValidateSet('pass')][string]$VerificationScenario = 'pass',
    [switch]$Servicing,
    [guid]$Borrower,
    [guid]$Application,
    [ValidateSet('operator_cancelled', 'missed_first_due_date')][string]$Reason = 'operator_cancelled'
)

$ErrorActionPreference = 'Stop'
if ($Action -in @('Activate', 'Cancel') -and
    (!$Servicing -or $Borrower -eq [guid]::Empty -or $Application -eq [guid]::Empty)) {
    throw 'Use -Servicing with the borrower and application UUIDs.'
}
$version = if ($Servicing) { '07' } else { '06' }
$work = Join-Path $PSScriptRoot ".local-dev\qa${version}a"
$data = Join-Path $work 'postgres'
$pg = Join-Path $env:ProgramFiles 'PostgreSQL\18\bin'
$dbPort = if ($Servicing) { 55438 } else { 55437 }
$webPort = if ($Servicing) { 7368 } else { 7367 }
$apiPort = if ($Servicing) { 8088 } else { 8087 }
$web = "http://127.0.0.1:$webPort"
$api = "http://127.0.0.1:$apiPort"
$database = "etf_be$version"
$ownerRole = "be${version}_owner"
$runtimeRole = "be${version}_runtime"
$credentialPath = Join-Path $work 'acceptance.clixml'
New-Item -ItemType Directory -Force -Path $work | Out-Null

function Get-QaProcess([string]$Name) {
    $record = Join-Path $work "$Name.json"
    if (!(Test-Path -LiteralPath $record)) { return }
    $state = Get-Content -Raw -LiteralPath $record | ConvertFrom-Json
    $process = Get-Process -Id $state.pid -ErrorAction SilentlyContinue
    if ($process -and $process.StartTime.ToUniversalTime().Ticks.ToString() -ceq $state.started) {
        if ($process.Path -ine $state.executable) { throw "Unexpected executable for QA-06A $Name." }
        return $process
    }
    Remove-Item -LiteralPath $record
}

function Start-QaProcess([string]$Name, [int]$Port, [string]$Executable, [string[]]$Arguments) {
    $socket = [Net.Sockets.TcpClient]::new()
    try { try { $socket.Connect('127.0.0.1', $Port) } catch {} ; $occupied = $socket.Connected }
    finally { $socket.Dispose() }
    if ($occupied) { throw "QA-06A port $Port is already occupied." }
    $process = Start-Process -FilePath $Executable -ArgumentList $Arguments -WorkingDirectory $PSScriptRoot `
        -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $work "$Name.out.log") `
        -RedirectStandardError (Join-Path $work "$Name.err.log")
    @{pid=$process.Id; started=$process.StartTime.ToUniversalTime().Ticks.ToString(); executable=$process.Path} |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $work "$Name.json")
    $process
}

function Wait-QaProcess($Process, [scriptblock]$Probe) {
    $deadline = (Get-Date).AddSeconds(45)
    do {
        if ($Process.HasExited) { throw "QA-06A process $($Process.Id) exited. See $work logs." }
        if (& $Probe) { return }
        Start-Sleep -Milliseconds 350
    } while ((Get-Date) -lt $deadline)
    throw "QA-06A startup timed out. See $work logs."
}

function Invoke-QaEnvironment([hashtable]$Variables, [scriptblock]$Command) {
    $before = @{}
    try {
        foreach ($name in $Variables.Keys) {
            $before[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
            [Environment]::SetEnvironmentVariable($name, $Variables[$name], 'Process')
        }
        & $Command
    } finally {
        foreach ($name in $before.Keys) { [Environment]::SetEnvironmentVariable($name, $before[$name], 'Process') }
    }
}

function Get-Plain($Value) { [Net.NetworkCredential]::new('', $Value).Password }

$lock = [IO.File]::Open((Join-Path $work 'launcher.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
Push-Location $PSScriptRoot
try {
    if ($Action -eq 'Stop') {
        foreach ($name in @('web', 'backend')) {
            $process = Get-QaProcess $name
            if ($process) {
                $process.Kill()
                if (!$process.WaitForExit(5000)) { throw "QA-06A $name did not stop." }
                Get-QaProcess $name | Out-Null
            }
        }
        if (Get-QaProcess 'postgres') {
            & (Join-Path $pg 'pg_ctl.exe') -D $data -m fast -w stop
            if ($LASTEXITCODE -ne 0) { throw 'Could not stop the QA PostgreSQL cluster.' }
            Get-QaProcess 'postgres' | Out-Null
        }
        return
    }

    $java = if ($env:JAVA_HOME) { Join-Path $env:JAVA_HOME 'bin\java.exe' } else { (Get-Command java.exe).Source }
    $jar = Join-Path $work 'backend\target\etf-loans-backend-1.0.0.jar'
    if (!(Test-Path -LiteralPath $jar)) { throw 'Build the isolated QA backend JAR first. See the Windows guide.' }
    if (!(Test-Path -LiteralPath $credentialPath)) {
        if ($Action -ne 'Setup') { throw 'Run qa06a.ps1 -Action Setup first.' }
        $newCredentials = @{
            owner = ConvertTo-SecureString ([guid]::NewGuid().ToString('N')) -AsPlainText -Force
            runtime = ConvertTo-SecureString ([guid]::NewGuid().ToString('N')) -AsPlainText -Force
            otpKey = ConvertTo-SecureString (([guid]::NewGuid().ToString('N')) + ([guid]::NewGuid().ToString('N'))) -AsPlainText -Force
        }
        if ($Servicing) { $newCredentials.operator = ConvertTo-SecureString ([guid]::NewGuid().ToString('N')) -AsPlainText -Force }
        $newCredentials | Export-Clixml -LiteralPath $credentialPath
    }
    $credentials = Import-Clixml -LiteralPath $credentialPath
    if (!(Test-Path -LiteralPath (Join-Path $data 'PG_VERSION'))) {
        if ($Action -ne 'Setup') { throw 'Initialize the QA cluster with Setup.' }
        $passwordFile = Join-Path $work 'init-password.tmp'
        try {
            [IO.File]::WriteAllText($passwordFile, (Get-Plain $credentials.owner))
            & (Join-Path $pg 'initdb.exe') -D $data -U $ownerRole '--auth=scram-sha-256' "--pwfile=$passwordFile" '--locale=C' '--encoding=UTF8' '-c' 'io_method=sync' '-c' 'shared_buffers=32MB'
            if ($LASTEXITCODE -ne 0) { throw 'QA PostgreSQL initdb failed.' }
        } finally { if (Test-Path -LiteralPath $passwordFile) { Remove-Item -LiteralPath $passwordFile } }
    }

    if ($Action -ne 'Setup' -and !(Test-Path -LiteralPath (Join-Path $work 'schema-installed'))) { throw 'Run qa06a.ps1 -Action Setup first.' }
    $postgres = Get-QaProcess 'postgres'
    if (!$postgres) {
        $postgres = Start-QaProcess 'postgres' $dbPort (Join-Path $pg 'postgres.exe') @('-D', ('"' + $data + '"'), '-h', '127.0.0.1', '-p', "$dbPort", '-c', 'shared_buffers=32MB', '-c', 'io_method=sync')
    }
    Wait-QaProcess $postgres { & (Join-Path $pg 'pg_isready.exe') -q -h 127.0.0.1 -p $dbPort -U $ownerRole; $LASTEXITCODE -eq 0 }
    $ownerWork = Join-Path $work 'owner'
    if ($Action -in @('Activate', 'Cancel')) {
        Invoke-QaEnvironment @{ BE07_OPERATOR_PASSWORD = Get-Plain $credentials.operator } {
            $arguments = @($Action.ToLowerInvariant(), $Borrower.ToString(), $Application.ToString())
            if ($Action -eq 'Cancel') { $arguments += $Reason }
            & $java -cp "${ownerWork}\BOOT-INF\classes;${ownerWork}\BOOT-INF\lib\*" (Join-Path $PSScriptRoot 'tools\OperateBe07.java') @arguments
            if ($LASTEXITCODE -ne 0) { throw 'Synthetic operator command failed.' }
        }
        return
    }

    if ($Action -eq 'Setup') {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($jar)
        try {
            foreach ($entry in $archive.Entries) {
                if ($entry.FullName -notmatch '^BOOT-INF/(lib/[A-Za-z0-9_.+-]+\.jar|classes/(com/etfloans/backend/dto/LoanQuotationDtos[A-Za-z0-9_$]*\.class|db/(migration|borrower-local|loan-acceptance-local|loan-servicing-local)/[A-Za-z0-9_.-]+\.sql))$') { continue }
                $destination = Join-Path $ownerWork $entry.FullName
                New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destination, $true)
            }
        } finally { $archive.Dispose() }
        Invoke-QaEnvironment @{
            BE06_OWNER_PASSWORD = Get-Plain $credentials.owner
            BE06_RUNTIME_PASSWORD = Get-Plain $credentials.runtime
            BE07_OPERATOR_PASSWORD = if ($Servicing) { Get-Plain $credentials.operator } else { $null }
        } {
            $phases = @('initialize', 'baseline', 'apply-reviewed-v7')
            $mode = @()
            if ($Servicing) {
                $phases += 'apply-reviewed-v8'
                $mode += '--be07'
                if (Test-Path -LiteralPath (Join-Path $work 'schema-installed')) { $phases = @('apply-reviewed-v8') }
            }
            foreach ($phase in $phases) {
                if ($phase -eq 'baseline' -and (Test-Path -LiteralPath (Join-Path $work 'schema-installed'))) { continue }
                & $java -cp "${ownerWork}\BOOT-INF\classes;${ownerWork}\BOOT-INF\lib\*" (Join-Path $PSScriptRoot 'tools\ProvisionBe06.java') @mode $phase
                if ($LASTEXITCODE -ne 0) { throw "QA owner procedure failed at $phase." }
            }
            New-Item -ItemType File -Force -Path (Join-Path $work 'schema-installed') | Out-Null
        }
        return
    }

    $bundle = Join-Path $PSScriptRoot "etf-loans-flutter\.dart_tool\be$version-web"
    if (!(Test-Path -LiteralPath (Join-Path $bundle 'main.dart.js'))) { throw 'Build the QA web bundle first. See the Windows guide.' }
    $backend = Get-QaProcess 'backend'
    if (!$backend) {
        $backend = Invoke-QaEnvironment @{
            ETF_DEVICE_DB_URL="jdbc:postgresql://127.0.0.1:$dbPort/$database"; ETF_DEVICE_DB_USERNAME=$runtimeRole
            ETF_DEVICE_DB_PASSWORD=Get-Plain $credentials.runtime; ETF_DEV_OTP_KEY=Get-Plain $credentials.otpKey
            ETF_OTP_MOCK_CODE='123456'; ETF_LOCAL_OTP_COOLDOWN_SECONDS='1'; CORS_ALLOWED_ORIGINS=$web
            SPRING_DATASOURCE_URL=$null; SPRING_DATASOURCE_USERNAME=$null; SPRING_DATASOURCE_PASSWORD=$null
        } {
            Start-QaProcess 'backend' $apiPort $java @('-Xmx384m', '-jar', ('"' + $jar + '"'), '--spring.profiles.active=local', '--server.address=127.0.0.1',
                "--server.port=$apiPort", '--spring.flyway.enabled=false', '--spring.jpa.hibernate.ddl-auto=validate',
                '--logging.level.org.springframework.web=WARN', '--logging.level.org.springframework.security=WARN',
                '--logging.level.com.etfloans=INFO', '--spring.jpa.show-sql=false',
                '--spring.datasource.hikari.maximum-pool-size=3', '--spring.datasource.hikari.minimum-idle=0',
                '--etf.otp.mock-enabled=true', '--etf.demo.enabled=false', '--etf.pan.synthetic-enabled=true',
                '--etf.eligibility.synthetic-enabled=true', '--etf.eligibility.synthetic-scenario=financial-fixture',
                '--etf.eligibility.synthetic-score-fixture=alternate-742', '--etf.loan-acceptance.synthetic-enabled=true',
                "--etf.loan-servicing.synthetic-enabled=$($Servicing.IsPresent.ToString().ToLowerInvariant())",
                '--etf.loan-pricing.synthetic-enabled=true', '--etf.verification.synthetic-enabled=true',
                "--etf.verification.synthetic-scenario=$VerificationScenario")
        }
    }
    Wait-QaProcess $backend { try { (Invoke-RestMethod "$api/api/health" -TimeoutSec 2).mode -eq 'local-synthetic' } catch { $false } }
    $node = Get-QaProcess 'web'
    if (!$node) {
        $node = Start-QaProcess 'web' $webPort (Get-Command node.exe).Source @('serve-local-web.mjs', ('"' + $bundle + '"'), "--be$version")
    }
    Wait-QaProcess $node { try { (Invoke-RestMethod "$web/api/health" -TimeoutSec 2).mode -eq 'local-synthetic' } catch { $false } }
    if ($Action -eq 'Verify') {
        Invoke-QaEnvironment @{
            BE06_OWNER_PASSWORD = Get-Plain $credentials.owner
            BE06_OWNER_JAVA = $java
            BE06_OWNER_CLASSPATH = "$work\owner\BOOT-INF\classes;$work\owner\BOOT-INF\lib\*"
            BE07_OPERATOR_PASSWORD = if ($Servicing) { Get-Plain $credentials.operator } else { $null }
        } {
            if ($Servicing) {
                & $java -cp $env:BE06_OWNER_CLASSPATH (Join-Path $PSScriptRoot 'tools\ProvisionBe06.java') --be07 verify-v8-rollback
                if ($LASTEXITCODE -ne 0) { throw 'BE-07 migration rollback check failed.' }
            }
            & (Get-Command node.exe).Source (Join-Path $PSScriptRoot 'tools\qa05a-smoke.mjs') "--be$version"
            if ($LASTEXITCODE -ne 0) { throw "BE-$version smoke failed." }
        }
    }
    "QA-${version}A ready at $web. Backend $api."
} finally { Pop-Location; $lock.Dispose() }
