#requires -Version 7.4
# Builds, signs, packs and publishes the workspace's small applications (docs/release.md). apps.json lists them.
#
#   pwsh dd/release/release.ps1 list                         # the applications and their versions
#   pwsh dd/release/release.ps1 check                        # tools, certificate, GitHub and repository states
#   pwsh dd/release/release.ps1 trial                        # sign a throwaway setup, to log in and prove signing
#   pwsh dd/release/release.ps1 build -App potato,zpilot     # build, test, sign and pack; all of them without -App
#   pwsh dd/release/release.ps1 build -App potato -Unsigned  # the same for a look, unsigned, into dist\unsigned
#   pwsh dd/release/release.ps1 publish -App potato -DryRun  # show the GitHub release; without -DryRun, make it
#   pwsh dd/release/release.ps1 publish -App diffractor      # Diffractor's own packages, as a beta
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('list', 'check', 'trial', 'build', 'publish')]
    [string]$Command = 'list',
    [string[]]$App,
    # build: neither sign, nor ask for a commit that is pushed. An unsigned package cannot be published.
    [switch]$Unsigned,
    # build: replace a signed package of the same version.
    [switch]$Force,
    # publish: show what would be published, and change nothing.
    [switch]$DryRun,
    # publish: leave the release as a draft, to look at and publish on GitHub.
    [switch]$Draft,
    # publish: Markdown saying what is new, for the top of the notes.
    [string]$NotesFile,
    # publish: more files to attach, such as a Debian package.
    [string[]]$Attach,
    [string]$CertificateThumbprint = 'B3B4EA219B9BCB79749D5E84066DDCAC61E5C4C3'
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$workspace = Split-Path (Split-Path $PSScriptRoot)
$dist = Join-Path $workspace 'dist'
$timestamp = 'http://timestamp.sectigo.com/?td=sha256'
$apps = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'apps.json') -Raw | ConvertFrom-Json -AsHashtable
$App = @($App | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
foreach ($id in $App) {
    if (-not $apps.Contains($id) -and -not ($Command -eq 'publish' -and $id -eq 'diffractor')) {
        throw "Unknown application: $id. Known: $($apps.Keys -join ', ')."
    }
}

function Get-RepoName([string]$Id) { $apps[$Id].repo ?? $Id }
function Get-RepoRoot([string]$Id) { Join-Path $workspace (Get-RepoName $Id) }

# The version the commit names, not the working tree.
function Get-CommitVersion([string]$Id) {
    $text = (git -C (Get-RepoRoot $Id) show 'HEAD:CMakeLists.txt') -join "`n"
    $pattern = $apps[$Id].versionPattern ?? 'project\([^)]*?VERSION\s+([\d.]+)'
    $match = [regex]::Match($text, $pattern)
    if (-not $match.Success) { throw "$Id`: no version in CMakeLists.txt." }
    $match.Groups[1].Value
}

# What stands between a repository and a release, as text; nothing where it is ready.
function Get-RepoProblems([string]$Root, [switch]$Fetch) {
    if ($Fetch) { git -C $Root fetch --quiet origin }
    $changed = @(git -C $Root status --porcelain --untracked-files=no)
    if ($changed.Count) { "$($changed.Count) uncommitted changes" }
    if (-not (git -C $Root branch -r --contains HEAD)) { 'HEAD is not pushed' }
}

function Find-SignTool {
    $sdk = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    $tool = Get-ChildItem -LiteralPath $sdk -Directory | Where-Object Name -Match '^\d+\.\d+\.\d+\.\d+$' |
        Sort-Object { [version]$_.Name } -Descending | ForEach-Object { Join-Path $_.FullName 'x64\signtool.exe' } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if (-not $tool) { throw 'SignTool is required, from the Windows SDK.' }
    $tool
}

function Find-Nsis {
    $tool = Join-Path ${env:ProgramFiles(x86)} 'NSIS\makensis.exe'
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) { throw 'NSIS 3.08 or later is required.' }
    $tool
}

