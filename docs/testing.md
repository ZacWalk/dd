# Testing

How every repository tests: the shared runner, what a test may and may not touch, and how a test proves it can fail.
[build.md](build.md#checking-a-change) says what a change must pass before it is done.

## The runner

Tests are C, on [`dd_test.h`](../dd_test.h), which every repository vendors at `tests/dd_test.h`. A test is a function
of a `dd_test*`, a suite is a static array of named cases, and `main` hands the suites to `dd_test_main`, which runs
those the command line names and prints a line before each test and one after it, then a summary:

```text
RUN   scan.jpeg_exif
PASS  scan.jpeg_exif (14 checks)
RUN   scan.png_text
FAIL  scan.png_text: scan_tests.c:88: expected 3, got 2 (result.count)
RUN   kernels.avx2
SKIP  kernels.avx2: no AVX2 here
```

```c
static void png_text(dd_test* t)
{
	dd_view_u8 file = dd_test_fixture(t, "text.png"); /* from --data; held until the test ends */
	xx_scan_result result = {0};
	DD_EXPECT_OK(t, xx_scan(file, t->alloc, &result)); /* t->alloc: the test's tally */
	DD_EXPECT_EQ_U64(t, 3, result.count);
	xx_scan_free(&result, t->alloc);
}

static const dd_test_case scan_cases[] = {{"png_text", png_text}};
static const dd_test_suite scan_suite = {"scan", scan_cases, 1};

int main(int argc, char** argv)
{
	static const dd_test_suite* const suites[] = {&scan_suite};
	return dd_test_main(argc, argv, suites, 1);
}

/* The crash handlers, which need the system's headers. */
#define DD_TEST_MAIN 1
#include "dd_test.h"
```

| What | For |
| --- | --- |
| `DD_EXPECT`, `DD_EXPECT_EQ_U64`, `_EQ_I64`, `_NEAR`, `_STATUS`, `_OK`, `_STR`, `_BYTES` | a check, with the expression's text and its place; the only macros |
| `t->alloc` | the test's tally: an allocator over `malloc` that counts what is live |
| `dd_test_refuse_each(t, fn, ctx)` | runs a call once, then once for each of its allocations, refusing it |
| `dd_test_fixture(t, name)` | a file from `--data`, held until the test ends |
| `dd_test_write_output(t, name, bytes)` | what a test made, to `--out`, for a person to look at |
| `dd_test_skip(t, reason)`, `dd_test_note(t, text)` | a test that cannot run here, and why; a line beside its result |

The arguments are name patterns (`*` and `?`, case-insensitive, against `suite.case`; none runs all), `--data DIR`,
`--out DIR` and `--list`; `--` ends them. CTest runs each repository's test programs (`dd test`, `dd test-debug`,
`dd test-release`).

## Crashes

A test that crashes ends the run with a report on stderr, below its `RUN` line:

```text
RUN   scan.png_text
fault: exception 0xc0000005 (access violation) at 0x00007ff6a1b2c3d4
access: read 0x0000000000000010
case: scan.png_text
  at png_text_read (C:\src\scan\png_text.c:42)
  at scan_png (C:\src\scan\scan.c:118)
dump: C:\build\out\scan-tests-crash-4242.dmp
```

- **On Windows** each frame is named from the program's PDB, or given as `module+0xoffset` in a system DLL or in a
  module whose PDB is missing or doesn't match it, since a PDB left by an earlier link would name it wrongly; a minidump
  goes into `--out`, or beside the program, as `<program>-crash-<pid>.dmp`; and the run ends with the exception's code:
  `0xc0000005` for an access violation, `0xc00000fd` for a stack overflow. An abort, an invalid parameter to the C
  runtime and a failed check of the Debug C runtime (`_ASSERTE`, the debug heap) are reported the same way and end it
  with 3. Under a debugger, it breaks instead.
- **On Linux and macOS** each frame is printed as `backtrace_symbols_fd` prints it, `module(+offset) [address]`, for
  `addr2line -e module offset`: programs are not linked with `-rdynamic`, so a frame in the program has no name. The run
  ends by the signal, which a shell shows as 139 for a fault and 134 for an abort.
- **What no handler sees leaves the `RUN` line last**, naming the case: a fast fail, and on Linux and macOS a stack
  overflow, but for one on the main thread of a program whose file with `main` can see `sigaltstack`. Strict C17 hides
  it on Linux, and with it `SA_SIGINFO`, which the `access:` line needs; `dd asan` reports both.
