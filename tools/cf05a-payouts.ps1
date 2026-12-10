#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Approve','Submit','Reconcile','ReconcileAll')][string]$Action,
    [guid]$Borrower = [guid]::Empty,
    [guid]$Application = [guid]::Empty,
    [ValidateSet(5432,55450)][int]$Port = 55450,
    [string]$WorkerCredentialFile
)

$ErrorActionPreference = 'Stop'
if ($Action -ne 'ReconcileAll' -and ($Borrower -eq [guid]::Empty -or $Application -eq [guid]::Empty)) {
    throw 'Supply a fixture borrower and application.'
}
$root = Split-Path -Parent $PSScriptRoot
$classes = Join-Path $root 'etf-loans-backend/target/classes'
$libs = Join-Path $root '.local-dev/qa07a/owner/BOOT-INF/lib'
$java = Join-Path $env:JAVA_HOME 'bin/java.exe'
$javac = Join-Path $env:JAVA_HOME 'bin/javac.exe'
if (!(Test-Path (Join-Path $classes 'com/etfloans/backend/service/CashfreeSandboxPayouts.class')) -or !(Test-Path $libs)) {
    throw 'Compile the backend and prepare the existing BE-07 operator libraries first.'
}
$operator = if ($Action -eq 'Approve') { & (Join-Path $PSScriptRoot 'qa08c-credentials.ps1') -Action Get -Role operator }
$worker = if ($Action -ne 'Approve') {
    if (!$WorkerCredentialFile) { throw 'Supply the DPAPI-protected fixture worker credential file.' }
    $file = Get-Item -LiteralPath $WorkerCredentialFile
    if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Fixture worker credentials must be stored in a private local file.'
    }
    $acl = Get-Acl -LiteralPath $file.FullName
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $readers = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) |
        Where-Object AccessControlType -eq Allow | ForEach-Object IdentityReference | Select-Object -ExpandProperty Value -Unique)
    if ($readers.Count -ne 1 -or $readers[0] -ne $identity) { throw 'Fixture worker credential ACL is not private.' }
    $credential = Import-Clixml -LiteralPath $file.FullName
    if ($credential -isnot [PSCredential] -or $credential.UserName -cne 'cf05a_payout_worker') { throw 'Invalid fixture worker credential.' }
    $credential
}
$priorPassword = $env:BE07_OPERATOR_PASSWORD
$priorWorkerPassword = $env:CF05A_WORKER_PASSWORD
$priorPort = $env:CF05A_FIXTURE_PORT
$operatorClasses = Join-Path $root ('etf-loans-backend/target/cf05a-operator-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $operatorClasses | Out-Null
& $javac -cp "$classes;$libs/*" -d $operatorClasses (Join-Path $PSScriptRoot 'OperateBe07.java') (Join-Path $PSScriptRoot 'OperateCf05a.java')
if ($LASTEXITCODE -ne 0) { throw 'CF-05A operator compilation failed.' }
try {
    $env:BE07_OPERATOR_PASSWORD = if ($operator) { $operator.GetNetworkCredential().Password }
    $env:CF05A_WORKER_PASSWORD = if ($worker) { $worker.GetNetworkCredential().Password }
    $env:CF05A_FIXTURE_PORT = "$Port"
    $arguments = if ($Action -eq 'ReconcileAll') { @('--cf05a','reconcile-all') }
        else { @('--cf05a',$Action.ToLowerInvariant(),"$Borrower","$Application") }
    $run = {
        & $java -cp "$operatorClasses;$classes;$libs/*" OperateCf05a @arguments
        if ($LASTEXITCODE -ne 0) { throw "CF-05A operator command failed (exit $LASTEXITCODE)." }
    }.GetNewClosure()
    if ($Action -eq 'Approve') { & $run }
    else { & (Join-Path $PSScriptRoot 'provider-credentials.ps1') -Action Load -Product CashfreePayouts -Run $run }
} finally {
    $env:BE07_OPERATOR_PASSWORD = $priorPassword
    $env:CF05A_WORKER_PASSWORD = $priorWorkerPassword
    $env:CF05A_FIXTURE_PORT = $priorPort
}
