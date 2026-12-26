# Packs plugins from a clone of Sunshine and writes the catalog Sunshine finds their updates in.
#
# Only the chosen plugins are packed. The others are carried over from the previous release, so a release always has
# every published plugin. Files come from the commit, never from the working folder.
[CmdletBinding()]
param(
    # Folder of the Sunshine clone
    [Parameter(Mandatory)] [string]$Sunshine,
    # IDs of the plugins to publish, separated by spaces or commas, or "all" for every one with a new version
    [Parameter(Mandatory)] [string]$Plugins,
    # Commit, branch or tag of Sunshine to pack them from
    [string]$Ref = 'HEAD',
    # Folder with the previous release's files, or empty for the first release
    [string]$Previous = '',
    # Folder to write the release's files to
    [string]$Out = 'out',
    # File to write the release notes to
    [string]$Notes = ''
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
Add-Type -AssemblyName System.IO.Compression.FileSystem

$pluginsPath = 'src_assets/windows/assets/plugins'
# These depend on the Sunshine they come with
$notPublished = @{
    'xgpad'       = 'its driver is built with Sunshine'
    'virtual-hid' = 'it checks for the driver version that its Sunshine supports'
}
$maxZipBytes = 20MB
$maxCatalogBytes = 64KB

function Invoke-Git {
    $output = & git -C $Sunshine -c core.autocrlf=false @args
    if ($LASTEXITCODE) { throw "git $($args -join ' ') failed" }
    return $output
}

# Returns the name and contents of each file in a zip, to compare two of them. Dates don't count.
function Get-ZipContents([string]$path) {
    $zip = [IO.Compression.ZipFile]::OpenRead($path)
    try {
        $files = foreach ($entry in $zip.Entries | Where-Object { -not $_.FullName.EndsWith('/') }) {
            $stream = $entry.Open()
            try {
                "$($entry.FullName) $((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash)"
            } finally {
                $stream.Dispose()
            }
        }
        return ($files | Sort-Object -CaseSensitive) -join "`n"
    } finally {
        $zip.Dispose()
    }
}

function Get-Sha256([string]$path) {
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}

if ((Test-Path -LiteralPath $Out) -and (Get-ChildItem -LiteralPath $Out)) {
    throw "$Out isn't empty"
}
$Out = (New-Item -ItemType Directory -Force $Out).FullName

$commit = Invoke-Git rev-parse --verify "$Ref^{commit}"
$available = @(Invoke-Git ls-tree -d --name-only "${commit}:$pluginsPath" | Where-Object { -not $notPublished.ContainsKey($_) })

# What's published now
$old = @{}
if ($Previous) {
    $oldCatalog = Get-Content -LiteralPath (Join-Path $Previous 'catalog.json') -Raw | ConvertFrom-Json -AsHashtable
    foreach ($id in $oldCatalog.plugins.Keys) {
        $entry = $oldCatalog.plugins[$id]
        $file = Join-Path $Previous $entry.url
        if (-not (Test-Path -LiteralPath $file) -or (Get-Sha256 $file) -ne $entry.sha256) {
            throw "The previous release's $($entry.url) is missing or doesn't match its catalog"
        }
        $old[$id] = @{ entry = $entry; file = $file }
    }
}

$all = $Plugins.Trim() -eq 'all'
$chosen = @(if ($all) { $available } else { $Plugins -split '[\s,]+' | Where-Object { $_ } | Select-Object -Unique })
if (-not $chosen) {
    throw 'Name at least one plugin'
}
foreach ($id in $chosen) {
    if ($notPublished.ContainsKey($id)) { throw "$id only updates with Sunshine: $($notPublished[$id])" }
    if ($available -cnotcontains $id) { throw "Sunshine has no plugin '$id' at $Ref. It has: $($available -join ', ')" }
}

$entries = [ordered]@{}
$changes = @()
$problems = @()
foreach ($id in @($available) + @($old.Keys) | Sort-Object -Unique) {
    $before = $old[$id]
    if ($chosen -ccontains $id) {
        $manifest = (Invoke-Git show "${commit}:$pluginsPath/$id/plugin.json") -join "`n" | ConvertFrom-Json -AsHashtable
        $version = "$($manifest.version)"
        if ($manifest.id -cne $id) { $problems += "${id}: its plugin.json says it's '$($manifest.id)'"; continue }
        if ($version -notmatch '^\d+\.\d+\.\d+$') { $problems += "${id}: '$version' isn't a version such as 1.2.0"; continue }

        $name = "$id-$version.zip"
        $zip = Join-Path $Out $name
        Invoke-Git archive --format=zip "--prefix=$id/" -o $zip "${commit}:$pluginsPath/$id" | Out-Null
        if ((Get-Item -LiteralPath $zip).Length -gt $maxZipBytes) { $problems += "${id}: $name is larger than Sunshine downloads"; continue }

        if (-not $before -or [version]$version -gt [version]$before.entry.version) {
            $entries[$id] = [ordered]@{
                version      = $version
                url          = $name
                sha256       = Get-Sha256 $zip
                requires_api = if ($manifest.ContainsKey('requires_api')) { [int]$manifest.requires_api } else { 1 }
            }
            $changes += if ($before) { "- **$($manifest.name)** $($before.entry.version) → $version" } else { "- **$($manifest.name)** $version" }
            continue
        }

        # Nothing newer: it has to be what's published already
        $same = (Get-ZipContents $zip) -ceq (Get-ZipContents $before.file)
        Remove-Item -LiteralPath $zip
        if ([version]$version -lt [version]$before.entry.version) {
            $problems += "${id}: version $version is older than the published $($before.entry.version)"
        } elseif (-not $same) {
            $problems += "${id}: its files changed since version $version was published; raise its version in plugin.json"
        } elseif (-not $all) {
            $problems += "${id}: version $version is already published"
        }
    }
    if ($before) {
        Copy-Item -LiteralPath $before.file -Destination $Out
        $entries[$id] = $before.entry
    }
}
if ($problems) {
    throw "Nothing was packed:`n$($problems -join "`n")"
}
if (-not $changes) {
    throw 'No plugin has a new version'
}

$catalog = Join-Path $Out 'catalog.json'
[IO.File]::WriteAllText($catalog, (([ordered]@{ plugins = $entries } | ConvertTo-Json -Depth 5) + "`n"))
if ((Get-Item -LiteralPath $catalog).Length -gt $maxCatalogBytes) {
    throw 'The catalog is larger than Sunshine downloads'
}
$text = "$($changes -join "`n")`n`nFrom Sunshine $commit. Update on the **Plugins** page of Sunshine's web UI.`n"
if ($Notes) {
    [IO.File]::WriteAllText($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Notes), $text)
}
Write-Output $text