- **Under a sanitizer** only an abort is caught: the sanitizer reports a fault itself, and better.
- **The handlers need the system's headers**, so a test program's file with `main` ends by defining `DD_TEST_MAIN` and
  including dd_test.h again, as above.
- **An application's own reporter**, libdesktop's, keeps working in its tests: it replaces the runner's while it is
  installed, and restores it after.

## Allocation

- **Every test ends with its tally at zero.** It fails if anything is live, if it frees what it did not allocate, or if
  it checked nothing.
- **Every call that allocates has a refusal sweep**: `dd_test_refuse_each` runs it once, which must succeed, then once
  for each allocation it made, refusing that one. Each run must fail with a status other than `DD_OK` and leave nothing
  live. Past 512 allocations, 256 spread across them are refused.
- **A test whose calls allocate on other threads** gives its tally a lock (`dd_tally.lock`, `unlock`).

## What a test may touch

- **Tests run headless** and print their results to the console. A window is offscreen: cloaked on Windows, SDL's
  offscreen driver on Linux and its dummy one on macOS.
- **Never the user's state**: no profile, registry, clipboard or real settings. A test makes its files in a folder of
  the run's own, which the runner removes, and which a later run removes where the run was killed.
- **Intrusive tests run only when asked**: `LD_TEST_CLIPBOARD_TAKEOVER`, `LD_TEST_FILE_DIALOGS`, `LD_TEST_TRAY_ICON`
  and `LD_TEST_SPELLING_USER_DICTIONARY`.
- **No test depends on another**, on the order tests run in, on the clock, or on the machine's fonts and scale: a test
  that waits for work drains the queues and the mailbox it posted to, and layout is measured through a stub measurer.

## Applications

- **Every application on libdesktop has an agent test** (`libdesktop_add_agent_test()`): it starts the application
  with `-mcp`, lists its tools, windows and views, reads its snapshot, takes a screenshot, reads its log and ends the
  session, headless on Windows, Linux and macOS ([apps.md](apps.md#agent-mode)).
- **Views are tested through the same events as input**: a test presses, sets and selects through the agent's tools or
  the view's callback, and reads the view's block and snapshot. A decision trapped in a function that also performs it
  is extracted into a pure function and tested there, rather than through a window.
- **Results posted from workers are tested stale**: a test that posts work checks that a result for a view, a request
  or an item since replaced is dropped ([threads.md](threads.md#currency)).

## A test that can fail

- **A test is proven**: break the behaviour, watch the test fail, restore it. A test that cannot fail reports coverage
  that does not exist.
- **A test is placed by what it constrains**, not by what prompted it: a regression goes in the file that owns the
  behaviour, with a comment naming the issue, and a test of two subjects belongs to the one whose contract it would
  falsify. There is no regressions file.
- **A test asserts the property**, not a bound a systematic error could still satisfy, and checks behaviour - what a
  call returns, writes and leaves live - not the code restated.
- **A golden is a reference made independently of the code it checks**: by an earlier implementation, a third-party
  reference, or a picture looked at and recorded by hand - never from the new code's output alone. A missing golden
  fails its test; only one that cannot exist on the system running the test (a C library's own maths, with none
  recorded for it) skips, saying why.

## Sanitizers and analysis

- **`dd asan`** builds the tests with AddressSanitizer and runs them; on GCC, UndefinedBehaviorSanitizer runs beside it
  and is fatal. An arena poisons what it has not handed out ([memory.md](memory.md#arenas-scratch)). CI does not run it:
  run it before pushing, on Windows and, where the repository builds there, on Linux or in WSL
  ([build.md](build.md#what-ci-checks)).
- **There is no ThreadSanitizer build**: a change to locks or atomics is reviewed against
  [threads.md](threads.md#locks), and run under AddressSanitizer with the tests that drive it.
- **Static analysis** is in [build.md](build.md#analysis).

## C++

Tests are C. That a public header compiles as C++ is checked by a C++ file that includes it and does nothing else. A
third-party reference a test compares against, written in C++ - LibRaw for libfiles, the reference detector for libmug -
is reached through a fenced adapter with a C interface.

## Where this lives

- [`dd_test.h`](../dd_test.h): the runner (`dd_test_main`, `dd_test_selected`, `dd_test_matches`), the checks
  (`dd_test_expect*` and the `DD_EXPECT*` macros), the tally (`dd_tally`, `dd_tally_init`), `dd_test_refuse_each`,
  `dd_test_fixture` and `dd_test_write_output`, and the crash reporter that `DD_TEST_MAIN` defines
  (`dd_test_crash_install`, `dd_test_crash_case`).
