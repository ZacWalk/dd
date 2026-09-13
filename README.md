# dd

Each of my C and C++ repositories carries its own `dd`: small, self-contained wrapper scripts — `./dd` on Linux and macOS, and `dd.ps1` on Windows — that drive standard `CMakePresets.json`, CMake, and CTest directly.

## How it works

| Layer | Files | Role |
| --- | --- | --- |
| **Unix entry script** | `./dd` | Small POSIX `/bin/sh` dispatcher (no PowerShell dependency) that detects Linux or macOS and runs `cmake --preset`, `cmake --build --preset`, and `ctest --preset`. |
| **Windows entry script** | `dd.ps1` | Self-contained PowerShell script (compatible with Windows PowerShell 5.1 and PowerShell 7+) that locates Visual Studio via `vswhere.exe`, loads `vcvarsall.bat` for `x64` (or `arm64` on an Arm host, where the repository builds for Arm), and invokes `cmake`, `ctest`, or project scripts. |
| **Build & test graph** | `CMakeLists.txt`, `CMakePresets.json` | Owns configure, build (Ninja with `-k 0`), and CTest presets. |
| **Pinned dependencies** | `cmake/dependencies.cmake`, `cmake/dd-dependencies.json` | Pure-CMake `FetchContent`/`ExternalProject` pins (full Git commits or SHA-256-verified HTTPS archives), with an optional `DD_SIBLINGS` toggle to build local sibling checkouts during development. |
| **Repo-specific tools** | `tools/*.py`, `tools/*.ps1` | Cross-platform helpers in Python and Windows-only packaging/release scripts in PowerShell, called directly from `dd` / `dd.ps1` with no config file or plugin protocol. |

## Common commands

Running `./dd` or `.\dd.ps1` (or `dd` with the profile helper below) with no arguments prints the commands available in that repository.

| Command | Action |
| --- | --- |
| `dd` / `dd help` | Print the commands available in the current repository |
| `dd build` | Configure and build Debug and Release |
| `dd debug` / `dd release` | Configure and build a single configuration |
| `dd test` | Build and run CTest for Debug and Release |
| `dd test-debug` / `dd test-release` | Build and run CTest for a single configuration |
| `dd run [args...]` | Build Release and run the default executable (apps and CLIs) |
| `dd clean` | Remove build directories for the current OS |
| `dd fmt` | Run `clang-format` on repository sources |
| `dd env` | *(Windows)* Import the MSVC toolchain environment into the current shell |
| `dd ide` | *(Windows, where configured)* Generate the Visual Studio solution |

Extra arguments pass straight through to `cmake --build`, `ctest`, or the launched binary. Repositories with custom workflows (packaging, benchmarking, help checks, layout tests, etc.) add them directly to their script's `case`/`switch`.

CI can run the same wrappers, with the configuration and test labels chosen by each repository's workflow.

## Windows PowerShell profile helper

To run `dd` from any directory inside a repository without typing `.\dd.ps1` — and to let `dd env` dot-source the MSVC environment into your current shell — add this function to your `$PROFILE`:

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

    if (-not $driver) {
        Write-Host 'No dd.ps1 found in this directory or any parent directory.'
        $children = Get-ChildItem -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path (Join-Path $_.FullName 'dd.ps1') } |
            Select-Object -ExpandProperty Name
        if ($children) {
            Write-Host "`nProjects here:"
            $children | ForEach-Object { Write-Host "  $_" }
            Write-Host "`nRun inside a project folder, e.g.: cd $($children[0]); dd"
        }
        return
    }

    if ($args.Count -gt 0 -and $args[0] -eq 'env') {
        . $driver env
        return
    }

    & $driver @args
}
```

## Repositories using this approach

- **Libraries & compilers:** [ddc](https://github.com/ZacWalk/ddc), [lib64](https://github.com/ZacWalk/lib64), [libcandledb](https://github.com/ZacWalk/libcandledb), [libdesktop](https://github.com/ZacWalk/libdesktop), [libdos](https://github.com/ZacWalk/libdos), [libfiles](https://github.com/ZacWalk/libfiles), [libfindata](https://github.com/ZacWalk/libfindata), [libmug](https://github.com/ZacWalk/libmug), [libnncpu](https://github.com/ZacWalk/libnncpu)
- **Applications & benchmarks:** [diffractor](https://github.com/ZacWalk/diffractor), [ergo-active](https://github.com/ZacWalk/ergo-active), [fast-draw](https://github.com/ZacWalk/fast-draw), [imagewalker](https://github.com/ZacWalk/imagewalker), [low-ban](https://github.com/ZacWalk/low-ban), [potato](https://github.com/ZacWalk/potato), [price-app](https://github.com/ZacWalk/price-app), [rethinkify](https://github.com/ZacWalk/rethinkify), [stuntcarracer](https://github.com/ZacWalk/stuntcarracer), [sys-mate](https://github.com/ZacWalk/sys-mate), [vector-experiments](https://github.com/ZacWalk/vector-experiments), [zpilot](https://github.com/ZacWalk/zpilot)
