# Pure helpers for tools\verify.ps1 and tools\verify.tests.ps1.
# This file must stay free of process, network and filesystem side effects: every input is supplied by the caller,
# so a rejected recipe selection cannot start, kill, write or contact anything. PowerShell 5.1 compatible.

# Static recipe catalogue. The client names must match the $recipes keys in verify.ps1; the SelfPlay names must
# match the Run-* dispatch in its "run" section. Online recipes mutate coordinator state (live or local) and
# are only selectable with -AllowOnline.
function Get-VerifyCatalog {
    $client = @('nc', 'bolt', 'bolt-arrow', 'station', 'topreveal', 'battle', 'block', 'bf', 'et', 'nf',
                'fd-loop', 'fd-newdeck', 'fd-delete', 'fd-import')
    $selfPlay = @('sp-default', 'sp-Standard', 'sp-Pioneer', 'sp-Modern', 'sp-Brawl', 'sp-Legacy', 'sp-Vintage',
                  'sp-Pauper', 'sp-Premodern', 'sp-pvp', 'sp-pvp-concede', 'sp-peer', 'sp-online', 'sp-ranked',
                  'sp-accounts', 'sp-social', 'sp-profile', 'sp-queues')
    $online = @('sp-online', 'sp-ranked', 'sp-accounts', 'sp-social')
    return [pscustomobject]@{ Client = $client; SelfPlay = $selfPlay; Online = $online }
}

# Normalise -Only (PowerShell -File passes "a,b" as one string), reject everything that is not an explicitly
# named local recipe unless -AllowOnline was given. Throws before the caller may do any work.
function Resolve-VerifySelection {
    param(
        [string[]]$Only,
        [bool]$SkipClient,
        [bool]$SkipSelfPlay,
        [bool]$AllowOnline,
        [string[]]$ClientRecipes,
        [string[]]$SelfPlayRecipes,
        [string[]]$OnlineRecipes
    )
    $names = New-Object System.Collections.ArrayList
    foreach ($item in @($Only)) {
        if ([string]::IsNullOrEmpty($item)) { continue }
        foreach ($part in ($item -split ',')) {
            $p = $part.Trim()
            if ($p -and -not $names.Contains($p)) { [void]$names.Add($p) }
        }
    }
    if ($names.Count -eq 0) {
        throw "verify.ps1: an explicit -Only <recipe[,recipe...]> is required. Bare -SkipClient/-SkipSelfPlay selects nothing. Use -Only <name> (see the recipe list in tools\verify.ps1)."
    }
    $valid = @($ClientRecipes) + @($SelfPlayRecipes)
    $unknown = @($names | Where-Object { $valid -notcontains $_ })
    if ($unknown.Count -gt 0) {
        throw "verify.ps1: unknown recipe name(s): $($unknown -join ', '). Valid recipes: $($valid -join ', ')"
    }
    if (-not $AllowOnline) {
        $blocked = @($names | Where-Object { $OnlineRecipes -contains $_ })
        if ($blocked.Count -gt 0) {
            throw "verify.ps1: recipe(s) $($blocked -join ', ') contact the live coordinator and may change shared data. Re-run with -AllowOnline to opt in."
        }
    }
    $client = @($names | Where-Object { $ClientRecipes -contains $_ })
    $self = @($names | Where-Object { $SelfPlayRecipes -contains $_ })
    if ($SkipClient) { $client = @() }
    if ($SkipSelfPlay) { $self = @() }
    $run = @($client) + @($self)
    if ($run.Count -eq 0) {
        throw 'verify.ps1: the selection ran no recipes (-SkipClient/-SkipSelfPlay excluded everything).'
    }
    return [pscustomobject]@{ Recipes = $run; Client = $client; SelfPlay = $self; Online = @($names | Where-Object { $OnlineRecipes -contains $_ }) }
}

# Canonicalise a path against a supplied PowerShell filesystem location base (Get-Location.ProviderPath), never
# against the .NET process CWD, which may differ. Absolute paths need no base. A relative path with no base is
# rejected rather than silently resolved against the process CWD.
function Resolve-VerifyPath {
    param([string]$Path, [string]$Base)
    if ([string]::IsNullOrEmpty($Path)) { throw 'verify.ps1: a path is required.' }
    if ([IO.Path]::IsPathRooted($Path)) { return [IO.Path]::GetFullPath($Path) }
    if ([string]::IsNullOrEmpty($Base)) { throw 'verify.ps1: a PowerShell filesystem location base is required for a relative path.' }
    return [IO.Path]::GetFullPath((Join-Path $Base $Path))
}

