# Releasing

How the applications are built, signed, packed and published from a developer's machine.
[`release.ps1`](../release/release.ps1) does it for the small applications [`apps.json`](../release/apps.json) lists,
one program each, or a few, with everything linked in. Diffractor and ImageWalker pack themselves
([below](#diffractor-and-imagewalker)).

## What is released

| Application | Package |
| --- | --- |
| sys-mate, ergo-active | a setup |
| rethinkify | its own setup, and a ZIP |
| potato, zpilot, fast-draw, low-ban, price-app, llmcpu (libnncpu), ddc, libdos, app8bit (lib64) | a ZIP |

Every package is 64-bit. It holds the programs, `README.txt`, the licence, `Licenses\` with the notices of what is
linked in, and `SOURCE.txt` with the commit of each. Beside it is `SHA256SUMS.txt`.

## Making a release

You need Visual Studio, the Windows SDK, NSIS, PowerShell 7.4, `gh` signed in, and the signing certificate, which
SimplySign Desktop provides once you log in.

```powershell
pwsh dd/release/release.ps1 check                        # what is ready, and what is not
pwsh dd/release/release.ps1 trial                        # prove signing works, on a throwaway setup
pwsh dd/release/release.ps1 build -App potato            # build, test, sign and pack; all of them without -App
pwsh dd/release/release.ps1 publish -App potato -DryRun  # show the GitHub release
pwsh dd/release/release.ps1 publish -App potato          # make it, and its tag
```

- **A build takes a commit, not the working tree.** It clones `HEAD` into `dist\work`, builds with the pinned
  dependencies and runs the headless tests. `HEAD` must be pushed and nothing left uncommitted.
- **The version is the one in `CMakeLists.txt`**: raise it, commit and push before building the next release.
- **Packages land in `dist\<app>-<version>`.** `-Force` replaces one.
- **`-Unsigned` builds a package to look at**, in `dist\unsigned`. It cannot be published.
- **`-Draft` leaves the release as a draft** on GitHub. `-NotesFile` puts what is new at the top of the notes, and
  `-Attach` adds files, such as Rethinkify's Debian package.

A libdos release is made here too. Its own workflow still runs on a pushed `v*` tag, and leaves a release that exists
alone.

## The setup

[`setup.nsi`](../release/setup.nsi) is shared, and `apps.json` gives each application's part under `setup`. It installs
for one user in `%LOCALAPPDATA%\Programs\<name>`, without administrator rights, with a Start menu shortcut and an entry
in Windows Settings.

- `/S` installs or removes silently, and `/D=<folder>`, last and unquoted, chooses another folder.
- It never ends a running application: it asks the user to close it, and a silent run stops with exit code 2.
- Uninstalling keeps settings and history unless the user ticks their removal, and removes only files it knows.
- ergo-active's offers to start it at sign-in, which is off unless it was on.

## Diffractor and ImageWalker

Diffractor's `.\dd.ps1 desktop` builds, tests and signs its four packages, and raises the build number, which must be
committed and pushed. `.\dd.ps1 release` then makes the stable release, and `release.ps1 publish -App diffractor` a
beta instead: a prerelease tagged `v<version>-beta`, on GitHub alone and never the latest.

ImageWalker's `tools\package-release.ps1` and `tools\publish-release.ps1` do the same for it.

## Where this lives

- [`release/release.ps1`](../release/release.ps1): the commands above.
- [`release/apps.json`](../release/apps.json): each application's name, preset, build options, programs, extra files and setup.
- [`release/setup.nsi`](../release/setup.nsi): the shared setup.
- [`release/licenses/`](../release/licenses): the licences of code ported into a library, which no dependency carries.
