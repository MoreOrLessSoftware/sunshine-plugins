BeforeAll {
    $script:pack = Join-Path $PSScriptRoot '..' 'pack.ps1'
    $script:sunshine = Join-Path $TestDrive 'sunshine'
    $script:folder = Join-Path $sunshine 'src_assets/windows/assets/plugins'

    function Set-Plugin([string]$id, [string]$version, [string]$script = 'exit 0', [hashtable]$more = @{}) {
        New-Item -ItemType Directory -Force "$folder/$id" | Out-Null
        [IO.File]::WriteAllText("$folder/$id/plugin.json", (@{ id = $id; name = "The $id"; version = $version } + $more | ConvertTo-Json))
        [IO.File]::WriteAllText("$folder/$id/do.ps1", "$script`n")
    }
    function Save-Commit { git -C $sunshine add -A 2>$null; git -C $sunshine -c user.name=t -c user.email=t@t commit -qm x }
    # Packs into a new folder and returns it
    function Invoke-Pack([string]$plugins, [string]$previous = '') {
        $out = Join-Path $TestDrive ([guid]::NewGuid())
        & $pack -Sunshine $sunshine -Plugins $plugins -Previous $previous -Out $out -Notes "$out.md" | Out-Null
        return $out
    }
    function Get-Catalog([string]$out) { (Get-Content "$out/catalog.json" -Raw | ConvertFrom-Json -AsHashtable).plugins }
}

Describe 'pack.ps1' {
    BeforeEach {
        if (Test-Path $sunshine) { Remove-Item $sunshine -Recurse -Force }
        New-Item -ItemType Directory $sunshine | Out-Null
        git -C $sunshine init -q
        Set-Plugin 'steam' '1.0.0'
        Set-Plugin 'nyrna' '1.2.0' 'exit 0' @{ requires_api = 2 }
        Set-Plugin 'xgpad' '1.1.0'
        [IO.File]::WriteAllText("$folder/PLUGIN_GUIDE.md", 'guide')
        Save-Commit
        $script:first = Invoke-Pack 'all'
    }

    It 'packs every plugin that can be published' {
        $catalog = Get-Catalog $first
        $catalog.Keys | Sort-Object | Should -Be 'nyrna', 'steam'
        $catalog.steam.version | Should -Be '1.0.0'
        $catalog.steam.requires_api | Should -Be 1
        $catalog.nyrna.requires_api | Should -Be 2
        $catalog.steam.sha256 | Should -BeExactly (Get-FileHash "$first/steam-1.0.0.zip").Hash.ToLower()
        Expand-Archive "$first/steam-1.0.0.zip" "$first/x"
        (Get-ChildItem "$first/x/steam").Name | Should -Be 'do.ps1', 'plugin.json'
        Get-Content "$first.md" -Raw | Should -Match '\*\*The steam\*\* 1\.0\.0'
    }

    It 'publishes only the chosen plugin and carries the others over' {
        Set-Plugin 'steam' '1.10.0' 'exit 1'
        Set-Plugin 'nyrna' '1.3.0' 'half finished'
        Save-Commit
        $out = Invoke-Pack 'steam' $first
        (Get-ChildItem $out).Name | Sort-Object | Should -Be 'catalog.json', 'nyrna-1.2.0.zip', 'steam-1.10.0.zip'
        (Get-Catalog $out).nyrna.sha256 | Should -Be (Get-Catalog $first).nyrna.sha256
        Get-Content "$out.md" -Raw | Should -Match '1\.0\.0 → 1\.10\.0'
        Get-Content "$out.md" -Raw | Should -Not -Match 'nyrna'
    }

    It 'keeps a published plugin that Sunshine no longer has' {
        Remove-Item "$folder/nyrna" -Recurse
        Set-Plugin 'steam' '1.1.0'
        Save-Commit
        (Get-Catalog (Invoke-Pack 'all' $first)).Keys | Sort-Object | Should -Be 'nyrna', 'steam'
    }

    It 'ignores what is not committed' {
        Set-Plugin 'steam' '1.1.0'
        Save-Commit
        Set-Content "$folder/steam/secret.txt" 'x'
        $out = Invoke-Pack 'steam' $first
        Expand-Archive "$out/steam-1.1.0.zip" "$out/x"
        "$out/x/steam/secret.txt" | Should -Not -Exist
    }

    It 'refuses changed files with the same version, for one plugin or all' {
        Set-Plugin 'steam' '1.0.0' 'changed'
        Set-Plugin 'nyrna' '1.3.0'
        Save-Commit
        { Invoke-Pack 'steam' $first } | Should -Throw '*steam: its files changed*raise its version*'
        { Invoke-Pack 'all' $first } | Should -Throw '*steam: its files changed*'
    }

    It 'refuses <why>' -ForEach @(
        @{ why = 'an older version'; version = '0.9.0'; plugins = 'steam'; message = '*older than the published 1.0.0*' }
        @{ why = 'a version already published'; version = '1.0.0'; plugins = 'steam'; message = '*already published*' }
        @{ why = 'a release without changes'; version = '1.0.0'; plugins = 'all'; message = '*No plugin has a new version*' }
        @{ why = 'a version that is not numbers'; version = '1.1.0-beta'; plugins = 'steam'; message = "*isn't a version*" }
        @{ why = 'a plugin that updates with Sunshine'; version = '1.1.0'; plugins = 'steam xgpad'; message = '*only updates with Sunshine*' }
        @{ why = 'an unknown plugin'; version = '1.1.0'; plugins = 'steam, stream'; message = "*no plugin 'stream'*" }
        @{ why = 'no plugin'; version = '1.1.0'; plugins = ' '; message = '*at least one*' }
    ) {
        Set-Plugin 'steam' $version
        git -C $sunshine add -A 2>$null; git -C $sunshine -c user.name=t -c user.email=t@t commit -qm x --allow-empty
        { Invoke-Pack $plugins $first } | Should -Throw $message
    }

    It 'refuses a previous release that does not match its catalog' {
        Set-Content "$first/nyrna-1.2.0.zip" 'damaged'
        Set-Plugin 'steam' '1.1.0'
        Save-Commit
        { Invoke-Pack 'steam' $first } | Should -Throw "*nyrna-1.2.0.zip is missing or doesn't match*"
    }
}