function Assert-Certificate {
    $path = "Cert:\CurrentUser\My\$CertificateThumbprint"
    if (-not (Test-Path -LiteralPath $path)) {
        throw 'The signing certificate is not available: log in to SimplySign Desktop first.'
    }
    $certificate = Get-Item -LiteralPath $path
    if (-not $certificate.HasPrivateKey -or $certificate.NotAfter -le (Get-Date) -or
        $certificate.NotBefore -gt (Get-Date) -or $certificate.Subject -eq $certificate.Issuer) {
        throw 'The signing certificate is expired, self-signed or without its private key.'
    }
    $certificate
}

function Assert-Signed([string]$File) {
    $signature = Get-AuthenticodeSignature -LiteralPath $File
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $CertificateThumbprint -or
        -not $signature.TimeStamperCertificate) {
        throw "No valid timestamped publisher signature: $File"
    }
}

function Invoke-Sign([string[]]$Files, [string]$Description) {
    if ($Unsigned) { return }
    & (Find-SignTool) sign /q /fd SHA256 /sha1 $CertificateThumbprint /d $Description /tr $timestamp /td SHA256 @Files |
        Out-Host
    $Files | ForEach-Object { Assert-Signed $_ }
}

# The command NSIS runs on the uninstaller it is about to pack, which it completes with the file's name.
function Get-UninstallerSignCommand([string]$Name) {
    "`"$(Find-SignTool)`" sign /q /fd SHA256 /sha1 $CertificateThumbprint /d `"$Name Uninstaller`" /tr `"$timestamp`" /td SHA256"
}

# Brings the compiler into this process through a repository's own wrapper.
function Enter-Compiler([string]$Root) {
    if ($env:VSCMD_VER -and (Get-Command cl.exe -ErrorAction Ignore)) { return }
    Push-Location $Root
    try { & { . .\dd.ps1 env } | Out-Host } finally { Pop-Location }
    if (-not (Get-Command cl.exe -ErrorAction Ignore)) { throw 'Visual Studio with the C++ tools is required.' }
}

# One self-contained x64 program, of the version the source names.
function Assert-Program([string]$File, [string]$Version) {
    $dump = dumpbin /nologo /headers /dependents $File
    if (-not ($dump -match '8664 machine \(x64\)')) { throw "Not an x64 program: $File" }
    $runtime = @($dump -match '^\s+(vcruntime|msvcp|msvcr|ucrtbase|api-ms-win-crt|concrt|vcomp)\S*\.dll')
    if ($runtime.Count) { throw "$File needs a C runtime beside it: $($runtime.Trim() -join ', ')" }
    $info = (Get-Item -LiteralPath $File).VersionInfo
    if (-not $info.FileVersion) {
        Write-Warning "$(Split-Path $File -Leaf) carries no version."
    } elseif (("$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart)") -ne $Version) {
        throw "$File says version $($info.FileVersion), and its source $Version."
    }
}

# Copies the licence texts of what the build fetched and linked, and returns the lines that say where each came from.
function Copy-DependencyNotices([string]$Source, [string]$Build, [string]$Destination) {
    $deps = Join-Path $Build '_deps'
    if (-not (Test-Path -LiteralPath $deps)) { return }
    # RapidJSON is only tested against; the code ported from it in libdesktop is handled below. NASM is a tool.
    $folders = @(Get-ChildItem -LiteralPath $deps -Directory -Filter '*-src' |
        Where-Object Name -NotMatch '^(rapidjson|sdl3|nasm|googletest)-')
    $urls = @{}
    foreach ($root in @($Source) + $folders.FullName) {
        $manifest = Join-Path $root 'cmake\dd-dependencies.json'
        if (-not (Test-Path -LiteralPath $manifest)) { continue }
        $declared = (Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json -AsHashtable).dependencies
        foreach ($name in $declared.Keys) {
            $key = $name -replace '-', '_'
            if (-not $urls.ContainsKey($key)) { $urls[$key] = $declared[$name] }
        }
    }
    foreach ($folder in $folders) {
        $name = $folder.Name -replace '-src$' -replace '-[0-9a-f]{40}$' -replace '^(price|lib64)_'
        $texts = @(Get-ChildItem -LiteralPath $folder.FullName -File |
            Where-Object Name -Match '^(LICEN[CS]E|COPYING|NOTICE|THIRD[_-]PARTY)')
        foreach ($sub in 'licences', 'licenses') {
            $path = Join-Path $folder.FullName $sub
            if (Test-Path -LiteralPath $path) { $texts += Get-ChildItem -LiteralPath $path -File }
        }
        if (-not $texts.Count) { throw "$name`: no licence text in $($folder.FullName)." }
        foreach ($text in $texts) {
            $leaf = if ($text.Extension) { $text.Name } else { "$($text.Name).txt" }
            Copy-Item -LiteralPath $text.FullName (Join-Path $Destination "$name-$leaf")
        }
        $declared = $urls[$name -replace '-', '_']
        if (Test-Path -LiteralPath (Join-Path $folder.FullName '.git')) {
            $url = (git -C $folder.FullName remote get-url origin) -replace '\.git$'
            "$name`n    $url`n    commit $(git -C $folder.FullName rev-parse HEAD)"
        } elseif ($declared) {
            "$name`n    $($declared.url)"
        } else {
            throw "$name`: no source address for $($folder.FullName)."
        }
        if ($name -eq 'libdesktop') {
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'licenses\RapidJSON.txt') $Destination
        }
    }
}

