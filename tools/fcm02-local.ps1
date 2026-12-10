#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Test','Run')][string]$Action,
    [switch]$FullRegression,
    [switch]$LiveFirebase,
    [ValidateRange(0,7)][int]$ReminderDays
)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Use Windows PowerShell 5.1.' }
if (($Action -eq 'Test' -and ($LiveFirebase -or $PSBoundParameters.ContainsKey('ReminderDays'))) -or
    ($Action -eq 'Run' -and $FullRegression)) {
    throw 'Live Firebase and reminder timing apply only to Run. FullRegression applies only to Test.'
}

function Read-FixturePassword([ValidateSet('owner','runtime')][string]$Role) {
    $value = & wsl.exe -d Ubuntu -- bash -c "cat ~/.cache/etf-fcm02-fixture/$Role"
    if ($LASTEXITCODE -ne 0 -or $value -cnotmatch '^[a-f0-9]{64}$') { throw 'Disposable fixture login is unavailable.' }
    $value
}

$root = Split-Path -Parent $PSScriptRoot
$backend = Join-Path $root 'etf-loans-backend'
$saved = @{}
function Set-ScopedVariable([string]$Name, [string]$Value) {
    $saved[$Name] = [Environment]::GetEnvironmentVariable($Name, 'Process')
    [Environment]::SetEnvironmentVariable($Name, $Value, 'Process')
}

Push-Location $backend
try {
    if ($Action -eq 'Test') {
        Set-ScopedVariable 'ETF_FCM02_VERIFY' 'true'
        Set-ScopedVariable 'FCM02_OWNER_PASSWORD' (Read-FixturePassword owner)
        Set-ScopedVariable 'FCM02_RUNTIME_PASSWORD' (Read-FixturePassword runtime)
        foreach ($otherFixture in 'ETF_PHASE02_POSTGRES','ETF_BE01_MIGRATION_URL','ETF_BE03_MIGRATION_URL',
            'ETF_BE09_POSTGRES_URL','ETF_CF05A_VERIFY') {
            Set-ScopedVariable $otherFixture $null
        }
        # Use the existing Mockito dependency's agent rather than attaching a new JVM on Windows.
        [xml]$project = Get-Content -Raw -LiteralPath 'pom.xml'
        $bootVersion = $project.project.parent.version
        $mavenCache = Join-Path $env:USERPROFILE '.m2/repository'
        [xml]$bom = Get-Content -Raw -LiteralPath (Join-Path $mavenCache "org/springframework/boot/spring-boot-dependencies/$bootVersion/spring-boot-dependencies-$bootVersion.pom")
        $agentVersion = $bom.project.properties.'byte-buddy.version'
        $agent = Join-Path $mavenCache "net/bytebuddy/byte-buddy-agent/$agentVersion/byte-buddy-agent-$agentVersion.jar"
        if (!(Test-Path -LiteralPath $agent)) { throw 'Resolve the existing Maven test dependencies before running the fixture tests.' }
        Set-ScopedVariable 'MAVEN_OPTS' "$env:MAVEN_OPTS -javaagent:`"$agent`""
        $testArguments = if ($FullRegression) { '' } else { '-Dtest=Fcm02PostgresTests,FirebaseMessagingConfigurationTests,PushDeviceHttpTests' }
        $log = Join-Path $root '.local-dev/fcm02-v11-backend-tests.log'
        & cmd.exe /d /c "mvn -o -B test -DforkCount=0 $testArguments > `"$log`" 2>&1"
        $code = $LASTEXITCODE
        Select-String -Path $log -Pattern '^\[(INFO|WARNING|ERROR)\] (Tests run:|BUILD |Successfully applied)' |
            Select-Object -Last 12 | ForEach-Object Line
        if ($code -ne 0) { throw "Disposable backend tests failed. See $log." }
        return
    }

    $jar = Join-Path $backend 'target/etf-loans-backend-1.0.0.jar'
    if (!(Test-Path -LiteralPath $jar)) { throw 'Package the backend JAR with Maven before running the disposable API.' }
    Set-ScopedVariable 'SPRING_DATASOURCE_PASSWORD' (Read-FixturePassword runtime)
    Set-ScopedVariable 'ETF_DEV_OTP_KEY' ([Guid]::NewGuid().ToString('N') + [Guid]::NewGuid().ToString('N'))
    Set-ScopedVariable 'ETF_OTP_MOCK_CODE' '123456'
    Set-ScopedVariable 'ETF_FIREBASE_ENABLED' 'false'
    $days = if ($PSBoundParameters.ContainsKey('ReminderDays')) { $ReminderDays } else { -1 }
    Set-ScopedVariable 'ETF_PUSH_REMINDER_DAYS' "$days"
    $java = Join-Path $env:JAVA_HOME 'bin/java.exe'
    $arguments = @('-Xmx384m', '-jar', $jar,
        '--spring.profiles.active=local', '--server.address=127.0.0.1', '--server.port=8091',
        '--spring.datasource.url=jdbc:postgresql://127.0.0.1:55451/etf_cf05a_fixture',
        '--spring.datasource.username=fcm02_runtime', '--spring.flyway.enabled=false',
        '--spring.jpa.hibernate.ddl-auto=validate', '--spring.jpa.show-sql=false',
        '--app.cors.allowed-origins=http://127.0.0.1:7369', '--debug=false',
        '--logging.level.root=INFO', '--logging.level.org.springframework.web=INFO',
        '--logging.level.com.etfloans=INFO', '--logging.level.org.springframework.security=WARN',
        '--etf.push.enabled=true', '--etf.demo.enabled=false',
        '--etf.pan.synthetic-enabled=true', '--etf.eligibility.synthetic-enabled=true',
        '--etf.loan-pricing.synthetic-enabled=true', '--etf.verification.synthetic-enabled=true',
        '--etf.loan-acceptance.synthetic-enabled=true', '--etf.loan-servicing.synthetic-enabled=true',
        '--etf.payments.synthetic-enabled=true')
    $start = {
        & $java @arguments
        if ($LASTEXITCODE -ne 0) { throw "Disposable API exited with code $LASTEXITCODE." }
    }.GetNewClosure()
    $credentials = Join-Path $PSScriptRoot 'provider-credentials.ps1'
    & $credentials -Action Load -Product FirebasePushKeys -Run {
        if ($LiveFirebase) { & $credentials -Action Load -Product FirebaseAdmin -Run $start }
        else { & $start }
    }
} finally {
    Pop-Location
    foreach ($name in $saved.Keys) {
        [Environment]::SetEnvironmentVariable($name, $saved[$name], 'Process')
    }
}
