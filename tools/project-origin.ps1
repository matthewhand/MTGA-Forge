function ConvertTo-ForgeRepository {
    param([string]$Value)
    if ($Value -match '^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}$' -and ($Value -split '/')[1] -notin '.', '..') {
        return $Value
    }
    if ($Value) { throw 'Project repository must use GitHub owner/repository syntax.' }
}

function Get-ForgeCheckout {
    param([string]$Directory)
    if (-not (Test-Path -LiteralPath $Directory -PathType Container)) { return }
    $here = (Resolve-Path -LiteralPath $Directory).ProviderPath
    $root = & git -C $here rev-parse --show-toplevel 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $root) { return }
    if ((Resolve-Path -LiteralPath $root).ProviderPath -ne $here) { return }
    $sha = & git -C $here rev-parse --verify HEAD 2>$null
    if ($LASTEXITCODE -ne 0 -or $sha -notmatch '^[0-9a-f]{40}$') { return }
    $remote = & git -C $here remote get-url origin 2>$null
    $repository = $null
    if ($LASTEXITCODE -eq 0 -and $remote -match '^(?:https://github[.]com/|git@github[.]com:|ssh://git@github[.]com/)([A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100})/?$') {
        $repository = ConvertTo-ForgeRepository ($Matches[1] -replace '\.git$', '')
    }
    [ordered]@{ commit = $sha; repository = $repository }
}

function Get-ForgeBuildProvenance {
    param([string]$Wrapper, [string]$Forge, [string]$EngineJar, [string]$OriginalCore)
    $wrapperCheckout = Get-ForgeCheckout $Wrapper
    if (-not $wrapperCheckout) { throw 'Cannot identify the wrapper checkout.' }
    if (-not (Test-Path -LiteralPath $EngineJar -PathType Leaf)) {
        throw "Engine JAR required for build provenance is missing: $EngineJar"
    }
    if (-not (Test-Path -LiteralPath $OriginalCore -PathType Leaf)) {
        throw "Original client assembly required for build provenance is missing: $OriginalCore"
    }
    $forgeCheckout = Get-ForgeCheckout $Forge
    $forgeCommit = $null
    if ($forgeCheckout) { $forgeCommit = $forgeCheckout.commit }
    [ordered]@{
        schema = 1
        wrapper = $wrapperCheckout
        forge = [ordered]@{
            checkoutCommit = $forgeCommit
            sourceCommit = $null
            artifactSha256 = (Get-FileHash -LiteralPath $EngineJar -Algorithm SHA256).Hash.ToLowerInvariant()
        }
        arena = [ordered]@{ coreSha256 = (Get-FileHash -LiteralPath $OriginalCore -Algorithm SHA256).Hash.ToLowerInvariant() }
    }
}

function ConvertTo-ForgeAssetBase {
    param([string]$Value)
    if (-not $Value) { return }
    $uri = $null
    if ($Value -match '[\s\\\p{C}]|%(?:2e|2f|5c)|(?:^|/)\.{1,2}(?:/|$)' -or
        -not [Uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -ne 'https' -or -not $uri.Host -or $uri.UserInfo -or $uri.Query -or $uri.Fragment) {
        throw 'Tile asset base must be an absolute HTTPS URL with no credentials, query, or fragment.'
    }
    $uri.AbsoluteUri.TrimEnd('/')
}

function Read-ForgeBrandingJson {
    param([string]$Path)
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $value = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($value -isnot [pscustomobject]) { throw 'Branding configuration must be a JSON object.' }
        return $value
    }
}

function First-ForgeBrandingValue {
    param([object[]]$Values)
    foreach ($entry in $Values) {
        if ($null -eq $entry) { continue }
        if ($entry -isnot [string]) { throw 'Branding values must be strings.' }
        if ($entry.Trim()) { return $entry.Trim() }
    }
}

function Get-ForgeProjectBranding {
    param([string]$Package, [string]$Data)
    $packageConfig = Read-ForgeBrandingJson (Join-Path $Package 'dist.json')
    $local = Read-ForgeBrandingJson (Join-Path $Data 'branding.json')
    $repository = First-ForgeBrandingValue @($env:MTGAFORGE_REPOSITORY, $local.repository, $packageConfig.branding.repository)
    $art = First-ForgeBrandingValue @($env:MTGAFORGE_TILE_ASSET_BASE_URL, $local.tileAssetBaseUrl, $packageConfig.branding.tileAssetBaseUrl)
    [pscustomobject]@{
        Repository = ConvertTo-ForgeRepository $repository
        TileAssetBaseUrl = ConvertTo-ForgeAssetBase $art
    }
}
