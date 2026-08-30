# Adopting dd in an existing application

dd fits around a working CMake build without rewriting it, and migrates nothing
automatically. Keep application behaviour in CMake, presets and project-owned scripts;
never fork the driver, and never run `init` in a populated repository.

1. From outside the application, run `dd adopt --dry-run --project <folder>`, so the
   installed driver answers rather than any `dd.ps1` the application has. It changes
   nothing, and reports the root's files, declared dependencies, an existing `dd.ps1`
   whose commands need review before it is replaced, and declared URLs that
   `CMakeLists.txt` also fetches.
2. Vendor dd's `dd.ps1` and `.dd/` unchanged.
3. Write a data-only [`dd.psd1`](cli.md#the-project-file) naming the application's own
   presets, CMake targets and output paths; target IDs need not match executable names.
   Give a target a `test-label` if `--app` should select its tests, declare a library as
   `kind = 'library'` with `{libprefix}` and `{lib}` paths, and point
   `project.default-target` at an executable ([targets](cli.md#targets)).
4. Choose who owns the dependency pins: dd, in `cmake/dd-dependencies.json`, or the
   application's CMake ([ownership](dependencies.md#ownership)). Archive pins and
   `application` recipes let dd own pins while the application keeps special integration.
5. Declare the tools and Visual Studio components the build needs - ATL, say - in
   `requirements` ([toolchain.md](toolchain.md#requirements)).

## Optional Clang Static Analyzer pass

`tools/analyze.ps1`, in the source checkout, scans the sibling repositories that opt in
with a `.csa.psd1`, independently of `dd build` and the normal `.clang-tidy` checks. Run
it from an x64 Visual Studio developer shell with a full LLVM installation on `PATH`;
Visual Studio's formatting-only LLVM component can lack the builtin `cpuid.h` that
DirectXMath needs, so give it matching Clang resource headers.

```powershell
.\dd\tools\analyze.ps1 -List
.\dd\tools\analyze.ps1
.\dd\tools\analyze.ps1 -Project libfiles -FilePattern '*decode_psd.cpp'
```

- `.csa.psd1`'s `Build` names a configured Ninja build with
  `CMAKE_EXPORT_COMPILE_COMMANDS=ON`; `Paths` lists Git pathspecs of owned sources and
  headers only, such as `@('src','tests',':!src/imported')`.
- Only those tracked files that are in the build database are analyzed; no dependency tree
  is scanned and no source modified. Included SDK and dependency headers must still parse.
- `-BuildDir` analyzes another build of one project; `-ClangTidy` names another
  `clang-tidy`, such as one that carries its own resource headers.
- The printed output directory holds the inputs, owned files absent from the build,
  per-file traces, deduplicated findings and exit codes. Parse failures fail the run;
  analyzer warnings are for review, not build failures.

Every Clang Static Analyzer checker runs except four: padding and bounded-function advice
(noise here), enum casts outside the enumerators (how flag enums combine values) and
floating-point loop counters (which step time and coordinates on purpose, as the shared
`.clang-tidy` also allows).

`-Tidy` instead runs each project's own `.clang-tidy` checks over the same files,
reporting every warning in owned code.

## Phase presets

Each configuration names one preset for every phase, or one for each:

```powershell
build = @{
    'x64-windows' = @{
        debug = @{ configure = 'native-debug'; build = 'compile-debug'; test = 'check-debug' }
        release = @{ configure = 'native-release'; build = 'compile-release'; test = 'check-release' }
        ide = 'visual-studio'
    }
}
```

Build and test presets must reference their mapped configure preset. dd resolves
`include`s, inheritance and conditions to find each preset's build directory, and rejects
a hidden preset or one whose condition excludes the host; CMake still does the work. Path
macros cover the source and file directories, the preset name, the host system name and
environment values. Presets and build directories must stay inside the project, and an
unknown macro or a linked path fails rather than being guessed.

`clean` trusts only the build directory dd recorded at the last configure
([how](implementation.md#configure-and-build)), so reconfigure after changing presets or
the manifest. A tree that configurations share - Ninja Multi-Config, a Visual Studio
generator, or two mappings naming one directory - needs `clean both`: a
single-configuration request never removes another configuration's files.

`dd ide` configures only the declared `ide` preset; dd invents no build directory and
changes no generator. The scaffold's `windows-ide` preset leaves the generator to CMake's
default, so an existing application should name the Visual Studio generator it supports.
