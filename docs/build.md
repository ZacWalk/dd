# Building

How every repository builds, formats and checks itself, and what a change must pass before it is done.

## The wrappers

Each project repository carries its own `dd`: `./dd` (POSIX `sh`, for Linux and macOS) and `dd.ps1` (Windows PowerShell
5.1 and 7+). The build and test commands drive the repository's `CMakePresets.json` through CMake and CTest. On
Windows, `dd.ps1` finds the C++ build tools with `vswhere.exe` and loads `vcvarsall.bat` for x64, or arm64 on an Arm
host.

| Command | Does |
| --- | --- |
| `dd`, `dd help` | lists the repository's commands |
| `dd build` | configures and builds Debug and Release |
| `dd debug`, `dd release` | configures and builds one |
| `dd test` | builds and runs CTest, Debug and Release |
| `dd test-debug`, `dd test-release` | builds and runs CTest for one |
| `dd asan` | builds and runs the tests under the sanitizers ([testing.md](testing.md#sanitizers-and-analysis)) |
| `dd run [args]` | builds Release and runs the repository's program |
| `dd vs` | (Windows) opens the repository folder in Visual Studio |
| `dd fmt` | runs `clang-format` over the repository's sources |
| `dd clean` | removes this system's build folders |
| `dd env` | (Windows) brings the MSVC environment into the current shell |

Arguments after the command pass through to `cmake --build`, `ctest` or the program. A repository adds its own
commands - packaging, benchmarks, downloads - to its script, and `dd help` lists them. CI runs the same wrappers
([what it checks](#what-ci-checks)).

`dd vs` just opens the folder. With **C++ CMake tools for Windows** installed, Visual Studio configures the project
itself from `CMakeLists.txt` and `CMakePresets.json`; the wrapper generates no solution or project files.

- **Launch switches are not build options**: `-gpu` and `-cpu` choose an application's renderer
  ([apps.md](apps.md#rendering)), and `.\dd.ps1 run '-tool:list_windows'` makes one agent call and keeps the
  application's exit code. Both work on the executable as well.

### dd from any folder

This function in the PowerShell `$PROFILE` runs the `dd.ps1` of the repository the shell is in, and lets `dd env`
change the current shell:

```powershell
function dd {
	$dir = (Get-Location).Path
	$driver = $null
	while ($dir) {
		$candidate = Join-Path $dir 'dd.ps1'
		if (Test-Path -LiteralPath $candidate -PathType Leaf) { $driver = $candidate; break }
		$parent = Split-Path $dir
		if ($parent -eq $dir) { break }
		$dir = $parent
	}
	if (-not $driver) { Write-Host 'No dd.ps1 in this folder or above it.'; return }
	if ($args.Count -gt 0 -and $args[0] -eq 'env') { . $driver env; return }
	& $driver @args
}
```

## Dependencies

- **Pins are in `cmake/dd-dependencies.json`**, read by `cmake/dependencies.cmake`: a full Git commit or an HTTPS
  archive with its SHA-256. Third-party code is built by a recipe of the repository's own and keeps its own settings.
- **`DD_SIBLINGS`, on in every consumer, builds a sibling checkout instead of the pin.** A library's change reaches its
  consumers at once; a green local build says nothing about the pin, which a fresh clone and CI build. An API change
  updates every consumer in the same step ([workspace.md](workspace.md#what-depends-on-what)).

## C targets

- **`dd_c_target(target)`** (`cmake/dd-c.cmake`, vendored from dd) gives a first-party C target C17 without
  extensions, UTF-8 sources and [c.md](c.md#warnings)'s warnings, as errors unless `DD_WERROR` is off, and with MSVC
  a full link in every configuration: a corrupt incremental link faults at start, in no module. C++ builds at `/W4`.
  Third-party code is never passed to it.
- **Release builds are compiled for speed, never for size**: MSVC's `/O2` with `/Ob2` for C and C++, set at the top
  level before any library is added - a preset that builds `RelWithDebInfo` for its PDBs replaces that configuration's
  `/Ob1` - and GCC's `-O3`. `/GL` is used where it measured faster; libmug's kernels measured slower and opt out.
- **An application that opens files from anywhere ships with Control Flow Guard**: `/guard:cf` for the compiler, its
  libraries included, **and for the linker**, without which the compiled checks do nothing. `dumpbin /loadconfig` shows
  a non-zero `Guard CF function count` when it is on. Diffractor's and ImageWalker 3.0's Release builds have it.
- **`/guard:cf` with `/GL` links with `/LTCG`, never `/LTCG:incremental`**, which can leave assembled functions out of
  the guard's table: a checked call to one then ends the program, however valid it is. A non-zero count does not show
  the table is complete; Diffractor's
  [check_cfg_targets.py](../../diffractor/tools/check_cfg_targets.py) reads an x64 program and fails on an omission.
- **Debug and test builds** use what serves them.

## Formatting

- **Every repository carries the same `.clang-format`** - tabs, Allman braces, 120 columns - **and the same
  `.clang-tidy`**: its bug-finding and performance checks, less those that flag idioms used here on purpose. They change
  in every repository together.
- `.clang-format-ignore` names what is never formatted, and `// clang-format off` and `on` keep a hand-laid table.

## The checks

Every repository's CTest runs these with its tests:

- **`dd-h`** fails when `include/dd.h` or `tests/dd_test.h` differs from the sibling dd checkout
  ([dd-h.md](dd-h.md#changing-it)). Without a checkout - a lone clone, CI - it checks that each copy is present and
  carries its version guard.
- **`alloc-sites`** fails when `malloc`, `calloc`, `realloc`, `free`, `aligned_alloc`, `_aligned_malloc`,
  `_aligned_realloc`, `_aligned_free`, `strdup` or `_strdup` is called, or passed on as a function, in a C source other
  than an application's allocator and the fenced files listed beside the test, each with its reason
  ([memory.md](memory.md#the-allocator)). A library lists none of its own. The check is `cmake/alloc-sites.cmake`, run
  by CMake in script mode; ddc, fast-draw, low-ban and potato do not carry it yet.
- **An application's agent test** ([testing.md](testing.md#applications)).

## Analysis

- **`tools/analyze.ps1`**, at the workspace's root, runs the Clang Static Analyzer over the first-party code a
  repository's `.csa.psd1` names, against its build's `compile_commands.json`; `-Tidy` runs the repository's
  `.clang-tidy` instead. `-Project` chooses repositories, `-FilePattern` sources.
- **cppcheck** is a second opinion, over the same compile database:

  ```powershell
  & "C:\Program Files\Cppcheck\cppcheck.exe" --project=build\debug\compile_commands.json "--file-filter=*src\name.c" `
  	--enable=warning,performance,portability --inline-suppr --quiet --suppress=missingIncludeSystem
  ```

- **On Linux, GCC's `-fanalyzer`** is a third.

A finding is fixed or, where the analyzer is wrong, suppressed at its line with the reason beside it:
`// NOLINTNEXTLINE(check): why`.

## Packages

Windows packages are 64-bit, but for Diffractor and ImageWalker, which ship their 32-bit builds too: each build in a
setup and a portable ZIP of its own, the 64-bit build's under the names earlier releases' updaters fetch and the 32-bit
build's ending in `-x86`. Each setup installs on its own Windows alone, and an application's updater fetches the one
for the Windows it runs on. ImageWalker's Legacy Collection keeps one setup that carries both builds.

[release.md](release.md) says how the packages are made and published.

## Checking a change

A change is done when:

1. **It builds without a warning**, Debug and Release, with each compiler the repository supports, and `dd fmt` leaves
   it as it is.
2. **Its tests pass under the sanitizers**: AddressSanitizer, and fatal UndefinedBehaviorSanitizer under GCC. CI does
   not run them ([below](#what-ci-checks)).
3. **Nothing leaks**: every tally ends at zero, and a new call that allocates has a refusal sweep
   ([testing.md](testing.md#allocation)).
4. **The analyzers are clean** on what it touched.
5. **The rules hold**: `alloc-sites` and `dd-h` pass, and the change adds no macro, no `goto`, no `#if` outside a fenced
   file, and no cast [c.md](c.md) would not write.
6. **A library's consumers build and pass** against it, through `DD_SIBLINGS`, and an API change has updated them.

## What CI checks

CI makes **one Release build per platform** and runs its headless tests: on a push to the default branch, on a pull
request, and on demand. A platform is an operating system and a processor the repository supports, with one compiler.
A newer push cancels the run before it.

Everything longer is run locally, before pushing:

| Check | Command |
| --- | --- |
| Debug | `.\dd.ps1 build`, `.\dd.ps1 test-debug` |
| AddressSanitizer, MSVC | `.\dd.ps1 asan` |
| AddressSanitizer and UBSan, GCC | `./dd asan` on Linux or in WSL, for a repository that builds there |
| Static analysis | `pwsh tools/analyze.ps1 -Project <repo>` ([analysis](#analysis)) |
| x86, the Store build, a second compiler, emulators, long runs | the repository's `AGENTS.md` |

Do not add a sanitizer, a Debug build or a second compiler to a workflow; add it to the repository's `AGENTS.md`.

## Where this lives

- [`cmake/dd-c.cmake`](../cmake/dd-c.cmake): `dd_c_target` and `DD_WERROR`, the C settings and warnings.
- [`cmake/dd-h.cmake`](../cmake/dd-h.cmake): the `dd-h` check.
- [`sync.ps1`](../sync.ps1): copies the shared files out, and `-Check` reports the copies that differ.
- Each repository's own `dd`, `dd.ps1`, `CMakePresets.json` and `cmake/dependencies.cmake`, and its `cmake/alloc-sites.cmake`
  where it carries the check. [`tools/analyze.ps1`](../../tools/analyze.ps1) sits at the workspace's root.
