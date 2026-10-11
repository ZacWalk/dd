# dd

What every repository in the workspace shares: the master of [`dd.h`](dd.h), the header every library's interface is
written in; the test runner; the CMake checks; and the documents that say how the code is written, built and tested.
Each repository vendors copies of the files, so none depends on another to build.

This tree targets dd 0.4.0. The shared header is at `DD_H` 4.

## The documents

| Document | Holds |
| --- | --- |
| [workspace.md](docs/workspace.md) | the repositories, what depends on what, and commits |
| [c.md](docs/c.md) | the C: the language, names, attributes, errors and checks, a library's base, C++ |
| [memory.md](docs/memory.md) | who owns memory: the application's allocator, instance blocks, packed results, references, hand-offs, caches |
| [threads.md](docs/threads.md) | where work runs, and how its results come back current |
| [dd-h.md](docs/dd-h.md) | what dd.h defines, its rules, and how it changes |
| [apps.md](docs/apps.md) | an application on libdesktop: the run, views, events, binding, commands and agent mode |
| [build.md](docs/build.md) | the `dd` wrappers, dependencies, flags, formatting, the checks, analysis, and checking a change |
| [release.md](docs/release.md) | building, signing, packing and publishing the applications |
| [testing.md](docs/testing.md) | the test runner, allocation tallies, what a test may touch, and proving a test |
| [docs.md](docs/docs.md) | what each repository's Markdown holds, and its rules |

## The shared files

| Master | Copy | What it is |
| --- | --- | --- |
| [`dd.h`](dd.h) | `include/dd.h` | the definitions the libraries share ([dd-h.md](docs/dd-h.md)) |
| [`dd_test.h`](dd_test.h) | `tests/dd_test.h` | the C test runner ([testing.md](docs/testing.md)) |
| [`cmake/dd-c.cmake`](cmake/dd-c.cmake) | `cmake/dd-c.cmake` | `dd_c_target(target)`: C17 and the warnings, as errors unless `DD_WERROR` is off |
| [`cmake/dd-h.cmake`](cmake/dd-h.cmake) | `cmake/dd-h.cmake` | the `dd-h` test: fails when a repository's copies differ from this checkout |

A change starts here and is copied out in the same step by [`sync.ps1`](sync.ps1):

```powershell
pwsh dd/sync.ps1                        # refresh every repository that has a copy
pwsh dd/sync.ps1 -Repos libfiles,lib64  # add or refresh these
pwsh dd/sync.ps1 -Check                 # report copies that differ, and fail; change nothing
```

## The repositories

- **Libraries and the compiler:** [ddc](https://github.com/ZacWalk/ddc), [lib64](https://github.com/ZacWalk/lib64),
  [libcandledb](https://github.com/ZacWalk/libcandledb), [libdesktop](https://github.com/ZacWalk/libdesktop),
  [libdos](https://github.com/ZacWalk/libdos), [libfiles](https://github.com/ZacWalk/libfiles),
  [libfindata](https://github.com/ZacWalk/libfindata), [libmug](https://github.com/ZacWalk/libmug),
  [libnncpu](https://github.com/ZacWalk/libnncpu)
- **Applications and benchmarks:** [diffractor](https://github.com/ZacWalk/diffractor),
  [ergo-active](https://github.com/ZacWalk/ergo-active), [fast-draw](https://github.com/ZacWalk/fast-draw),
  [imagewalker](https://github.com/ZacWalk/imagewalker), [low-ban](https://github.com/ZacWalk/low-ban),
  [potato](https://github.com/ZacWalk/potato), [price-app](https://github.com/ZacWalk/price-app),
  [rethinkify](https://github.com/ZacWalk/rethinkify), [stuntcarracer](https://github.com/ZacWalk/stuntcarracer),
  [sys-mate](https://github.com/ZacWalk/sys-mate), [vector-experiments](https://github.com/ZacWalk/vector-experiments),
  [zpilot](https://github.com/ZacWalk/zpilot)