# Run output path decision (pure). Explicit -Out is canonicalised against the caller's PowerShell filesystem
# location ($CliBase); a default run lives under the existing default base ($DefaultBase) with a unique suffix.
# The caller checks existence on the CANONICAL path actually returned, not on the raw argument.
function Resolve-VerifyRunOut {
    param([string]$Out, [string]$CliBase, [string]$DefaultBase, [string]$Stamp, [string]$Unique)
    if (-not [string]::IsNullOrEmpty($Out)) {
        return Resolve-VerifyPath -Path $Out -Base $CliBase
    }
    if ([string]::IsNullOrEmpty($DefaultBase)) { throw 'verify.ps1: a default output base is required.' }
    if ([string]::IsNullOrEmpty($Stamp) -or [string]::IsNullOrEmpty($Unique)) { throw 'verify.ps1: a stamp and unique suffix are required for the default output path.' }
    return Resolve-VerifyPath -Path "verify-$Stamp-$Unique" -Base $DefaultBase
}

# Pure path decision: an explicit -DataDir is canonicalised against the caller's PowerShell filesystem location;
# otherwise the data dir lives under this run's -Out folder. Never falls back to normal-play shared data.
function Resolve-VerifyDataPath {
    param([string]$DataDir, [string]$Out, [string]$CliBase)
    if (-not [string]::IsNullOrEmpty($DataDir)) { return Resolve-VerifyPath -Path $DataDir -Base $CliBase }
    if ([string]::IsNullOrEmpty($Out)) { throw 'verify.ps1: -Out is required when -DataDir is not supplied (isolated data must live under this run''s output).' }
    return (Join-Path $Out 'data')
}

# Client recipes delete preferences.json and clean decks. A fresh explicit -DataDir must be absent or truly empty:
# no files (visible or hidden), no subdirectories, no profile.json. The caller supplies the observed entry count
# and names; only this function decides. A default dir created by this run is fresh by construction.
function Test-VerifyDataDirFresh {
    param([string]$Path, [string[]]$Entries, [bool]$GeneratedByThisRun = $false)
    if ($GeneratedByThisRun) { return $true }
    if (@($Entries).Count -gt 0) {
        throw "verify.ps1: -DataDir '$Path' is not fresh: contains $(@($Entries).Count) entry/entries ($((@($Entries) | Select-Object -First 5) -join ', ')). Client recipes delete preferences and clean decks; use a new empty -DataDir or omit it for an isolated dir under -Out."
    }
    return $true
}

# Reference-identity check: a handle is owned only if it is the very object Start-Process -PassThru returned.
# A different Process object with the same PID (a reused PID) is never treated as ours.
function Test-IsOwnedProcessHandle {
    param($Handle, [object[]]$Owned)
    if ($null -eq $Handle) { return $false }
    foreach ($o in @($Owned)) {
        if ([object]::ReferenceEquals($o, $Handle)) { return $true }
    }
    return $false
}

# Stop only an owned, still-live handle. Killing goes through the Process instance (Kill()), not Stop-Process -Id:
# the held handle keeps the OS process object alive so its PID cannot be reused underneath us. StartTime is
# re-checked as a second guard. -KillAction lets offline tests observe the kill without a real process.
function Stop-OwnedProcessHandle {
    param($Handle, [object[]]$Owned, [datetime]$ExpectedStart = [datetime]::MinValue, [scriptblock]$KillAction = $null)
    if (-not (Test-IsOwnedProcessHandle -Handle $Handle -Owned $Owned)) { return $false }
    try {
        if ($Handle.HasExited) { return $false }
        if ($ExpectedStart -ne [datetime]::MinValue -and $Handle.StartTime -ne $ExpectedStart) { return $false }
    } catch { return $false }
    try {
        if ($KillAction) { & $KillAction $Handle } else { $Handle.Kill() }
    } catch {
        # A process that exited between the HasExited check and Kill() is already gone; nothing else to do.
        return $false
    }
    return $true
}
