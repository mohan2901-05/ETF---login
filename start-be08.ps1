[CmdletBinding()]
param([switch]$Rehearsal, [switch]$Handover, [switch]$Build, [switch]$Stop, [switch]$Verify, [switch]$Chrome, [switch]$ApiOnly,
      [switch]$TwilioVerify, [switch]$LegacySource, [switch]$PayoutsSandbox, [switch]$Foreground)

$ErrorActionPreference = 'Stop'
if ($Handover -and ($Rehearsal -or $TwilioVerify -or $LegacySource -or $PayoutsSandbox)) {
    throw 'Use -Handover by itself as the database and provider target.'
}
if ($TwilioVerify) {
    if ($Rehearsal -or $Verify -or $Chrome) { throw 'Twilio Verify uses the persistent development database and a separate Flutter session.' }
    $ApiOnly = $true
}
if ($LegacySource -and $Rehearsal) { throw 'Source rollback is available only for the persistent borrower database.' }
if ($PayoutsSandbox -and ($TwilioVerify -or $Rehearsal -or $LegacySource -or $Verify)) {
    throw 'Payouts sandbox requires its separate disposable database.'
}
if ($Foreground -and !($PayoutsSandbox -and $ApiOnly -and !$Stop)) {
    throw 'Foreground startup applies to the API-only Payouts sandbox.'
}
$dbPort = if ($PayoutsSandbox) { 55450 } elseif ($LegacySource) { 55439 } else { 5432 }
$root = $PSScriptRoot
$work = Join-Path $root $(if ($Handover) { '.local-dev/handover-services' } else { '.local-dev/be08' })
New-Item -ItemType Directory -Path $work -Force | Out-Null
$lock = [IO.File]::Open((Join-Path $work 'launcher.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
$webPort = if ($Handover) { 7370 } else { 7369 }
$apiPort = if ($Handover) { 8090 } else { 8089 }
$web = "http://127.0.0.1:$webPort"
$api = "http://127.0.0.1:$apiPort"
$database = if ($Handover) { 'etf_qa_handover' } elseif ($PayoutsSandbox) { 'etf_cf05a_fixture' } elseif ($Rehearsal) { 'etf_be08_rehearsal' } else { 'etf_borrower_dev' }
$backendDir = Join-Path $root 'etf-loans-backend'
$flutterDir = Join-Path $root 'etf-loans-flutter'
$jar = Join-Path $backendDir 'target/etf-loans-backend-1.0.0.jar'
$bundleRelative = if ($Handover) { '.dart_tool/handover-web' } else { '.dart_tool/be08-web' }
$bundle = Join-Path $flutterDir $bundleRelative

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
        Move-Item -LiteralPath $streams.RedirectStandardOutput -Destination (Join-Path $work "$Name.first.out.log") -Force
        Move-Item -LiteralPath $streams.RedirectStandardError -Destination (Join-Path $work "$Name.first.err.log") -Force
        $process = Start-Process -FilePath $Executable -ArgumentList $Arguments -WorkingDirectory $root -WindowStyle Hidden -PassThru @streams
    }
    try {
        $started = $process.StartTime.ToUniversalTime().Ticks.ToString()
        $path = $process.Path
        if ($process.HasExited -or !$path) { throw 'Process stopped before it could be tracked.' }
    } catch {
        if (!$process.HasExited) { throw }
        throw "BE-08 $Name exited during startup (exit $($process.ExitCode)). See $($streams.RedirectStandardError) and $($streams.RedirectStandardOutput)."
    }
    @{ id=$process.Id; started=$started; path=$path; database=$database; dbPort=$dbPort; twilioVerify=[bool]$TwilioVerify } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $work "$Name.json")
    $process
}

