#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
# The project and its sibling side by side, as a developer keeps a library's checkout beside an application.
$workspace = Join-Path ([IO.Path]::GetTempPath()) ('dd-siblings-' + [guid]::NewGuid().ToString('N'))
$project = Join-Path $workspace 'app'
$sibling = Join-Path $workspace 'siblib'
[IO.Directory]::CreateDirectory($project) | Out-Null
[IO.Directory]::CreateDirectory($sibling) | Out-Null
function Check-DD([string[]]$Values, [int]$Expected = 0) {
    $output = & pwsh -NoProfile -File (Join-Path $root 'dd.ps1') --project $project --json @Values
    if ($LASTEXITCODE -ne $Expected) { throw "Unexpected result ($LASTEXITCODE, expected $Expected): $output" }
    return $output | ConvertFrom-Json
}
$null = Check-DD @('init', '--type', 'cli', '--name', 'sibling-test')

# The sibling marks what it builds, so the application can tell it came from there and not from a pin.
[IO.File]::WriteAllText((Join-Path $sibling 'CMakeLists.txt'), @"
cmake_minimum_required(VERSION 3.24)
project(siblib LANGUAGES CXX)
add_library(siblib INTERFACE)
target_compile_definitions(siblib INTERFACE SIBLIB_FROM_SIBLING=1)
"@)
$main = Join-Path $project 'src/main.cpp'
[IO.File]::WriteAllText($main, "#ifndef SIBLIB_FROM_SIBLING`n#error The sibling checkout was not used`n#endif`n" + [IO.File]::ReadAllText($main))
$lists = Join-Path $project 'CMakeLists.txt'
$text = [IO.File]::ReadAllText($lists)
$text = $text.Replace('include("${CMAKE_CURRENT_SOURCE_DIR}/.dd/dependencies.cmake")',
    "option(DD_SIBLINGS `"Build siblings`" ON)`ninclude(`"`${CMAKE_CURRENT_SOURCE_DIR}/.dd/dependencies.cmake`")")
$text = $text.Replace('add_executable(app src/main.cpp)', "add_executable(app src/main.cpp)`ntarget_link_libraries(app PRIVATE siblib)")
[IO.File]::WriteAllText($lists, $text)

# The pin names a host that never resolves, so building it rather than the sibling fails at once.
$path = Join-Path $project 'cmake/dd-dependencies.json'
$pin = '0123456789abcdef0123456789abcdef01234567'
function Write-Declaration([string]$Sibling) {
    $entry = [ordered]@{ url = 'https://example.invalid/siblib.git'; commit = $pin; method = 'fetchcontent' }
    if ($Sibling) { $entry.sibling = $Sibling }
    [IO.File]::WriteAllText($path, ([ordered]@{ schema = 1; dependencies = [ordered]@{ siblib = $entry } } | ConvertTo-Json -Depth 5))
}

Write-Declaration '../siblib'
$list = Check-DD @('dep', 'list')
$entry = $list.data.dependencies[0]
if ($entry.sibling -ne '../siblib' -or -not $entry.siblingPresent -or $entry.recordedCommit -ne $pin) { throw "dep list misreports the sibling: $($entry | ConvertTo-Json -Compress)" }

$built = Check-DD @('build', 'debug')
$platform = if ($IsWindows) { 'x64-windows' } else { 'x64-linux' }
$cache = Join-Path $project "build/$platform/debug/_deps"
if (Test-Path (Join-Path $cache "siblib-$pin-src")) { throw 'The pin was fetched although the sibling was used.' }
if (-not (Test-Path (Join-Path $cache 'siblib-sibling-build'))) { throw 'The sibling was not built in its own binary directory.' }

# A build tree from before the declaration may name the sibling as an override: that is forgotten. Any other override
# would bypass the pin, and is refused.
$withSiblings = [IO.File]::ReadAllText($lists)
$include = 'include("${CMAKE_CURRENT_SOURCE_DIR}/.dd/dependencies.cmake")'
function Write-Override([string]$Folder) {
    $line = 'set(FETCHCONTENT_SOURCE_DIR_SIBLIB "${CMAKE_CURRENT_SOURCE_DIR}/../' + $Folder + '" CACHE PATH "" FORCE)'
    [IO.File]::WriteAllText($lists, $withSiblings.Replace($include, "$line`n$include"))
}
Write-Override 'siblib'
$null = Check-DD @('build', 'debug')
[IO.Directory]::CreateDirectory((Join-Path $workspace 'other')) | Out-Null
[IO.File]::WriteAllText((Join-Path $workspace 'other/CMakeLists.txt'), "cmake_minimum_required(VERSION 3.24)`nproject(other)`n")
Write-Override 'other'
$refused = Check-DD @('build', 'debug') 1
if (($refused.errors -join ' ') + ($refused.logs -join ' ') -notmatch 'Source overrides bypass recorded pins') { throw "An override other than the sibling was not refused: $($refused | ConvertTo-Json -Compress -Depth 6)" }
[IO.File]::WriteAllText($lists, $withSiblings)
Remove-Item -LiteralPath (Join-Path $project 'build') -Recurse -Force

# A sibling is one folder beside the project and belongs to a Git dependency only.
foreach ($bad in @('../../escape', '/absolute', 'siblib', '..\siblib')) {
    Write-Declaration $bad
    $null = Check-DD @('dep', 'list') 5
}
[IO.File]::WriteAllText($path, '{"schema":1,"dependencies":{"siblib":{"url":"https://example.invalid/siblib.tar.gz","sha256":"' + ('0' * 64) + '","method":"fetchcontent","sibling":"../siblib"}}}')
$null = Check-DD @('dep', 'list') 5

# With the switch off the pin is what builds, so the unresolvable host fails the configure - and an override naming
# the sibling is forgotten there too, not refused, since the pin is what the project asked for. dd caches nothing for
# the switch, so the same build tree follows the project when it turns the switch back on.
Write-Declaration '../siblib'
$line = 'set(FETCHCONTENT_SOURCE_DIR_SIBLIB "${CMAKE_CURRENT_SOURCE_DIR}/../siblib" CACHE PATH "" FORCE)'
[IO.File]::WriteAllText($lists, $withSiblings.Replace('option(DD_SIBLINGS "Build siblings" ON)', '').Replace($include, "$line`n$include"))
$pinned = Check-DD @('build', 'debug') 1
$said = ($pinned.errors -join ' ') + ($pinned.logs -join ' ')
if ($said -match 'Source overrides bypass recorded pins' -or $said -notmatch 'example\.invalid') { throw "With the switch off, the pin was not what failed: $($pinned | ConvertTo-Json -Compress -Depth 6)" }
[IO.File]::WriteAllText($lists, $withSiblings)
$null = Check-DD @('build', 'debug')
Write-Host "PASS: a declared sibling builds instead of the pin when switched on, an old override naming it is forgotten and any other refused, dep list reports and validates it, the pin builds when switched off, and a build tree configured without the switch follows it once on. Fixture: $workspace"
exit 0