function New-Zip([string]$Folder, [string]$File) {
    [IO.Compression.ZipFile]::CreateFromDirectory($Folder, $File, [IO.Compression.CompressionLevel]::SmallestSize, $false)
}

# The setup's two pictures: the application's own icon on white.
function New-SetupPicture([string]$Icon, [int]$Width, [int]$Height, [int]$Size, [int]$X, [int]$Y, [string]$File) {
    Add-Type -AssemblyName System.Drawing
    $bitmap = [Drawing.Bitmap]::new($Width, $Height, [Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $source = [Drawing.Icon]::new($Icon, 256, 256)
    $picture = $source.ToBitmap()
    try {
        $graphics.Clear([Drawing.Color]::White)
        $graphics.InterpolationMode = 'HighQualityBicubic'
        $graphics.PixelOffsetMode = 'HighQuality'
        $graphics.DrawImage($picture, $X, $Y, $Size, $Size)
        $bitmap.Save($File, [Drawing.Imaging.ImageFormat]::Bmp)
    } finally {
        $picture.Dispose(); $source.Dispose(); $graphics.Dispose(); $bitmap.Dispose()
    }
}

function New-Setup([hashtable]$Setup, [string]$Icon, [string]$Url, [string]$Version, [string]$Stage, [string]$Work, [string]$File) {
    $wizard = Join-Path $Work 'wizard.bmp'
    $header = Join-Path $Work 'header.bmp'
    New-SetupPicture $Icon 164 314 112 26 101 $wizard
    New-SetupPicture $Icon 150 57 45 99 6 $header
    $size = [int][Math]::Ceiling((Get-ChildItem -LiteralPath $Stage -Recurse -File |
        Measure-Object Length -Sum).Sum / 1KB)
    $defines = [ordered]@{
        APP_NAME = $Setup.name; APP_KEY = $Setup.key; APP_EXE = $Setup.exe; APP_STEM = $Setup.stem
        APP_VERSION = $Version; APP_VERSION4 = "$Version.0"; APP_URL = $Url; APP_EXIT_HINT = $Setup.exitHint
        APP_ICON = $Icon; APP_SIZE = $size; STAGE_DIR = $Stage; OUTPUT_FILE = $File
        WIZARD_IMAGE = $wizard; HEADER_IMAGE = $header
    }
    $lines = @($defines.Keys | ForEach-Object { "!define $_ ``$($defines[$_])``" })
    if ($Setup.startup) { $lines += '!define APP_STARTUP' }
    if (-not $Unsigned) { $lines += "!define SIGN_COMMAND ``$(Get-UninstallerSignCommand $Setup.name)``" }
    $lines += '!macro RemoveAppData'
    $lines += @($Setup.dataFiles | ForEach-Object { "    Delete `"$_`"" })
    $lines += @($Setup.dataFolders | ForEach-Object { "    RMDir `"$_`"" })
    if ($Setup.dataKey) { $lines += "    DeleteRegKey HKCU `"$($Setup.dataKey)`"" }
    $lines += '!macroend'
    $include = Join-Path $Work 'app.nsh'
    Set-Content -LiteralPath $include -Value $lines -Encoding utf8BOM
    & (Find-Nsis) /V2 /WX /INPUTCHARSET UTF8 "/DAPP_INCLUDE=$include" (Join-Path $PSScriptRoot 'setup.nsi') | Out-Host
    Invoke-Sign $File "$($Setup.name) Setup"
}

# The ZIP's and the setup's files: the programs, how to run them, the licence, the source and the notices.
function New-Stage([string]$Id, [string]$Source, [string]$Build, [string]$Version, [string]$Commit, [string]$Url, [string]$Stage) {
    $entry = $apps[$Id]
    $notices = Join-Path $Stage 'Licenses'
    $null = New-Item -ItemType Directory -Path $notices
    foreach ($from in $entry.exes.Keys) { Copy-Item -LiteralPath (Join-Path $Source $from) (Join-Path $Stage $entry.exes[$from]) }

    if ($entry.installTo) {
        $installed = Join-Path (Split-Path $Source) 'installed'
        cmake --install $Build --prefix $installed | Out-Null
        Copy-Item -Path (Join-Path $installed "$($entry.installFrom)\*") (Join-Path $Stage $entry.installTo) -Recurse
    }
    foreach ($from in ($entry.files ?? @{}).Keys) {
        $to = Join-Path $Stage $entry.files[$from]
        if ($entry.files[$from].EndsWith('/')) { $null = New-Item -ItemType Directory -Force -Path $to }
        Copy-Item -Path (Join-Path $Source $from) $to
    }
    foreach ($from in ($entry.licenses ?? @{}).Keys) {
        Copy-Item -LiteralPath (Join-Path $Source $from) (Join-Path $notices $entry.licenses[$from])
    }
    $sources = @(Copy-DependencyNotices $Source $Build $notices)
    if (-not (Get-ChildItem -LiteralPath $notices)) { Remove-Item -LiteralPath $notices }

    $repository = "https://github.com/ZacWalk/$(Get-RepoName $Id)"
    if (-not (Test-Path -LiteralPath (Join-Path $Stage 'LICENSE'))) {
        Copy-Item -LiteralPath (Join-Path $Source 'LICENSE') (Join-Path $Stage 'LICENSE.txt')
    }
    Set-Content -LiteralPath (Join-Path $Stage 'SOURCE.txt') -Encoding utf8NoBOM -Value (@(
        "$($entry.name) $Version was built from this source code:"
        ''
        "$(Get-RepoName $Id)`n    $repository`n    commit $Commit"
    ) + $sources)
    $program = @($entry.exes.Values)[0]
    $run = $entry.run ?? @($entry.setup ? "Start it from the Start menu, and remove it in Windows Settings, under Apps." :
        "Run $program. It needs no installation and nothing else beside it.")
    Set-Content -LiteralPath (Join-Path $Stage 'README.txt') -Encoding utf8NoBOM -Value (@(
        "$($entry.name) $Version"
        ''
        $entry.description
        ''
    ) + $run + @(
        ''
        'For 64-bit Windows 10 and 11.'
        $Url
        ''
        'LICENSE holds its licence, and SOURCE.txt says where its source code is.'
    ))
}

function Build-App([string]$Id) {
    $entry = $apps[$Id]
    $root = Get-RepoRoot $Id
    $commit = git -C $root rev-parse HEAD
    $version = Get-CommitVersion $Id
    $problems = @(Get-RepoProblems $root -Fetch:(-not $Unsigned))
    if ($problems.Count) {
        if (-not $Unsigned) { throw "$Id is not ready: $($problems -join '; ')." }
        Write-Warning "$Id`: $($problems -join '; '). This package holds commit $($commit.Substring(0, 7)) alone."
    }
    $release = Join-Path $dist ($Unsigned ? "unsigned\$Id-$version" : "$Id-$version")
    if ((Test-Path -LiteralPath $release) -and -not $Unsigned -and -not $Force) {
        throw "$release exists already. Give -Force to replace it."
    }
    Write-Host "`n=== $($entry.name) $version, $($commit.Substring(0, 7))" -ForegroundColor Cyan

    # A clone of the commit builds nothing the repository has not committed, and leaves its own outputs alone.
    $work = Join-Path $dist "work\$Id"
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
    $source = Join-Path $work 's'
    $null = New-Item -ItemType Directory -Force -Path $work
    git clone --quiet $root $source
    git -C $source checkout --quiet --detach $commit
    Enter-Compiler $source
    $options = @('-DDD_SIBLINGS=OFF') + @($entry.options | Where-Object { $_ })
    Push-Location $source
    try {
        cmake --preset $entry.preset @options | Out-File (Join-Path $work 'configure.log')
        cmake --build --preset $entry.preset | Out-File (Join-Path $work 'build.log')
        ctest --preset $entry.preset -L ($entry.testLabel ?? 'headless') --no-tests=error |
            Tee-Object (Join-Path $work 'test.log') | Select-Object -Last 4 | Out-Host
    } catch {
        throw "$Id did not build or pass its tests; see the logs in $work. $_"
    } finally {
        Pop-Location
    }
    $cache = Get-ChildItem -LiteralPath (Join-Path $source 'build') -Recurse -Depth 2 -Filter CMakeCache.txt |
        Sort-Object { $_.FullName.Length } | Select-Object -First 1
    $build = $cache.DirectoryName

    $programs = @($entry.exes.Keys | ForEach-Object { (Get-Item -LiteralPath (Join-Path $source $_)).FullName })
    $programs | ForEach-Object { Assert-Program $_ $version }
    Invoke-Sign $programs $entry.name

    $url = $entry.url ?? "https://github.com/ZacWalk/$(Get-RepoName $Id)"
    $stage = Join-Path $work 'stage'
    $null = New-Item -ItemType Directory -Path $stage
    New-Stage $Id $source $build $version $commit $url $stage

    $out = Join-Path $work 'out'
    $null = New-Item -ItemType Directory -Path $out
    if ($entry.setup) {
        $file = Join-Path $out "$Id-$version-windows-x64-setup.exe"
        New-Setup $entry.setup (Join-Path $source $entry.setup.icon) $url $version $stage $work $file
    } else {
        $name = ($entry.zipName ?? "$Id-{version}-windows-x64") -replace '\{version\}', $version
        $zip = Join-Path $out "$name.zip"
        New-Zip $stage $zip
        if ($entry.zipHash) {
            Set-Content -LiteralPath "$zip.sha256" -Encoding ascii -NoNewline `
                -Value "$((Get-FileHash -LiteralPath $zip).Hash.ToLowerInvariant())  $name.zip`n"
        }
    }
    if ($entry.cpack) {
        $hash = (Get-FileHash -LiteralPath $programs[0]).Hash
        $arguments = @('--config', (Join-Path $build 'CPackConfig.cmake'), '-G', 'NSIS', '-B', $out)
        if (-not $Unsigned) {
            $arguments += '-D', "CPACK_NSIS_DEFINES=!uninstfinalize '$(Get-UninstallerSignCommand $entry.name) `"%1`"' = 0"
        }
        cpack @arguments | Out-File (Join-Path $work 'cpack.log')
        Remove-Item -LiteralPath (Join-Path $out '_CPack_Packages') -Recurse -Force
        if ((Get-FileHash -LiteralPath $programs[0]).Hash -ne $hash) { throw "$Id`: packing rebuilt the signed program." }
        $setup = Join-Path $out ($entry.cpack -replace '\{version\}', $version)
        Invoke-Sign $setup "$($entry.name) Setup"
    }

    $files = [ordered]@{}
    $sums = foreach ($file in Get-ChildItem -LiteralPath $out -File | Sort-Object Name) {
        $sha = (Get-FileHash -LiteralPath $file.FullName).Hash.ToLowerInvariant()
        $files[$file.Name] = @{ bytes = $file.Length; sha256 = $sha }
        "$sha  $($file.Name)"
    }
    Set-Content -LiteralPath (Join-Path $out 'SHA256SUMS.txt') -Encoding ascii -NoNewline -Value (($sums -join "`n") + "`n")
    [ordered]@{
        app = $Id; name = $entry.name; description = $entry.description; version = $version; tag = "v$version"
        repository = "ZacWalk/$(Get-RepoName $Id)"; commit = $commit; signed = -not $Unsigned; files = $files
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $out 'release.json') -Encoding utf8NoBOM

    # The package appears only once it is whole.
    if (Test-Path -LiteralPath $release) { Remove-Item -LiteralPath $release -Recurse -Force }
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $release)
    Move-Item -LiteralPath $out -Destination $release
    Write-Host "Packed $release" -ForegroundColor Green
    $files.Keys | ForEach-Object { Write-Host ('  {0}  {1:N0} KB' -f $_, ($files[$_].bytes / 1KB)) }
}

function New-Release([string]$Repository, [string]$Root, [string]$Tag, [string]$Commit, [string]$Title, [string[]]$Notes, [string[]]$Assets, [string[]]$Options) {
    git -C $Root fetch --quiet origin
    if (-not (git -C $Root branch -r --contains $Commit)) { throw "$Repository`: push $($Commit.Substring(0, 7)) first." }
    if (git -C $Root ls-remote --tags origin "refs/tags/$Tag") { throw "$Repository already has the tag $Tag." }
    $releases = gh release list --repo $Repository --limit 200 --json tagName | ConvertFrom-Json
    if ($releases.tagName -contains $Tag) { throw "$Repository already has a release or a draft for $Tag." }
    if ($NotesFile) { $Notes = @((Get-Content -LiteralPath $NotesFile -Raw).TrimEnd(), '') + $Notes }
    foreach ($file in $Attach) { $Assets += (Resolve-Path -LiteralPath $file).Path }

    Write-Host "`n=== $Repository $Tag at $($Commit.Substring(0, 7)): $Title $($Options -join ' ')$($Draft ? ' --draft' : '')" -ForegroundColor Cyan
    $Assets | ForEach-Object { Write-Host "  $_" }
    if ($DryRun) { Write-Host ($Notes -join "`n"); return }

    $notesPath = Join-Path ([IO.Path]::GetTempPath()) "release-notes-$([guid]::NewGuid().ToString('N')).md"
    Set-Content -LiteralPath $notesPath -Value $Notes -Encoding utf8NoBOM
    try {
        $arguments = @('release', 'create', $Tag, '--repo', $Repository, '--target', $Commit, '--title', $Title,
            '--notes-file', $notesPath) + $Options + $Assets
        if ($Draft) { $arguments += '--draft' }
        gh @arguments | Out-Host
    } finally {
        Remove-Item -LiteralPath $notesPath -ErrorAction Ignore
    }
}

function Publish-App([string]$Id) {
    $version = Get-CommitVersion $Id
    $package = Join-Path $dist "$Id-$version"
    if ($DryRun -and -not (Test-Path -LiteralPath $package)) { $package = Join-Path $dist "unsigned\$Id-$version" }
    if (-not (Test-Path -LiteralPath $package)) { throw "Build $Id $version first." }
    $manifest = Get-Content -LiteralPath (Join-Path $package 'release.json') -Raw | ConvertFrom-Json -AsHashtable
    if (-not $manifest.signed) {
        if (-not $DryRun) { throw "$package is unsigned." }
        Write-Warning "$Id`: this package is unsigned, and only shown."
    }
    $assets = @(foreach ($name in $manifest.files.Keys) {
        $path = Join-Path $package $name
        if ((Get-FileHash -LiteralPath $path).Hash.ToLowerInvariant() -ne $manifest.files[$name].sha256) {
            throw "$path changed since it was packed."
        }
        if ($manifest.signed) { Assert-PackageSigned $path }
        $path
    }) + (Join-Path $package 'SHA256SUMS.txt')

    $downloads = foreach ($name in $manifest.files.Keys) {
        if ($name -like '*setup.exe') {
            $everyone = $apps[$Id].cpack ? '' : ' for you alone, without administrator rights'
            "- ``$name`` installs $($manifest.name)$everyone."
        } elseif ($name -like '*.zip') {
            "- ``$name`` is portable: extract it and run it."
        }
    }
    $notes = @($manifest.description, '', '### Downloads', '') + $downloads + @(
        ''
        'For 64-bit Windows 10 and 11. The programs are signed; `SHA256SUMS.txt` lists the files'' SHA-256 hashes.'
        ''
        "Built from $($manifest.commit). ``SOURCE.txt`` in each download lists the libraries it was built with."
    )
    if ($apps[$Id].cpack) { $notes[-1] = "Built from $($manifest.commit). ``SOURCE.txt`` in the ZIP lists the libraries it was built with." }
    New-Release $manifest.repository (Get-RepoRoot $Id) $manifest.tag $manifest.commit `
        "$($manifest.name) $($manifest.version)" $notes $assets @('--latest')
}

# A setup is signed itself; a ZIP is signed in each of its programs.
function Assert-PackageSigned([string]$File) {
    if ($File -like '*.exe') { Assert-Signed $File; return }
    if ($File -notlike '*.zip') { return }
    $folder = Join-Path ([IO.Path]::GetTempPath()) "release-check-$([guid]::NewGuid().ToString('N'))"
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory($File, $folder)
        $programs = @(Get-ChildItem -LiteralPath $folder -Recurse -File -Filter '*.exe')
        if (-not $programs.Count) { throw "No program in $File." }
        $programs | ForEach-Object { Assert-Signed $_.FullName }
    } finally {
        if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
    }
}

# Diffractor packs and signs itself (.\dd.ps1 desktop). This publishes what that left, as a beta: a prerelease that
# is never the latest, under a tag of its own.
function Publish-DiffractorBeta {
    $root = Join-Path $workspace 'diffractor'
    $problems = @(Get-RepoProblems $root)
    if ($problems.Count) {
        if (-not $DryRun) { throw "diffractor is not ready: $($problems -join '; ')." }
        Write-Warning "diffractor: $($problems -join '; ')."
    }
    $text = (git -C $root show HEAD:src/app_version.c) -join "`n"
    $found = [regex]::Matches($text, 'df_cs\("([\d.]+)"\)')
    if ($found.Count -lt 2) { throw 'diffractor: no version in src/app_version.c.' }
    $version = $found[0].Groups[1].Value
    $build = $found[1].Groups[1].Value
    $commit = git -C $root rev-parse HEAD
    $names = 'diffractor-setup.exe', 'diffractor.zip', 'diffractor-setup-x86.exe', 'diffractor-x86.zip'
    $assets = @(foreach ($name in $names) {
        $path = Join-Path $root $name
        if (-not (Test-Path -LiteralPath $path)) { throw "$path is missing: run .\dd.ps1 desktop in diffractor first." }
        Assert-PackageSigned $path
        $path
    })
    Assert-ZipVersion $assets[1] "$version.$build"
    Assert-ZipVersion $assets[3] "$version.$build"
    $sums = Join-Path $dist "diffractor-$version-beta"
    $null = New-Item -ItemType Directory -Force -Path $sums
    $sumsFile = Join-Path $sums 'SHA256SUMS.txt'
    $lines = $assets | ForEach-Object { "$((Get-FileHash -LiteralPath $_).Hash.ToLowerInvariant())  $(Split-Path $_ -Leaf)" }
    Set-Content -LiteralPath $sumsFile -Encoding ascii -NoNewline -Value (($lines -join "`n") + "`n")
    $notes = @(
        "A beta of Diffractor $version, build $build. The stable release stays at https://www.diffractor.com/."
        ''
        '### Downloads'
        ''
        '- `diffractor-setup.exe` installs it on 64-bit Windows, and `diffractor-setup-x86.exe` on 32-bit Windows.'
        '- `diffractor.zip` and `diffractor-x86.zip` are the same builds to extract and run.'
        ''
        'The programs are signed; `SHA256SUMS.txt` lists the files'' SHA-256 hashes.'
        ''
        "Built from $commit."
    )
    New-Release 'ZacWalk/diffractor' $root "v$version-beta" $commit "Diffractor $version beta" $notes `
        ($assets + $sumsFile) @('--prerelease', '--latest=false')
}

function Assert-ZipVersion([string]$Zip, [string]$Version) {
    $folder = Join-Path ([IO.Path]::GetTempPath()) "release-check-$([guid]::NewGuid().ToString('N'))"
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $folder)
        $info = (Get-ChildItem -LiteralPath $folder -Recurse -File -Filter 'diffractor*.exe' | Select-Object -First 1).VersionInfo
        $actual = "$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart).$($info.FilePrivatePart)"
        if ($actual -ne $Version) { throw "$Zip holds $actual, and the commit is $Version`: commit the build number desktop wrote." }
    } finally {
        if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
    }
}

# Runs one step for each application, so one that fails does not stop the rest, and says at the end which did.
function Invoke-Each([string[]]$Ids, [scriptblock]$Step) {
    $failed = @(foreach ($id in $Ids) {
        try { & $Step $id | Out-Host } catch { Write-Host "$id FAILED: $_" -ForegroundColor Red; $id }
    })
    if ($failed.Count) { Write-Host "`nFailed: $($failed -join ', ')" -ForegroundColor Red; exit 1 }
}

switch ($Command) {
    'list' {
        $apps.Keys | ForEach-Object {
            [pscustomobject]@{
                App = $_; Version = Get-CommitVersion $_; Repository = Get-RepoName $_
                Package = $apps[$_].setup ? 'setup' : $apps[$_].cpack ? 'setup, ZIP' : 'ZIP'
                Programs = $apps[$_].exes.Values -join ', '
            }
        } | Format-Table -AutoSize
    }
    'check' {
        Write-Host "SignTool     $(Find-SignTool)"
        Write-Host "NSIS         $(& (Find-Nsis) /VERSION)"
        try { Write-Host "Certificate  $((Assert-Certificate).Subject.Split(',')[0]), to $((Assert-Certificate).NotAfter.ToString('yyyy-MM-dd'))" }
        catch { Write-Warning $_ }
        try { gh auth status 2>&1 | Out-Null; Write-Host 'GitHub       signed in' } catch { Write-Warning 'gh is not signed in: gh auth login' }
        foreach ($id in $App.Count ? $App : $apps.Keys) {
            $root = Get-RepoRoot $id
            $version = Get-CommitVersion $id
            $problems = @(Get-RepoProblems $root -Fetch)
            if (git -C $root ls-remote --tags origin "refs/tags/v$version") { $problems += "v$version is released already" }
            $built = if (Test-Path -LiteralPath (Join-Path $dist "$id-$version")) { ', built' } else { '' }
            Write-Host ('{0,-12} {1,-7} {2}{3}' -f $id, $version, ($problems.Count ? ($problems -join '; ') : 'ready'), $built) `
                -ForegroundColor ($problems.Count ? 'Yellow' : 'Green')
        }
    }
    'trial' {
        $null = Assert-Certificate
        $work = Join-Path $dist 'work\trial'
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
        $stage = Join-Path $work 'stage'
        $null = New-Item -ItemType Directory -Force -Path (Join-Path $stage 'Licenses')
        Set-Content -LiteralPath (Join-Path $stage 'README.txt') -Value 'A trial of signing.'
        $setup = @{ name = 'Signing trial'; key = 'SigningTrial'; exe = 'trial.exe'; stem = 'trial'; exitHint = 'close it'
            dataFiles = @(); dataFolders = @() }
        $icon = Join-Path (Split-Path (Find-Nsis)) 'Contrib\Graphics\Icons\modern-install.ico'
        New-Setup $setup $icon 'https://github.com/ZacWalk' '1.0.0' $stage $work (Join-Path $work 'trial-setup.exe')
        Write-Host 'Signing works: a setup and its uninstaller were signed and timestamped. Nothing was installed.' -ForegroundColor Green
        Remove-Item -LiteralPath $work -Recurse -Force
    }
    'build' {
        if (-not $Unsigned) { $null = Assert-Certificate }
        $ids = $App.Count ? $App : @($apps.Keys)
        Invoke-Each $ids { param($id) Build-App $id }
    }
    'publish' {
        if (-not $App.Count) { throw 'Name what to publish: -App <name>[,<name>].' }
        if (($NotesFile -or $Attach) -and $App.Count -ne 1) { throw '-NotesFile and -Attach go with one application.' }
        Invoke-Each $App { param($id) if ($id -eq 'diffractor') { Publish-DiffractorBeta } else { Publish-App $id } }
    }
}
