# Start the isolated synthetic Windows backend and connect a physical phone.
[CmdletBinding()]
param(
    [string]$DeviceSerial,
    [string]$MockOtpCode,
    [string]$Maven,
    [string]$Adb,
    [string]$PgIsReady,
    [string]$Credentials,
    [ValidateRange(1, 3600)][int]$CooldownSeconds = 10,
    [ValidateRange(5, 300)][int]$StartupTimeoutSeconds = 75,
    [switch]$SkipPhone,
    [switch]$HideOtp,
    [switch]$SyntheticAccountsOnly,
    [ValidateSet('financial-fixture', 'eligible', 'ineligible', 'failure')]
    [string]$EligibilityScenario = 'financial-fixture',
    [ValidateSet('disabled', 'pass', 'fail')]
    [string]$VerificationScenario = 'disabled'
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\local-dev-tools.ps1"

$lock = Enter-DevLock
try {
    $process = Get-DevBackend
    if ($process) {
        if ($process.ProcessName -ine 'java') { throw 'Stop the tracked legacy backend, then run start again.' }
        if (!(Test-DevHealth)) {
            throw "The workspace backend is running but unhealthy. Check $DevData\backend.err.log and backend.out.log before stopping it."
        }
        $state = Get-Content -LiteralPath $DevState -Raw | ConvertFrom-Json
        $previousVerification = if ($state.verificationScenario) { $state.verificationScenario } else { 'disabled' }
        if ($state.providerConfiguration -ne 2 -or $state.eligibilityScenario -ine $EligibilityScenario -or
            $previousVerification -ine $VerificationScenario) {
            Write-Host 'Restarting the tracked workspace backend to apply the local provider settings.'
            Stop-DevBackend $process
            $process = $null
        }
    }
    if ($process) {
        Write-Host "Reusing the healthy workspace backend. Eligibility fixture: $EligibilityScenario."
        if (!$HideOtp) {
            if ($state.mockOtp) {
                $otp = ConvertTo-SecureString -String $state.mockOtp
                Write-Host "Synthetic development OTP for this session: $([Net.NetworkCredential]::new('', $otp).Password)"
            }
        }
    } else {
        if (Test-DevPort) { throw 'Port 8080 is occupied by a process outside this launcher. Identify it before retrying.' }
        if (!$Credentials) { $Credentials = Join-Path $DevData 'device.local.clixml' }
        if (!(Test-Path -LiteralPath $Credentials -PathType Leaf)) {
            throw 'Encrypted device credentials are missing. Copy the existing device.local.clixml into .local-dev under this Windows account.'
        }
        try {
            $device = Import-Clixml -LiteralPath $Credentials
            if ($device.password -isnot [Security.SecureString] -or $device.key -isnot [Security.SecureString]) {
                throw 'Expected DPAPI-protected credentials.'
            }
            $password = [Net.NetworkCredential]::new('', $device.password).Password
            $key = [Net.NetworkCredential]::new('', $device.key).Password
        } catch {
            throw 'Could not decrypt device credentials. Use the same Windows account and computer that exported the file.'
        }
        if ($device.url -notmatch '^jdbc:postgresql://127\.0\.0\.1:([0-9]{1,5})/etf_loans_device$') {
            throw 'The encrypted configuration must target etf_loans_device on IPv4 loopback.'
        }
        $dbPort = [int]$Matches[1]
        if ($dbPort -lt 1 -or $dbPort -gt 65535 -or !$device.username -or !$password -or
            $key.Length -lt 32 -or $key -ceq $env:ETF_OTP_KEY) {
            throw 'The isolated database credentials or separate development key are invalid.'
        }
        $pg = Resolve-DevTool $PgIsReady 'pg_isready.exe' @((Join-Path $env:ProgramFiles 'PostgreSQL\18\bin\pg_isready.exe'))
        & $pg -q -h 127.0.0.1 -p $dbPort -t 2
        if ($LASTEXITCODE -ne 0) { throw "Isolated PostgreSQL is unavailable on loopback port $dbPort. Check that the installed PostgreSQL Windows service is running." }
        $mavenHome = if ($env:MAVEN_HOME) { Join-Path $env:MAVEN_HOME 'bin\mvn.cmd' }
        $mvn = Resolve-DevTool $Maven 'mvn.cmd' @($mavenHome, (Join-Path $env:LOCALAPPDATA 'Programs\apache-maven-3.9.6\bin\mvn.cmd'))
        if (!$MockOtpCode) { $MockOtpCode = [string](Get-Random -Minimum 100000 -Maximum 1000000) }
        if ($MockOtpCode -cnotmatch '^[0-9]{6}$') { throw 'The local development OTP must contain six digits.' }
        $javaHome = if ($env:JAVA_HOME) { Join-Path $env:JAVA_HOME 'bin\java.exe' }
        $java = Resolve-DevTool $javaHome 'java.exe' @()
        $backend = Join-Path $DevRoot 'etf-loans-backend'
        $jar = Get-DevBackendJar $backend $mvn

        $childEnv = @{
            ETF_DEVICE_DB_URL = $device.url; ETF_DEVICE_DB_USERNAME = $device.username
            ETF_DEVICE_DB_PASSWORD = $password; ETF_DEV_OTP_KEY = $key
            ETF_OTP_MOCK_CODE = $MockOtpCode; ETF_LOCAL_OTP_COOLDOWN_SECONDS = [string]$CooldownSeconds
            CORS_ALLOWED_ORIGINS = 'http://127.0.0.1:8080,http://127.0.0.1:7357'
            SPRING_DATASOURCE_URL = $null; SPRING_DATASOURCE_USERNAME = $null; SPRING_DATASOURCE_PASSWORD = $null
        }
        $previous = @{}
        $arguments = @('-jar', ('"' + $jar + '"'), '--spring.profiles.active=local',
            '--server.address=127.0.0.1', '--server.port=8080',
            '--spring.flyway.enabled=false', '--spring.jpa.hibernate.ddl-auto=validate',
            '--etf.otp.mock-enabled=true', '--etf.demo.enabled=false', '--etf.pan.synthetic-enabled=true',
            '--etf.eligibility.synthetic-enabled=true', "--etf.eligibility.synthetic-scenario=$EligibilityScenario",
            '--etf.loan-pricing.synthetic-enabled=true')
        if ($VerificationScenario -ne 'disabled') {
            $arguments += @('--etf.verification.synthetic-enabled=true', "--etf.verification.synthetic-scenario=$VerificationScenario")
        } else {
            $arguments += '--etf.verification.synthetic-enabled=false'
        }
        $protectedOtp = ConvertFrom-SecureString (ConvertTo-SecureString $MockOtpCode -AsPlainText -Force)
        $deadline = [DateTime]::UtcNow.AddSeconds($StartupTimeoutSeconds)
        $startupLog = Join-Path $DevData 'backend.out.log'
        for ($startup = 1; ; $startup++) {
            try {
                foreach ($name in $childEnv.Keys) {
                    $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
                    [Environment]::SetEnvironmentVariable($name, $childEnv[$name], 'Process')
                }
                if (Test-DevPort) { throw 'Port 8080 already has a listener. No backend was launched.' }
                for ($attempt = 1; $attempt -le 2; $attempt++) {
                    try {
                        $process = Start-Process -WindowStyle Hidden -PassThru -FilePath $java `
                            -ArgumentList $arguments -WorkingDirectory $backend `
                            -RedirectStandardOutput $startupLog `
                            -RedirectStandardError (Join-Path $DevData 'backend.err.log')
                        if (!$process) { throw 'Windows did not return a backend process.' }
                        break
                    } catch {
                        if ($attempt -eq 2 -or (Test-DevPort)) { throw }
                        Write-Warning 'Windows could not start the Java process. Retrying once.'
                    }
                }
            } finally {
                foreach ($name in $previous.Keys) {
                    [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
                }
            }
            $healthy = $false
            if (!$process.HasExited) {
                @{workspace=$DevRoot; pid=$process.Id; executable=$java; started=$process.StartTime.ToUniversalTime().Ticks.ToString()
                    mockOtp=$protectedOtp; providerConfiguration=2; eligibilityScenario=$EligibilityScenario;
                    verificationScenario=$VerificationScenario} |
                    ConvertTo-Json | Set-Content -LiteralPath $DevState
                do {
                    if ($process.HasExited) { break }
                    if (Test-DevHealth) { $healthy = $true; break }
                    Start-Sleep -Seconds 1
                } while ([DateTime]::UtcNow -lt $deadline)
            }
            if ($healthy) { break }
            if (!$process.HasExited) {
                throw "Workspace backend did not become healthy before the timeout. Inspect $DevData\backend.out.log and backend.err.log."
            }
            $process.WaitForExit()
            if (Test-Path -LiteralPath $DevState) { Remove-Item -LiteralPath $DevState }
            if (!(Select-String -LiteralPath $startupLog -Pattern 'the database system is in recovery mode' -Quiet)) {
                throw "Workspace backend exited before health was available (exit $($process.ExitCode)). Inspect $DevData\backend.err.log and backend.out.log."
            }
            if ($startup -ge 3) { throw "PostgreSQL repeatedly entered recovery during startup. See $startupLog." }
            Write-Warning 'PostgreSQL entered recovery during startup. Waiting for it before retrying.'
            while ([DateTime]::UtcNow -lt $deadline) {
                & $pg -q -h 127.0.0.1 -p $dbPort -t 2
                if ($LASTEXITCODE -eq 0) { break }
                Start-Sleep -Seconds 1
            }
            if ([DateTime]::UtcNow -ge $deadline) {
                throw "PostgreSQL did not finish recovery within the startup timeout. See $startupLog."
            }
        }
        Write-Host "Workspace backend is healthy. Local OTP cooldown: $CooldownSeconds seconds. Eligibility fixture: $EligibilityScenario."
        if (!$HideOtp) { Write-Host "Synthetic development OTP for this session: $MockOtpCode" }
    }
    if (!$SkipPhone) {
        try {
            $adbPath = Get-DevAdb $Adb
            $serial = Get-DevDevice $adbPath $DeviceSerial
            Set-DevReverse $adbPath $serial
            Write-Host "ADB reverse is ready for $serial."
        } catch { Write-Warning $_.Exception.Message }
    }
} finally { $lock.Dispose() }
