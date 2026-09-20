# Copies dd's shared files into the repositories beside it, byte for byte: dd.h to include/dd.h, dd_test.h to
# tests/dd_test.h, and cmake/dd-h.cmake (the check that the copies match) and cmake/dd-c.cmake (the C settings of
# docs/c.md) to cmake/. With no -Repos it refreshes every sibling that already has an include/dd.h; -Repos names
# repositories to add or refresh.
#
#   pwsh dd/sync.ps1                       # refresh every copy
#   pwsh dd/sync.ps1 -Repos libfiles,lib64 # add or refresh these
#   pwsh dd/sync.ps1 -Check                # report copies that differ, change nothing

param(
	[string[]] $Repos,
	[switch] $Check
)

$ErrorActionPreference = 'Stop'
$Repos = @($Repos | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$dd = $PSScriptRoot
$workspace = Split-Path $dd -Parent
$files = @(
	@{ Master = 'dd.h'; Copy = 'include\dd.h' },
	@{ Master = 'dd_test.h'; Copy = 'tests\dd_test.h' },
	@{ Master = 'cmake\dd-h.cmake'; Copy = 'cmake\dd-h.cmake' },
	@{ Master = 'cmake\dd-c.cmake'; Copy = 'cmake\dd-c.cmake' }
)

if ($Repos.Count -eq 0) {
	$Repos = Get-ChildItem $workspace -Directory |
		Where-Object { $_.FullName -ne $dd -and (Test-Path (Join-Path $_.FullName 'include\dd.h')) } |
		ForEach-Object { $_.Name }
}

$differ = 0
foreach ($repo in $Repos) {
	$root = Join-Path $workspace $repo
	if (-not (Test-Path (Join-Path $root 'CMakeLists.txt'))) {
		throw "sync: $root is not a repository with a CMakeLists.txt"
	}
	foreach ($f in $files) {
		$master = Join-Path $dd $f.Master
		$copy = Join-Path $root $f.Copy
		$same = (Test-Path $copy) -and
			(([IO.File]::ReadAllText($master) -replace "`r", '') -ceq ([IO.File]::ReadAllText($copy) -replace "`r", ''))
		if ($same) { continue }
		$differ++
		if ($Check) {
			Write-Output "differs: $repo\$($f.Copy)"
		} else {
			New-Item -ItemType Directory -Force (Split-Path $copy -Parent) | Out-Null
			Copy-Item $master $copy -Force
			Write-Output "copied:  $repo\$($f.Copy)"
		}
	}
}
if ($Check -and $differ -gt 0) { exit 1 }
Write-Output "$($Repos.Count) repositories, $differ files $(if ($Check) { 'differ' } else { 'copied' })"
