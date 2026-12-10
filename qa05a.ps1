[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Setup', 'Start', 'Stop')][string]$Action,
    [ValidateSet('pass')][string]$VerificationScenario = 'pass'
)

$ErrorActionPreference = 'Stop'
$work = Join-Path $PSScriptRoot '.local-dev\qa05a'
$data = Join-Path $work 'postgres'
$pg = Join-Path $env:ProgramFiles 'PostgreSQL\18\bin'
$web = 'http://127.0.0.1:7365'
$api = 'http://127.0.0.1:8085'
$credentialPath = Join-Path $work 'acceptance.clixml'
New-Item -ItemType Directory -Force -Path $work | Out-Null

function Get-QaProcess([string]$Name) {
    $record = Join-Path $work "$Name.json"
    if (!(Test-Path -LiteralPath $record)) { return }
    $state = Get-Content -Raw -LiteralPath $record | ConvertFrom-Json
    $process = Get-Process -Id $state.pid -ErrorAction SilentlyContinue
    if ($process -and $process.StartTime.ToUniversalTime().Ticks.ToString() -ceq $state.started) {
        if ($process.Path -ine $state.executable) { throw "Unexpected executable for QA-05A $Name." }
        return $process
    }
    Remove-Item -LiteralPath $record
}

function Start-QaProcess([string]$Name, [int]$Port, [string]$Executable, [string[]]$Arguments) {
    $socket = [Net.Sockets.TcpClient]::new()
    try { try { $socket.Connect('127.0.0.1', $Port) } catch {} ; $occupied = $socket.Connected }
    finally { $socket.Dispose() }
    if ($occupied) { throw "QA-05A port $Port is already occupied." }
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
        if ($Process.HasExited) { throw "QA-05A process $($Process.Id) exited. See $work logs." }
        if (& $Probe) { return }
        Start-Sleep -Milliseconds 350
    } while ((Get-Date) -lt $deadline)
    throw "QA-05A startup timed out. See $work logs."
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
try {
    if ($Action -eq 'Stop') {
        foreach ($name in @('web', 'backend')) {
            $process = Get-QaProcess $name
            if ($process) {
                $process.Kill()
                if (!$process.WaitForExit(5000)) { throw "QA-05A $name did not stop." }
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
        if ($Action -ne 'Setup') { throw 'Run qa05a.ps1 -Action Setup first.' }
        @{
            owner = ConvertTo-SecureString ([guid]::NewGuid().ToString('N')) -AsPlainText -Force
            runtime = ConvertTo-SecureString ([guid]::NewGuid().ToString('N')) -AsPlainText -Force
            otpKey = ConvertTo-SecureString (([guid]::NewGuid().ToString('N')) + ([guid]::NewGuid().ToString('N'))) -AsPlainText -Force
        } | Export-Clixml -LiteralPath $credentialPath
    }
    $credentials = Import-Clixml -LiteralPath $credentialPath
    if (!(Test-Path -LiteralPath (Join-Path $data 'PG_VERSION'))) {
        if ($Action -ne 'Setup') { throw 'Initialize the QA cluster with Setup.' }
        $passwordFile = Join-Path $work 'init-password.tmp'
        try {
            [IO.File]::WriteAllText($passwordFile, (Get-Plain $credentials.owner))
            & (Join-Path $pg 'initdb.exe') -D $data -U qa05a_owner '--auth=scram-sha-256' "--pwfile=$passwordFile" '--locale=C' '--encoding=UTF8'
            if ($LASTEXITCODE -ne 0) { throw 'QA PostgreSQL initdb failed.' }
        } finally { if (Test-Path -LiteralPath $passwordFile) { Remove-Item -LiteralPath $passwordFile } }
    }

    $postgres = Get-QaProcess 'postgres'
    if (!$postgres) {
        $postgres = Start-QaProcess 'postgres' 55435 (Join-Path $pg 'postgres.exe') @('-D', ('"' + $data + '"'), '-h', '127.0.0.1', '-p', '55435', '-c', 'shared_buffers=32MB', '-c', 'io_method=sync')
    }
    Wait-QaProcess $postgres { & (Join-Path $pg 'pg_isready.exe') -q -h 127.0.0.1 -p 55435 -U qa05a_owner; $LASTEXITCODE -eq 0 }

    if ($Action -eq 'Setup') {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($jar)
        $ownerWork = Join-Path $work 'owner'
        try {
            foreach ($entry in $archive.Entries) {
                if ($entry.FullName -notmatch '^BOOT-INF/(lib/[A-Za-z0-9_.+-]+\.jar|classes/db/(migration|borrower-local)/[A-Za-z0-9_.-]+\.sql)$') { continue }
                $destination = Join-Path $ownerWork $entry.FullName
                New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destination, $true)
            }
        } finally { $archive.Dispose() }
        Invoke-QaEnvironment @{
            QA05A_OWNER_PASSWORD = Get-Plain $credentials.owner
            QA05A_RUNTIME_PASSWORD = Get-Plain $credentials.runtime
        } {
            & $java -cp "${ownerWork}\BOOT-INF\classes;${ownerWork}\BOOT-INF\lib\*" (Join-Path $PSScriptRoot 'tools\ProvisionQa05a.java')
            if ($LASTEXITCODE -ne 0) { throw 'QA owner migration or runtime permission validation failed.' }
        }
        return
    }

    $bundle = Join-Path $PSScriptRoot 'etf-loans-flutter\.dart_tool\qa05a-web'
    if (!(Test-Path -LiteralPath (Join-Path $bundle 'main.dart.js'))) { throw 'Build the QA web bundle first. See the Windows guide.' }
    $backend = Get-QaProcess 'backend'
    if (!$backend) {
        $backend = Invoke-QaEnvironment @{
            ETF_DEVICE_DB_URL='jdbc:postgresql://127.0.0.1:55435/etf_loans_device'; ETF_DEVICE_DB_USERNAME='qa05a_runtime'
            ETF_DEVICE_DB_PASSWORD=Get-Plain $credentials.runtime; ETF_DEV_OTP_KEY=Get-Plain $credentials.otpKey
            ETF_OTP_MOCK_CODE='123456'; CORS_ALLOWED_ORIGINS=$web
            SPRING_DATASOURCE_URL=$null; SPRING_DATASOURCE_USERNAME=$null; SPRING_DATASOURCE_PASSWORD=$null
        } {
            Start-QaProcess 'backend' 8085 $java @('-jar', ('"' + $jar + '"'), '--spring.profiles.active=local', '--server.address=127.0.0.1',
                '--server.port=8085', '--spring.flyway.enabled=false', '--spring.jpa.hibernate.ddl-auto=validate',
                '--logging.level.org.springframework.web=WARN', '--logging.level.org.springframework.security=WARN',
                '--logging.level.com.etfloans=INFO', '--spring.jpa.show-sql=false',
                '--spring.datasource.hikari.maximum-pool-size=3', '--spring.datasource.hikari.minimum-idle=0',
                '--etf.otp.mock-enabled=true', '--etf.demo.enabled=false', '--etf.pan.synthetic-enabled=true',
                '--etf.eligibility.synthetic-enabled=true', '--etf.eligibility.synthetic-scenario=financial-fixture',
                '--etf.loan-pricing.synthetic-enabled=true', '--etf.verification.synthetic-enabled=true',
                "--etf.verification.synthetic-scenario=$VerificationScenario")
        }
    }
    Wait-QaProcess $backend { try { (Invoke-RestMethod "$api/api/health" -TimeoutSec 2).mode -eq 'local-synthetic' } catch { $false } }
    $node = Get-QaProcess 'web'
    if (!$node) {
        $node = Start-QaProcess 'web' 7365 (Get-Command node.exe).Source @('serve-local-web.mjs', ('"' + $bundle + '"'), '--qa05a')
    }
    Wait-QaProcess $node { try { (Invoke-RestMethod "$web/api/health" -TimeoutSec 2).mode -eq 'local-synthetic' } catch { $false } }
    "QA-05A ready at $web. Backend $api. Verification scenario $VerificationScenario."
} finally { $lock.Dispose() }
