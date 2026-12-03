# Offline guard tests for tools\verify.ps1. No Pester, no pwsh-only syntax, no real client/server/coordinator calls.
# Run on Windows PowerShell 5.1 in an isolated scratch copy of tools\:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\verify.tests.ps1
# Writes are confined to a synthetic temp root under this script's directory; they are deleted at the end.
# Side-effecting cmdlets are stubbed with recorders, including for actual rejected verifier invocations.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\verify.guards.ps1"
$verifySource = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'verify.ps1'))
$guardsSource = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'verify.guards.ps1'))

$script:pass = 0
$script:fail = 0
function Assert-True($name, [bool]$ok, $detail = '') {
    if ($ok) { $script:pass++; Write-Host "  [ok  ] $name" }
    else { $script:fail++; Write-Host "  [FAIL] $name $detail" }
}
function Assert-Throws($name, [scriptblock]$body, [string]$match = '') {
    try {
        & $body | Out-Null
        Assert-True $name $false 'did not throw'
    } catch {
        $msg = $_.Exception.Message
        $ok = [string]::IsNullOrEmpty($match) -or $msg -like "*$match*"
        Assert-True $name $ok $(if (-not $ok) { "unexpected message: $msg" })
    }
}

# Synthetic scratch root: all harness file writes go here. The try/finally around the whole harness below
# guarantees removal even on an unexpected terminating failure, and only this generated root is ever deleted.
$script:scratch = Join-Path $PSScriptRoot ('verify-tests-scratch-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[IO.Directory]::CreateDirectory($script:scratch) | Out-Null
function Write-Synthetic($name, $text) {
    [IO.File]::WriteAllText((Join-Path $script:scratch $name), $text, (New-Object Text.UTF8Encoding $false))
}
function Assert-ScratchCleaned {
    Assert-True 'synthetic temp root removed' (-not [IO.Directory]::Exists($script:scratch))
}

# ---- stub side-effecting cmdlets. Any call is recorded; zero is required for rejected invocations.
$script:calls = New-Object System.Collections.ArrayList
function Start-Process { [void]$script:calls.Add('start'); throw 'side effect: Start-Process' }
function Stop-Process { [void]$script:calls.Add('kill'); throw 'side effect: Stop-Process' }
function Get-NetTCPConnection { [void]$script:calls.Add('net'); throw 'side effect: Get-NetTCPConnection' }
function Get-NetUDPEndpoint { [void]$script:calls.Add('net'); throw 'side effect: Get-NetUDPEndpoint' }
function Get-CimInstance { [void]$script:calls.Add('wmi'); throw 'side effect: Get-CimInstance' }
function Get-Process { [void]$script:calls.Add('getproc'); throw 'side effect: Get-Process' }
function Resolve-Path { [void]$script:calls.Add('resolvepath'); throw 'side effect: Resolve-Path' }
function New-Item { [void]$script:calls.Add('write'); throw 'side effect: New-Item' }
function Set-Content { [void]$script:calls.Add('write'); throw 'side effect: Set-Content' }
function Remove-Item { [void]$script:calls.Add('delete'); throw 'side effect: Remove-Item' }
function Add-Content { [void]$script:calls.Add('write'); throw 'side effect: Add-Content' }
function Out-File { [void]$script:calls.Add('write'); throw 'side effect: Out-File' }
function Copy-Item { [void]$script:calls.Add('write'); throw 'side effect: Copy-Item' }
function Move-Item { [void]$script:calls.Add('write'); throw 'side effect: Move-Item' }
function Test-Path { [void]$script:calls.Add('fs'); return $false }
function Get-ChildItem { [void]$script:calls.Add('fs'); return @() }
function Get-Content { [void]$script:calls.Add('fs'); return @() }
function Push-Location { [void]$script:calls.Add('fs'); throw 'side effect: Push-Location' }
function Pop-Location { [void]$script:calls.Add('fs'); throw 'side effect: Pop-Location' }

function Reset-Calls { $script:calls.Clear() }
function Assert-NoSideEffects($name, $expectedMessage = '') {
    $ok = ($script:calls.Count -eq 0)
    $detail = "calls: $($script:calls -join ',')"
    if ($expectedMessage) {
        $ok = $ok -and ($script:lastVerifyMessage -like "*$expectedMessage*")
        $detail += "; message: $script:lastVerifyMessage"
    }
    Assert-True $name $ok $detail
    Reset-Calls
}
function Select-Test($only, [bool]$skipClient = $false, [bool]$skipSelf = $false, [bool]$online = $false) {
    $c = Get-VerifyCatalog
    return Resolve-VerifySelection -Only $only -SkipClient $skipClient -SkipSelfPlay $skipSelf -AllowOnline $online `
        -ClientRecipes $c.Client -SelfPlayRecipes $c.SelfPlay -OnlineRecipes $c.Online
}

# A real verifier invocation in the synthetic root: source is copied verbatim except its trailing exit statements
# (replaced with a throw so a bug cannot terminate the test host). Guards are copied; layout is replaced by a stub.
Write-Synthetic 'verify.guards.ps1' ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'verify.guards.ps1')))
Write-Synthetic 'layout.ps1' '$Root = "C:\scratch-root"; $Dist = $false; $JavaExe = "java"; $ServerCp = "cp"; $GuiDir = "C:\scratch-root\gui"'
$testableSource = [regex]::Replace($verifySource, '(?m)^exit\s.*$', "throw 'VERIFY_EXIT_REACHED'")
Write-Synthetic 'verify-under-test.ps1' $testableSource
function Invoke-VerifyRejected($name, [hashtable]$named, [string]$expectedMessage) {
    Reset-Calls
    $script:lastVerifyMessage = ''
    try {
        & (Join-Path $script:scratch 'verify-under-test.ps1') @named | Out-Null
        Assert-True $name $false 'verifier did not reject the selection'
    } catch {
        $script:lastVerifyMessage = $_.Exception.Message
        $ok = $script:lastVerifyMessage -like "*$expectedMessage*"
        Assert-True $name $ok "unexpected message: $script:lastVerifyMessage"
    }
    Assert-NoSideEffects "$name (zero starts/kills/writes/network)" $expectedMessage
}

try {
Write-Host '== actual rejected verifier invocations (side-effecting cmdlets stubbed)'
Invoke-VerifyRejected 'empty -Only with -SkipClient' @{ SkipClient = $true } 'explicit -Only'
Invoke-VerifyRejected 'empty -Only with no switches' @{} 'explicit -Only'
Invoke-VerifyRejected 'unknown recipe name' @{ Only = 'bogus' } 'unknown recipe'
Invoke-VerifyRejected 'mixed local + online' @{ Only = 'nc,sp-online' } '-AllowOnline'
Invoke-VerifyRejected 'fully skipped selection' @{ Only = 'nc'; SkipClient = $true; SkipSelfPlay = $true } 'ran no recipes'
Invoke-VerifyRejected 'online recipe without opt-in' @{ Only = 'sp-social' } '-AllowOnline'

Write-Host '== pure selection guards'
Assert-Throws 'bare -SkipClient is rejected' { Select-Test @() -skipClient $true } 'explicit -Only'
Assert-NoSideEffects 'bare -SkipClient starts/kills/writes nothing'
$s = Select-Test 'nc,bolt'
Assert-True 'client recipes preserved' (@($s.Client).Count -eq 2 -and $s.Client -contains 'nc' -and $s.Client -contains 'bolt')
Assert-True 'comma string is split' (@($s.Recipes).Count -eq 2)
$s = Select-Test @('sp-queues', 'sp-Standard') -skipClient $true
Assert-True '-SkipClient keeps explicitly selected local selfplay recipes' (@($s.SelfPlay).Count -eq 2 -and $s.SelfPlay -contains 'sp-queues')
$s = Select-Test 'fd-newdeck' -skipSelf $true
Assert-True '-SkipSelfPlay keeps explicitly selected client recipe' (@($s.Client).Count -eq 1 -and $s.Client[0] -eq 'fd-newdeck')
$s = Select-Test 'sp-online,sp-accounts' -online $true
Assert-True '-AllowOnline permits explicit online recipes' (@($s.SelfPlay).Count -eq 2 -and $s.Online -contains 'sp-online')
Assert-NoSideEffects 'pure selection decisions are side-effect free'

Write-Host '== path canonicalisation and fresh data dir'
$base = 'C:\checkout\tools'
Assert-True 'relative path resolves against supplied PS location' (
    (Resolve-VerifyPath -Path '..\data' -Base $base) -eq 'C:\checkout\data')
Assert-True 'relative Out resolves against supplied PS location' (
    (Resolve-VerifyPath -Path 'verify-out' -Base $base) -eq 'C:\checkout\tools\verify-out')
Assert-True 'absolute path works with no base' (
    (Resolve-VerifyPath -Path 'D:\runs\verify' -Base '') -eq 'D:\runs\verify')
Assert-Throws 'empty base rejects a relative path' { Resolve-VerifyPath -Path 'x' -Base '' } 'filesystem location base is required'
Assert-True 'default data dir is under this run''s Out' (
    (Resolve-VerifyDataPath -DataDir '' -Out 'C:\runs\verify-1' -CliBase $base) -eq 'C:\runs\verify-1\data')
Assert-True 'explicit data dir is honoured' (
    (Resolve-VerifyDataPath -DataDir '..\data' -Out 'C:\runs\verify-1' -CliBase $base) -eq 'C:\checkout\data')
Assert-Throws 'missing Out with no DataDir is rejected' { Resolve-VerifyDataPath -DataDir '' -Out '' -CliBase $base } '-Out is required'
Assert-True 'unique default output uses stamp + suffix' (
    (Resolve-VerifyRunOut -Out '' -CliBase $base -DefaultBase $base -Stamp '20260101-000000' -Unique 'ab12cd34') -eq 'C:\checkout\tools\verify-20260101-000000-ab12cd34')
Assert-True 'explicit Out uses CLI base, not default base' (
    (Resolve-VerifyRunOut -Out '..\run' -CliBase $base -DefaultBase 'C:\other\out' -Stamp 's' -Unique 'u') -eq 'C:\checkout\run')
# Real distinct .NET CWD vs simulated PowerShell location: resolution must follow the supplied PS location.
$oldCwd = [IO.Directory]::GetCurrentDirectory()
try {
    [IO.Directory]::SetCurrentDirectory($script:scratch)
    $cwdResolved = Resolve-VerifyPath -Path 'relative' -Base $base
} finally {
    [IO.Directory]::SetCurrentDirectory($oldCwd)
}
Assert-True 'distinct .NET CWD does not change PS-location resolution' ($cwdResolved -eq 'C:\checkout\tools\relative')
Assert-Throws 'empty default base is rejected' { Resolve-VerifyRunOut -Out '' -CliBase $base -DefaultBase '' -Stamp 's' -Unique 'u' } 'default output base is required'
Assert-True 'empty explicit data dir passes freshness' (Test-VerifyDataDirFresh -Path 'D:\tmp\empty' -Entries @())
Assert-Throws 'profile.json rejects freshness' { Test-VerifyDataDirFresh -Path 'C:\players\data' -Entries @('profile.json') } 'not fresh'
Assert-Throws 'hidden entry rejects freshness' { Test-VerifyDataDirFresh -Path 'C:\players\data' -Entries @('.git') } 'not fresh'
Assert-Throws 'subdirectory rejects freshness' { Test-VerifyDataDirFresh -Path 'C:\players\data' -Entries @('decks') } 'not fresh'
Assert-Throws 'preferences.json rejects freshness' { Test-VerifyDataDirFresh -Path 'C:\players\data' -Entries @('preferences.json') } 'not fresh'
Assert-True 'generated data dir passes' (Test-VerifyDataDirFresh -Path 'C:\runs\verify-1\data' -Entries @('whatever') -GeneratedByThisRun $true)
Assert-NoSideEffects 'path/freshness decisions are pure'

Write-Host '== owned-process cleanup cannot touch a foreign process'
$ownedHandle = [pscustomobject]@{ HasExited = $false; StartTime = [datetime]'2026-01-01 12:00:00'; Id = 111 }
$foreignHandle = [pscustomobject]@{ HasExited = $false; StartTime = [datetime]'2026-01-01 12:00:00'; Id = 111 }
$exitedHandle = [pscustomobject]@{ HasExited = $true; StartTime = [datetime]'2026-01-01 12:00:00'; Id = 222 }
$reusedHandle = [pscustomobject]@{ HasExited = $false; StartTime = [datetime]'2026-01-01 12:05:00'; Id = 111 }
$kills = New-Object System.Collections.ArrayList
$killAction = { param($h) [void]$kills.Add($h.Id) }
Assert-True 'foreign Process object is not owned' (-not (Test-IsOwnedProcessHandle -Handle $foreignHandle -Owned @($ownedHandle)))
$r = Stop-OwnedProcessHandle -Handle $foreignHandle -Owned @($ownedHandle) -ExpectedStart $ownedHandle.StartTime -KillAction $killAction
Assert-True 'foreign handle is not killed' ($r -eq $false -and $kills.Count -eq 0)
$r = Stop-OwnedProcessHandle -Handle $exitedHandle -Owned @($exitedHandle) -ExpectedStart $ownedHandle.StartTime -KillAction $killAction
Assert-True 'already-exited owned handle is not killed' ($r -eq $false -and $kills.Count -eq 0)
$r = Stop-OwnedProcessHandle -Handle $reusedHandle -Owned @($reusedHandle) -ExpectedStart $ownedHandle.StartTime -KillAction $killAction
Assert-True 'PID reuse (StartTime changed) is not killed' ($r -eq $false -and $kills.Count -eq 0)
$r = Stop-OwnedProcessHandle -Handle $ownedHandle -Owned @($ownedHandle, $foreignHandle) -ExpectedStart $ownedHandle.StartTime -KillAction $killAction
Assert-True 'owned live handle is killed once' ($r -eq $true -and $kills.Count -eq 1 -and $kills[0] -eq 111)
Assert-True 'guards kill only via the held Process handle' ($guardsSource -match '\$Handle\.Kill\(\)')
Assert-NoSideEffects 'ownership decisions call no side-effecting cmdlet'

Write-Host '== verify.ps1 static source checks'
$source = $verifySource
$guardAt = $source.IndexOf('Resolve-VerifySelection -Only $Only')
$layoutAt = $source.IndexOf('. "$PSScriptRoot\layout.ps1"')
$firstDir = $source.IndexOf('New-Item -ItemType Directory')
$firstStart = $source.IndexOf('Start-Process ')
$firstNet = $source.IndexOf('Get-NetTCPConnection -LocalPort')
$firstClientCheck = $source.IndexOf('$foreignClient = @(Get-Process MTGA')
$firstFresh = $source.IndexOf('Test-VerifyDataDirFresh -Path $DataDir')
$firstBuild = $source.IndexOf('& "$root\tools\gen-protos.ps1"')
$firstClassCheck = $source.IndexOf('if (-not $Dist -and -not $BuildServer')
$outCheckAt = $source.IndexOf("if (Test-Path `$Out) { throw")
$outResolveAt = $source.IndexOf('Resolve-VerifyRunOut -Out $Out')
$logFileAt = $source.IndexOf('-logFile')
Assert-True 'selection guard precedes layout dot-source' ($guardAt -ge 0 -and $layoutAt -gt $guardAt)
Assert-True 'selection guard precedes directory creation' ($firstDir -gt $guardAt)
Assert-True 'selection guard precedes process start' ($firstStart -gt $guardAt)
Assert-True 'existing-client check precedes directory creation' ($firstClientCheck -ge 0 -and $firstClientCheck -lt $firstDir)
Assert-True 'occupied-port check precedes directory creation' ($firstNet -ge 0 -and $firstNet -lt $firstDir)
Assert-True 'data freshness precedes directory creation' ($firstFresh -ge 0 -and $firstFresh -lt $firstDir)
Assert-True 'missing class checked before any mutation' ($firstClassCheck -ge 0 -and $firstClassCheck -lt $firstDir)
Assert-True 'canonical Out is resolved then checked before mutation' ($outResolveAt -ge 0 -and $outResolveAt -lt $outCheckAt -and $outCheckAt -lt $firstDir)
Assert-True 'CLI paths canonicalised via PowerShell location' ($source -match '\$psLocation = \(Get-Location\)\.ProviderPath' -and $source -match 'Resolve-VerifyDataPath -DataDir \$DataDir -Out \$Out -CliBase \$psLocation')
Assert-True 'build follows directory creation' ($firstBuild -gt $firstDir)
Assert-True 'no broad Stop-Ours helper remains' ($source -notmatch 'Stop-Ours')
Assert-True 'no Stop-Process by id remains' ($source -notmatch 'Stop-Process ')
Assert-True 'no java commandline discovery/kill remains' ($source -notmatch "Name='java\.exe'")
Assert-True 'no shared normal-play data default remains' ($source -notmatch 'Split-Path \$Client -Parent')
Assert-True 'no user-wide LocalLow log access remains' ($source -notmatch 'USERPROFILE\\AppData\\LocalLow')
Assert-True 'Unity logFile is a recipe-local path' ($logFileAt -ge 0 -and $source.Contains('"-logFile `"$playerLog`"'))
Assert-True 'AllowOnline parameter is declared' ($source -match '\[switch\]\$AllowOnline')
Assert-NoSideEffects 'static source checks are pure'

} finally {
    $name = Split-Path $script:scratch -Leaf
    $underRoot = (Split-Path $script:scratch -Parent).TrimEnd('\') -eq ([IO.Path]::GetFullPath($PSScriptRoot)).TrimEnd('\')
    if ($name -like 'verify-tests-scratch-*' -and $underRoot -and [IO.Directory]::Exists($script:scratch)) {
        try { [IO.Directory]::Delete($script:scratch, $true) } catch { }
    }
    Assert-ScratchCleaned
    Write-Host ''
    Write-Host "GUARD TESTS: $script:pass passed, $script:fail failed"
    if ($script:fail) { exit 1 }
}