function Wait-Healthy($Process, [string]$Name, [string]$Url, [int]$TimeoutSeconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    $diagnostic = 'no HTTP response'
    $logs = Join-Path $work "$Name.{out,err}.log"
    $mode = if ($PayoutsSandbox) { 'local-payouts-sandbox' } elseif ($TwilioVerify) { 'local-hybrid' } else { 'local-synthetic' }
    do {
        if ($Process.HasExited) { throw "BE-08 $Name exited ($($Process.ExitCode)). See $logs." }
        try {
            $health = Invoke-RestMethod "$Url/api/health" -TimeoutSec 6
            if ($health.status -eq 'up' -and $health.mode -eq $mode) { return }
            $diagnostic = 'unexpected health response'
        } catch {
            $diagnostic = if ($_.Exception.Response) { "HTTP $([int]$_.Exception.Response.StatusCode)" } else { 'no HTTP response' }
        }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "BE-08 $Name readiness at $Url timed out (${diagnostic}). See $logs."
}

try {
    if ($Stop) {
        foreach ($name in 'web','backend') {
            $process = Tracked $name
            if ($process) {
                if ($Handover) {
                    $state = Get-Content -Raw -LiteralPath (Join-Path $work "$name.json") | ConvertFrom-Json
                    if ($state.database -ne $database) { throw 'The tracked BE-08 process belongs to a different database.' }
                }
                $process.Kill()
                if (!$process.WaitForExit(5000)) { throw "BE-08 $name stop timed out." }
            }
        }
        return
    }
    if ($Verify -and !$Rehearsal -and !$Handover) { throw 'Use -Handover or -Rehearsal for synthetic fixture verification.' }
    if ($Handover -and $Chrome -and (!$Verify -or $ApiOnly)) { throw 'Use Chrome capture with full handover web verification.' }
    $backend = Tracked 'backend'
    if ($backend) {
        $state = Get-Content -Raw -LiteralPath (Join-Path $work 'backend.json') | ConvertFrom-Json
        if ($state.database -ne $database -or $state.dbPort -ne $dbPort -or [bool]$state.twilioVerify -ne [bool]$TwilioVerify -or $Build -or $Foreground) {
            throw 'Stop the tracked BE-08 services before changing targets, switching OTP providers or rebuilding.'
        }
    }
    if (!$PayoutsSandbox) { & (Join-Path $root 'tools/be08-db.ps1') -Action Start -Rehearsal:$Rehearsal -Handover:$Handover -LegacySource:$LegacySource }
    if ($Handover -and !(Test-Path -LiteralPath $jar)) { throw 'Run tools/qa-handover-db.ps1 to package and provision the backend first.' }
    if (!$Handover -and ($Build -or !(Test-Path -LiteralPath $jar))) {
        Push-Location $backendDir
        try {
            cmd.exe /d /c mvn -o -q -DskipTests package
            if ($LASTEXITCODE -ne 0) { throw 'BE-08 Maven package failed.' }
        } finally { Pop-Location }
    }
    if (!$ApiOnly -and ($Build -or !(Test-Path -LiteralPath (Join-Path $bundle 'main.dart.js')))) {
        Push-Location $flutterDir
        $previousAnalytics = $env:FLUTTER_SUPPRESS_ANALYTICS
        try {
            if ($Handover) { $env:FLUTTER_SUPPRESS_ANALYTICS = 'true' }
            cmd.exe /d /c flutter build web --no-pub --no-web-resources-cdn "--output=$bundleRelative" "--dart-define=API_BASE_URL=$web" --dart-define=SYNTHETIC_LOAN_ACCEPTANCE=true --dart-define=SYNTHETIC_LOAN_SERVICING=true --dart-define=SYNTHETIC_PAYMENTS=true
            if ($LASTEXITCODE -ne 0) { throw 'BE-08 Flutter web build failed.' }
        } finally {
            $env:FLUTTER_SUPPRESS_ANALYTICS = $previousAnalytics
            Pop-Location
        }
    }
    $java = Join-Path $env:JAVA_HOME 'bin/java.exe'
    $storage = if ($Handover) { '.local-dev/handover/credentials.clixml' } else { '.local-dev/persistent-dev/persistent-dev.clixml' }
    $credentials = Import-Clixml (Join-Path $root $storage)
    $newBackend = !$backend
    if (!$backend) {
        $variables = @{
            ETF_DEVICE_DB_URL="jdbc:postgresql://127.0.0.1:${dbPort}/$database"
            ETF_DEVICE_DB_USERNAME=$(if ($Handover) { 'etf_qa_handover_runtime' } else { 'borrower_dev_runtime' })
            ETF_DEVICE_DB_PASSWORD=[Net.NetworkCredential]::new('', $credentials.runtime).Password
            ETF_DEV_OTP_KEY=[Net.NetworkCredential]::new('', $credentials.otpKey).Password
            ETF_OTP_MOCK_CODE=$(if (!$TwilioVerify) { '123456' }); ETF_LOCAL_OTP_COOLDOWN_SECONDS='1'
            CORS_ALLOWED_ORIGINS=$web
            SPRING_DATASOURCE_URL=$null; SPRING_DATASOURCE_USERNAME=$null; SPRING_DATASOURCE_PASSWORD=$null
        }
        $before = @{}
        try {
            foreach ($name in $variables.Keys) {
                $before[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
                [Environment]::SetEnvironmentVariable($name, $variables[$name], 'Process')
            }
            $backendArguments = @('-Xmx384m','-jar',('"' + $jar + '"'),
                '--spring.profiles.active=local','--server.address=127.0.0.1',"--server.port=$apiPort",
                '--spring.flyway.enabled=false','--spring.jpa.hibernate.ddl-auto=validate','--spring.jpa.show-sql=false',
                '--spring.datasource.hikari.maximum-pool-size=3','--spring.datasource.hikari.minimum-idle=1',
                '--spring.datasource.hikari.connection-timeout=3000','--spring.datasource.hikari.validation-timeout=2000',
                '--spring.datasource.hikari.data-source-properties.sslmode=disable',
                '--logging.level.com.etfloans=INFO','--logging.level.org.springframework.security=WARN',
                '--logging.level.org.springframework.boot.autoconfigure.security.servlet.UserDetailsServiceAutoConfiguration=ERROR',
                '--etf.demo.enabled=false',
                "--etf.payouts.sandbox-servicing-enabled=$($PayoutsSandbox.IsPresent.ToString().ToLowerInvariant())",
                "--etf.local.source-rollback-enabled=$($LegacySource.IsPresent.ToString().ToLowerInvariant())",
                '--etf.pan.synthetic-enabled=true','--etf.eligibility.synthetic-enabled=true',
                '--etf.eligibility.synthetic-scenario=financial-fixture','--etf.eligibility.synthetic-score-fixture=alternate-742',
                '--etf.loan-acceptance.synthetic-enabled=true','--etf.loan-servicing.synthetic-enabled=true',
                '--etf.payments.synthetic-enabled=true','--etf.loan-pricing.synthetic-enabled=true',
                '--etf.verification.synthetic-enabled=true','--etf.verification.synthetic-scenario=pass')
            if ($Handover) {
                $backendArguments += @('--etf.providers.mode=synthetic','--etf.otp.mock-enabled=true',
                    '--etf.push.enabled=false','--ETF_FIREBASE_ENABLED=false')
                foreach ($scope in 'provider-sandbox','production') {
                    foreach ($product in 'twilio','cashfree-secure-id','cashfree-payments','cashfree-payouts','firebase') {
                        $backendArguments += "--etf.providers.${scope}.$product.enabled=false"
                    }
                }
            }
            if ($Foreground) {
                $backendArguments[2] = $jar
                & $java @backendArguments
                if ($LASTEXITCODE -ne 0) { throw "Payouts sandbox API exited ($LASTEXITCODE)." }
                return
            } elseif ($TwilioVerify) {
                $backend = & (Join-Path $root 'tools/provider-credentials.ps1') -Action Load -Product Twilio -Run {
                    Start-Tracked 'backend' $apiPort $java $backendArguments
                }
            } else {
                $backend = Start-Tracked 'backend' $apiPort $java $backendArguments
            }
        } finally {
            foreach ($name in $before.Keys) { [Environment]::SetEnvironmentVariable($name, $before[$name], 'Process') }
        }
    }
    try {
        Wait-Healthy $backend 'backend' $api 120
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
            $webMode = if ($Handover) { '--handover' } else { '--be08' }
            $proxy = Start-Tracked 'web' $webPort (Get-Command node.exe).Source @('serve-local-web.mjs',('"' + $bundle + '"'),$webMode)
        }
        Wait-Healthy $proxy 'web' $web 45
    }
    $readyUrl = if ($ApiOnly) { $api } else { $web }
    Write-Output "BE-08 ready at $readyUrl (${database}:$dbPort)."
    if ($Verify) {
        $before = @{}
        try {
            $owner = if ($Handover) { Get-Content -LiteralPath (Join-Path $root '.local-dev/handover/classpath.txt') } else { Join-Path $root '.local-dev/qa07a/owner/BOOT-INF' }
            $verifyVariables = @{
                BE07_OPERATOR_PASSWORD = [Net.NetworkCredential]::new('', $credentials.operator).Password
                BE08_OPERATOR_PORT = "$dbPort"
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
                if ($Handover) { $arguments += '--handover' }
                if ($ApiOnly) { $arguments += '--api-only' }
                if ($Chrome) { $arguments += '--chrome' }
                $results = @(node.exe tools/qa05a-smoke.mjs @arguments)
                if ($LASTEXITCODE -ne 0) { throw 'BE-08 integrated smoke failed.' }
                $results | Write-Output
                $result = $results | Select-Object -Last 1
                if ($result -notmatch '^([0-9]+) HTTP checks passed for BE-08 payments\.$') { throw 'Missing BE-08 acceptance total.' }
                $evidenceFile = if ($Handover) { 'handover-lifecycle.json' } else { 'be08-lifecycle.json' }
                @{ checks=[int]$Matches[1]; sqlHash=(Get-FileHash (Join-Path $root 'docs/BE-08-V9-proposed.sql')).Hash } |
                    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $work $evidenceFile)
            } finally { Pop-Location }
        } finally {
            foreach ($name in $before.Keys) { [Environment]::SetEnvironmentVariable($name, $before[$name], 'Process') }
        }
    }
} finally { $lock.Dispose() }
