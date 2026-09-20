# The workspace

Twenty-two repositories, all at `github.com/ZacWalk/*`, checked out side by side in one folder. The folder is not a
repository: every change is made, and committed, inside one of them, and each repository's `AGENTS.md` governs work
there. What holds across them is in these documents.

## The repositories

| Repository | What it is | Prefix |
| --- | --- | --- |
| [dd](https://github.com/ZacWalk/dd) | the shared header, test runner, CMake checks and these documents | `dd_` |
| [libdesktop](https://github.com/ZacWalk/libdesktop) | the desktop platform: base, sys, web, text, draw, ui and platform | `ld_` `sys_` `web_` `txt_` `draw_` `ui_` `pf_` |
| [libfiles](https://github.com/ZacWalk/libfiles) | reading and updating media files: metadata, codecs, raw | `lf_` |
| [lib64](https://github.com/ZacWalk/lib64) | a Commodore 64 emulator, as a library and an application | `c64_` |
| [libdos](https://github.com/ZacWalk/libdos) | an emulator for 16-bit DOS programs, with its tools | `dos_` |
| [libmug](https://github.com/ZacWalk/libmug) | face detection and recognition | `mug_` |
| [libnncpu](https://github.com/ZacWalk/libnncpu) | AI on the CPU: language models (llmcpu) and a multilayer perceptron (mlp) | `llmcpu_` `mlp_` |
| [libcandledb](https://github.com/ZacWalk/libcandledb) | a time-series store for market ticks and candles | `cdb_` |
| [libfindata](https://github.com/ZacWalk/libfindata) | financial-data acquisition | `fg_` |
| [ddc](https://github.com/ZacWalk/ddc) | an optimising C compiler | by part: `ir_`, `xe_`, `i86_` |
| [diffractor](https://github.com/ZacWalk/diffractor) | a photo, video and audio organizer | `df_` |
| [imagewalker](https://github.com/ZacWalk/imagewalker) | an image browser and viewer: 3.0, and the preserved 1.0 and 2.x | `iw3_`, `iw_` |
| [potato](https://github.com/ZacWalk/potato) | a sample browser, on its own HTML and CSS engine | `pt_`, engine `wv_` |
| [rethinkify](https://github.com/ZacWalk/rethinkify) | a code reviewer, navigator and editor | `rt_` |
| [fast-draw](https://github.com/ZacWalk/fast-draw) | a vector drawing app for diagrams and sketches | `fd_` |
| [low-ban](https://github.com/ZacWalk/low-ban) | an experiment in keeping faces readable on a 20 kbit/s video call | `lb_` |
| [sys-mate](https://github.com/ZacWalk/sys-mate) | a system monitor | `sm_` |
| [ergo-active](https://github.com/ZacWalk/ergo-active) | a break reminder | `ea_` |
| [stuntcarracer](https://github.com/ZacWalk/stuntcarracer) | a port of Geoff Crammond's 1989 racing game | `scr_` |
| [zpilot](https://github.com/ZacWalk/zpilot) | a gravity-and-thrust cave flyer | `zp_` |
| [price-app](https://github.com/ZacWalk/price-app) | can a reinforcement-learning agent learn to day trade? | `pa_` |
| [vector-experiments](https://github.com/ZacWalk/vector-experiments) | a SIMD and sorting microbenchmark, with no dependencies | `vx_` |

- **Everything is C17** ([c.md](c.md)). C++ is used only where a system or third-party interface is C++, behind a
  fenced file with a C interface ([c.md](c.md#fenced-c)); macOS's system interfaces are reached from Objective-C files of the
  same kind.
- **Windows x64 first**; libdesktop and several of the applications on it also build for Linux and macOS. Each
  repository's README says where it runs.

## What depends on what

| Library | Used by | For |
| --- | --- | --- |
| dd | every repository | `dd.h`, `dd_test.h` and the CMake checks, vendored ([dd-h.md](dd-h.md)) |
| libdesktop | diffractor, imagewalker 3.0, potato, rethinkify, fast-draw, low-ban, sys-mate, ergo-active, stuntcarracer, zpilot, price-app's viewer, lib64's host, libdos's dui | the platform and the views UI ([apps.md](apps.md)) |
| | libdos's demu, dimg and folder host; libnncpu's llmcpu | sys, and web for llmcpu's downloads |
| libfiles | diffractor, imagewalker | media files |
| | fast-draw, zpilot | PNG alone |
| lib64 | diffractor, imagewalker 3.0 | SID tunes, disks, tapes and cartridges |
| libmug | diffractor | face detection and recognition, in plain C (Highway only in its tests) |
| | low-ban | face detection alone |
| ddc | libdos | the DOS target, linked into demu as a library |
| libcandledb | price-app | the market-data store |
| libfindata | price-app | SEC, FRED, CFTC and FINRA acquisition, and its transport |
| libnncpu | price-app | mlp alone: the DQN agent's network |

Third-party code - FFmpeg and libopenmpt for Diffractor and ImageWalker 3.0, YuNet's and SFace's weights for libmug,
zlib for price-app, and each library's own - is pinned in the consuming repository's `cmake/dd-dependencies.json` and
built by a recipe of its own ([build.md](build.md#dependencies)).

- **A library's checkout beside its consumer is what the consumer builds** (`DD_SIBLINGS`), so a library's change
  reaches every consumer at once.
- **An API change updates every consumer in the same step**: no compatibility aliases, forwarding headers, facades or
  shim targets.
- **When a shared library's trade-off arises, Diffractor's experience wins** and the others adapt.

## Commits

A commit message is one imperative sentence on one line: no body, no trailing period, no trailers.
