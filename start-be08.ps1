[CmdletBinding()]
param([switch]$Rehearsal, [switch]$Build, [switch]$Stop, [switch]$Verify, [switch]$Chrome, [switch]$ApiOnly)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$work = Join-Path $root '.local-dev/be08'
New-Item -ItemType Directory -Path $work -Force | Out-Null
$lock = [IO.File]::Open((Join-Path $work 'launcher.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
$web = 'http://127.0.0.1:7369'
$database = if ($Rehearsal) { 'etf_be08_rehearsal' } else { 'etf_borrower_dev' }
$backendDir = Join-Path $root 'etf-loans-backend'
$flutterDir = Join-Path $root 'etf-loans-flutter'
$jar = Join-Path $backendDir 'target/etf-loans-backend-1.0.0.jar'
$bundle = Join-Path $flutterDir '.dart_tool/be08-web'

function Tracked([string]$Name) {
    $path = Join-Path $work "$Name.json"
    if (!(Test-Path -LiteralPath $path)) { return }
    $state = Get-Content -Raw -LiteralPath $path | ConvertFrom-Json
    $process = Get-Process -Id $state.id -ErrorAction SilentlyContinue
    if ($process -and $process.StartTime.ToUniversalTime().Ticks.ToString() -ceq $state.started) {
        if ($process.Path -ine $state.path) { throw "Unexpected $Name executable." }
        return $process
    }
}

function Start-Tracked([string]$Name, [int]$Port, [string]$Executable, [string[]]$Arguments) {
    $socket = [Net.Sockets.TcpClient]::new()
    try { try { $socket.Connect('127.0.0.1', $Port) } catch [Net.Sockets.SocketException] {}
        if ($socket.Connected) { throw "Port $Port is already occupied." }
    } finally { $socket.Dispose() }
    $streams = @{ RedirectStandardOutput = (Join-Path $work "$Name.out.log")
        RedirectStandardError = (Join-Path $work "$Name.err.log") }
    $process = Start-Process -FilePath $Executable -ArgumentList $Arguments -WorkingDirectory $root -WindowStyle Hidden -PassThru @streams
    if ($process.WaitForExit(250) -and $process.ExitCode -eq -1073741819) {
        $process = Start-Process -FilePath $Executable -ArgumentList $Arguments -WorkingDirectory $root -WindowStyle Hidden -PassThru @streams
    }
    @{ id=$process.Id; started=$process.StartTime.ToUniversalTime().Ticks.ToString(); path=$process.Path; database=$database } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $work "$Name.json")
    $process
}

function Wait-Healthy($Process, [string]$Url, [int]$TimeoutSeconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        if ($Process.HasExited) { throw "BE-08 process exited ($($Process.ExitCode)). See .local-dev/be08 logs." }
        try { if ((Invoke-RestMethod "$Url/api/health" -TimeoutSec 2).mode -eq 'local-synthetic') { return } } catch {}
        Start-Sleep -Milliseconds 300
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "BE-08 health check at $Url timed out after $TimeoutSeconds seconds. See .local-dev/be08 logs."
}

try {
    if ($Stop) {
        foreach ($name in 'web','backend') {
            $process = Tracked $name
            if ($process) {
                $process.Kill()
                if (!$process.WaitForExit(5000)) { throw "BE-08 $name stop timed out." }
            }
        }
        return
    }
    if ($Verify -and !$Rehearsal) { throw 'Use -Rehearsal for synthetic fixture verification.' }
    $backend = Tracked 'backend'
    if ($backend) {
        $state = Get-Content -Raw -LiteralPath (Join-Path $work 'backend.json') | ConvertFrom-Json
        if ($state.database -ne $database -or $Build) { throw 'Stop the tracked BE-08 services before changing targets or rebuilding.' }
    }
    & (Join-Path $root 'tools/be08-db.ps1') -Action Start -Rehearsal:$Rehearsal
    if ($Build -or !(Test-Path -LiteralPath $jar)) {
        Push-Location $backendDir
        try {
            cmd.exe /d /c mvn -o -q -DskipTests package
            if ($LASTEXITCODE -ne 0) { throw 'BE-08 Maven package failed.' }
        } finally { Pop-Location }
    }
    if (!$ApiOnly -and ($Build -or !(Test-Path -LiteralPath (Join-Path $bundle 'main.dart.js')))) {
        Push-Location $flutterDir
        try {
            cmd.exe /d /c flutter build web --no-pub --no-web-resources-cdn --output=.dart_tool/be08-web --dart-define=API_BASE_URL=http://127.0.0.1:7369 --dart-define=SYNTHETIC_LOAN_ACCEPTANCE=true --dart-define=SYNTHETIC_LOAN_SERVICING=true --dart-define=SYNTHETIC_PAYMENTS=true
            if ($LASTEXITCODE -ne 0) { throw 'BE-08 Flutter web build failed.' }
        } finally { Pop-Location }
    }
    $java = Join-Path $env:JAVA_HOME 'bin/java.exe'
    $private = Join-Path $root '.local-dev/persistent-dev'
    $credentials = Import-Clixml (Join-Path $private 'persistent-dev.clixml')
    $newBackend = !$backend
    if (!$backend) {
        $variables = @{
            ETF_DEVICE_DB_URL="jdbc:postgresql://127.0.0.1:55439/$database"
            ETF_DEVICE_DB_USERNAME='borrower_dev_runtime'
            ETF_DEVICE_DB_PASSWORD=[Net.NetworkCredential]::new('', $credentials.runtime).Password
            ETF_DEV_OTP_KEY=[Net.NetworkCredential]::new('', $credentials.otpKey).Password
            ETF_OTP_MOCK_CODE='123456'; ETF_LOCAL_OTP_COOLDOWN_SECONDS='1'; CORS_ALLOWED_ORIGINS=$web
            SPRING_DATASOURCE_URL=$null; SPRING_DATASOURCE_USERNAME=$null; SPRING_DATASOURCE_PASSWORD=$null
        }
        $before = @{}
        try {
            foreach ($name in $variables.Keys) {
                $before[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
                [Environment]::SetEnvironmentVariable($name, $variables[$name], 'Process')
            }
            $backend = Start-Tracked 'backend' 8089 $java @('-Xmx384m','-jar',('"' + $jar + '"'),
                '--spring.profiles.active=local','--server.address=127.0.0.1','--server.port=8089',
                '--spring.flyway.enabled=false','--spring.jpa.hibernate.ddl-auto=validate','--spring.jpa.show-sql=false',
                '--spring.datasource.hikari.maximum-pool-size=3','--spring.datasource.hikari.minimum-idle=1',
                '--spring.datasource.hikari.connection-timeout=8000','--spring.datasource.hikari.validation-timeout=3000',
                '--spring.datasource.hikari.data-source-properties.sslmode=disable',
                '--logging.level.com.etfloans=INFO','--logging.level.org.springframework.security=WARN',
                '--logging.level.org.springframework.boot.autoconfigure.security.servlet.UserDetailsServiceAutoConfiguration=ERROR',
                '--etf.demo.enabled=false','--etf.pan.synthetic-enabled=true','--etf.eligibility.synthetic-enabled=true',
                '--etf.eligibility.synthetic-scenario=financial-fixture','--etf.eligibility.synthetic-score-fixture=alternate-742',
                '--etf.loan-acceptance.synthetic-enabled=true','--etf.loan-servicing.synthetic-enabled=true',
                '--etf.payments.synthetic-enabled=true','--etf.loan-pricing.synthetic-enabled=true',
                '--etf.verification.synthetic-enabled=true','--etf.verification.synthetic-scenario=pass')
        } finally {
            foreach ($name in $before.Keys) { [Environment]::SetEnvironmentVariable($name, $before[$name], 'Process') }
        }
    }
    try {
        Wait-Healthy $backend 'http://127.0.0.1:8089' 120
    } catch {
        if ($newBackend -and !$backend.HasExited) {
            $backend.Kill()
            [void]$backend.WaitForExit(5000)
        }
        throw
    }
    $proxy = Tracked 'web'
    if ($ApiOnly) {
        if ($proxy) {
            $proxy.Kill()
            if (!$proxy.WaitForExit(5000)) { throw 'BE-08 web stop timed out.' }
        }
    } else {
        if (!$proxy) {
            $proxy = Start-Tracked 'web' 7369 (Get-Command node.exe).Source @('serve-local-web.mjs',('"' + $bundle + '"'),'--be08')
        }
        Wait-Healthy $proxy $web 45
    }
    $readyUrl = if ($ApiOnly) { 'http://127.0.0.1:8089' } else { $web }
    Write-Output "BE-08 ready at $readyUrl ($database)."
    if ($Verify) {
        $before = @{}
        try {
            $owner = Join-Path $root '.local-dev/qa07a/owner/BOOT-INF'
            $verifyVariables = @{
                BE07_OPERATOR_PASSWORD = [Net.NetworkCredential]::new('', $credentials.operator).Password
                BE06_OWNER_JAVA = $java
                BE06_OWNER_CLASSPATH = "$owner/classes;$owner/lib/*"
            }
            foreach ($name in $verifyVariables.Keys) {
                $before[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
                [Environment]::SetEnvironmentVariable($name, $verifyVariables[$name], 'Process')
            }
            Push-Location $root
            try {
                $arguments = @('--be08')
                if ($ApiOnly) { $arguments += '--api-only' }
                if ($Chrome) { $arguments += '--chrome' }
                $results = @(node tools/qa05a-smoke.mjs @arguments)
                if ($LASTEXITCODE -ne 0) { throw 'BE-08 integrated smoke failed.' }
                $results | Write-Output
                $result = $results | Select-Object -Last 1
                if ($result -notmatch '^([0-9]+) HTTP checks passed for BE-08 payments\.$') { throw 'Missing BE-08 acceptance total.' }
                @{ checks=[int]$Matches[1]; sqlHash=(Get-FileHash (Join-Path $root 'docs/BE-08-V9-proposed.sql')).Hash } |
                    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $private 'be08-lifecycle.json')
            } finally { Pop-Location }
        } finally {
            foreach ($name in $before.Keys) { [Environment]::SetEnvironmentVariable($name, $before[$name], 'Process') }
        }
    }
} finally { $lock.Dispose() }
