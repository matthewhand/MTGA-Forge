param([Parameter(Mandatory=$true)][string]$FixtureRoot)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\project-origin.ps1"

function Assert-Equal($Actual, $Expected, [string]$Why) {
    if ($Actual -cne $Expected) { throw "Fixture mismatch: $Why" }
}

if (Test-Path -LiteralPath $FixtureRoot) { throw 'Specify a new fixture directory.' }
New-Item -ItemType Directory -Path $FixtureRoot | Out-Null
$repo = Join-Path $FixtureRoot 'wrapper'
$data = Join-Path $FixtureRoot 'data'
New-Item -ItemType Directory -Path $repo, $data, (Join-Path $repo 'forge') | Out-Null
git -C $repo init -q
if ($LASTEXITCODE) { throw 'Fixture git init failed.' }
git -C $repo -c 'user.name=Fixture' -c 'user.email=fixture@example.invalid' commit --allow-empty -qm 'fixture'
if ($LASTEXITCODE) { throw 'Fixture git commit failed.' }
$head = git -C $repo rev-parse HEAD
git -C $repo remote add origin 'https://github.com/example/forge-wrapper.git'
Assert-Equal (Get-ForgeCheckout $repo).repository 'example/forge-wrapper' 'HTTPS origin'
git -C $repo remote set-url origin 'git@github.com:example/forge-wrapper.git'
Assert-Equal (Get-ForgeCheckout $repo).repository 'example/forge-wrapper' 'SSH origin'
Assert-Equal (Get-ForgeCheckout $repo).commit $head 'full checkout ID'
Assert-Equal (Get-ForgeCheckout (Join-Path $repo 'forge')) $null 'parent Git repository is not companion'
git -C $repo remote set-url origin 'https://credential@github.com/example/forge-wrapper.git'
Assert-Equal (Get-ForgeCheckout $repo).repository $null 'credential-bearing remote discarded'
git -C $repo remote set-url origin 'git@github.com:example/forge-wrapper.git'
$jar = Join-Path $FixtureRoot 'engine.jar'
$core = Join-Path $FixtureRoot 'Core.dll.orig'
'fixture engine' | Set-Content -LiteralPath $jar
'fixture core' | Set-Content -LiteralPath $core
$missingJar = Join-Path $FixtureRoot 'missing-engine.jar'
$missingCore = Join-Path $FixtureRoot 'missing-Core.dll.orig'
foreach ($case in @(
    @{ Engine = $missingJar; Core = $core; Expected = 'Engine JAR required for build provenance is missing:' }
    @{ Engine = $jar; Core = $missingCore; Expected = 'Original client assembly required for build provenance is missing:' }
)) {
    $message = $null
    try {
        Get-ForgeBuildProvenance $repo (Join-Path $repo 'forge') $case.Engine $case.Core | Out-Null
    } catch {
        $message = $_.Exception.Message
    }
    if (-not $message -or -not $message.StartsWith($case.Expected)) {
        throw "Expected missing provenance artifact error '$($case.Expected)'."
    }
}
$info = Get-ForgeBuildProvenance $repo (Join-Path $repo 'forge') $jar $core
$serialized = $info | ConvertTo-Json -Depth 6 | ConvertFrom-Json
Assert-Equal $serialized.forge.checkoutCommit $null 'unavailable companion checkout serializes as JSON null'
Assert-Equal $info.forge.sourceCommit $null 'artifact source attestation remains unset'
Assert-Equal $info.forge.artifactSha256 ((Get-FileHash $jar).Hash.ToLowerInvariant()) 'engine fingerprint'
Assert-Equal $info.arena.coreSha256 ((Get-FileHash $core).Hash.ToLowerInvariant()) 'Core fingerprint'

$savedRepository = $env:MTGAFORGE_REPOSITORY
$savedArt = $env:MTGAFORGE_TILE_ASSET_BASE_URL
try {
    $env:MTGAFORGE_REPOSITORY = $null
    $env:MTGAFORGE_TILE_ASSET_BASE_URL = $null
    $manifest = Join-Path $repo 'dist.json'
    '{"name":"MTGA-Forge","commit":"0123456"}' | Set-Content -LiteralPath $manifest
    Assert-Equal (Get-ForgeProjectBranding $repo $data).Repository $null 'legacy manifest'
    '{"branding":{"repository":"example/package","tileAssetBaseUrl":"https://raw.githubusercontent.com/example/package/main/"}}' | Set-Content -LiteralPath $manifest
    Assert-Equal (Get-ForgeProjectBranding $repo $data).Repository 'example/package' 'package default'
    '{"repository":"example/profile"}' | Set-Content -LiteralPath (Join-Path $data 'branding.json')
    $profile = Get-ForgeProjectBranding $repo $data
    Assert-Equal $profile.Repository 'example/profile' 'profile overrides repository'
    Assert-Equal $profile.TileAssetBaseUrl 'https://raw.githubusercontent.com/example/package/main' 'directory URL normalized'
    $env:MTGAFORGE_REPOSITORY = 'example/runtime'
    $env:MTGAFORGE_TILE_ASSET_BASE_URL = 'https://raw.githubusercontent.com/example/runtime/next'
    $runtime = Get-ForgeProjectBranding $repo $data
    Assert-Equal $runtime.Repository 'example/runtime' 'environment precedence'
    Assert-Equal $runtime.TileAssetBaseUrl 'https://raw.githubusercontent.com/example/runtime/next' 'environment art precedence'
    foreach ($bad in 'http://example.net/art', 'https://name@example.net/art', 'https://example.net/art?token=x', 'https://example.net/%2e%2e/art', 'https://example.net/a/../art') {
        $accepted = $true
        try { ConvertTo-ForgeAssetBase $bad | Out-Null } catch { $accepted = $false }
        if ($accepted) { throw 'Unsafe fixture asset base was accepted.' }
    }
} finally {
    $env:MTGAFORGE_REPOSITORY = $savedRepository
    $env:MTGAFORGE_TILE_ASSET_BASE_URL = $savedArt
}
'PASS: checkout identity, artifact fingerprints, config precedence, and unsafe URL rejection'
