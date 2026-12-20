# C

The rules every C library and application here follows. [memory.md](memory.md) and [threads.md](threads.md) hold the
rules for memory and threads, and [dd-h.md](dd-h.md) the shared vocabulary. Where the code and these documents
disagree, one of them is wrong.

## Why C

- **Simple to reason about.** C has no hidden control flow - no exceptions, destructors, overloads, implicit copies or
  allocations behind a container - and the code adds none: no `goto`, and no macro that stands in for code.
- **Memory you can see.** The application provides the allocator; a library writes into the caller's memory or one
  packed block, and calls `malloc` nowhere ([memory.md](memory.md)).
- **Memory safe by design.** A pointer never travels without its length, stored state refers by offset, nothing is
  freed one object at a time, and untrusted bytes are read only through a bounded reader. What must step outside these
  rules is fenced into named files.
- **Checked by the tools.** Every warning that finds bugs, as an error; switches the compiler proves complete; tests
  under sanitizers, through an allocator that counts; static analysis on every change ([build.md](build.md)).
- **Decoupled.** A library depends on the C standard library and on dd.h, which it vendors - on no other library, and
  not on the operating system. What it needs from the system it asks for through a table of functions; applications
  wire libraries together.
- **Useful anywhere.** A plain C ABI, callable from C, C++ and any language with a C foreign-function interface.
- **Buildable by ddc.** The sources are standard C17, so [ddc](#ddc) can build them as it grows.

Every repository is C ([workspace.md](workspace.md)). What is not is fenced: C++ adapters to third-party C++ libraries
(DirectWrite, the DNG SDK, LibRaw) and to the C++ references tests compare against, and Objective-C for AppKit on macOS.

## The language

- **C17**, with extensions off: `CMAKE_C_STANDARD 17`, `CMAKE_C_STANDARD_REQUIRED ON`, `CMAKE_C_EXTENSIONS OFF`. MSVC
  builds with `/std:c17 /utf-8`, GCC and Clang with `-std=c17`. Sources are UTF-8, laid out by the shared
  `.clang-format` (`dd fmt`).
- **Use** designated initialisers, compound literals (in `.c` files), `static inline` functions, `enum` constants,
  `restrict` (in `.c` files), `_Static_assert`, `_Alignof`, anonymous struct and union members, `_Noreturn`, the
  fixed-width integers, and small structs - views above all - passed and returned by value.
- **Standard headers**: `<stdbool.h>`, `<stddef.h>`, `<stdint.h>`, `<inttypes.h>`, `<string.h>`, `<math.h>`,
  `<limits.h>`, `<float.h>`; `<stdio.h>` only for `snprintf` into a bounded buffer and the trap's report; `<stdlib.h>`
  only in an application's allocator, the trap (for `abort`), and a test program. Not `<assert.h>` - a check is
  `XX_CHECK`, which release builds keep - nor `<setjmp.h>`, `<threads.h>`, `<stdatomic.h>`, or `<errno.h>` outside fenced
  files.
- **Integers**: a fixed-width type for every value whose width matters; `size_t` for sizes, lengths and indexes into
  memory, `ptrdiff_t` for differences, `uintptr_t` for an address as a number, `bool` for truth. Plain `int` only where
  C deals in it: what `snprintf` and `memcmp` return, `main`, a short loop bounded by a constant. `char` is for C-string
  text; bytes are `uint8_t`.
- **Never `unsigned`, `short`, `long`, `long long`, `signed char` or `unsigned char`**, nor the suffixes `L`, `UL`, `LL`
  and `ULL`: their widths differ between platforms. Write `UINT64_C(1)` and `INT64_MAX`. A value crossing an interface
  declared with one of them is spelled as the interface does, in a fenced file, and converted at once.
- **Formats**: `<inttypes.h>`'s macros (`PRIu32`, `PRId64`, `PRIx64`) and `%zu`.
- **Floating point**: a `float` becomes a `double` only by a cast that says so, and a literal that meets a `float`
  carries `f`. Nothing is built with fast-math; a library whose results must match bit for bit on every platform also
  turns off fused multiply-adds (`-ffp-contract=off`).
- **Avoid** variable-length arrays, bit-fields, `_Complex` and `long double`; `_Thread_local` and `_Atomic`
  ([threads.md](threads.md#the-rules)); `#pragma pack` (a format is read and written field by field); `_Alignas` above
  16; `alloca` and frames over 16 KB; defining variadic functions (format with `snprintf` into a bounded buffer); `goto`,
  `setjmp` and `longjmp`; recursion whose depth input controls.

### Public headers

A public header is C that also compiles as C++. It includes only standard headers, dd.h and the library's own; wraps
its declarations in `extern "C"`; uses no compound literal, `restrict` or `_Static_assert`; and names no
operating-system type and no other library's, beyond dd.h's. Every declaration says what it reads, what it writes, how
long anything it returns lives, and what may not overlap.

## Warnings

Every first-party C target builds without a warning, Debug and Release, with warnings as errors (`cmake/dd-c.cmake`'s
`dd_c_target`):

| What it catches | GCC and Clang | MSVC |
| --- | --- | --- |
| The common set | `-Wall -Wextra -Wpedantic` | `/W4` |
| Narrowing, and changes of sign | `-Wconversion -Wsign-conversion` | `/w44242`, beside `/W4`'s C4244, C4267, C4018 and C4389 |
| Old-style and missing prototypes | `-Wstrict-prototypes -Wmissing-prototypes -Wold-style-definition` | `/w44255` |
| `const` dropped | `-Wwrite-strings -Wcast-qual` | `/W4`'s C4090 |
| A switch that misses an enumerator; enums mixed | `-Wswitch-enum -Wenum-conversion` | `/w44061 /w44062` |
| A name hidden by an inner one | `-Wshadow` | `/W4`'s C4456, C4457 and C4459 |
| `printf`-style formats | `-Wformat=2` | `/W4` |
| An undefined name in `#if` | `-Wundef` | `/w44668` |
| A comparison that cannot fail | `-Wtype-limits` | `/w44296` |
| A `float` widened unasked | `-Wdouble-promotion` | - |
| A null dereference the optimiser can see | `-Wnull-dereference` | - |
| A variable-length array | `-Wvla` | - |
| Falling from one case into the next | `-Wimplicit-fallthrough` | - |
| A frame over 16 KB | `-Wframe-larger-than=16384` | `/analyze`'s C6262 |
| Warnings as errors | `-Werror` | `/WX` |

- **A warning is fixed, never silenced.** No `#pragma`, option or cast turns one off. The fix is in the types: a
  variable as wide as what it holds, a length in `size_t`, a counter of the type of what it counts.
- **A cast says something true.** A narrowing cast is written only where the value is known to fit, or where dropping
  the high bits is the point; elsewhere a checked conversion (`dd_size_to_u32`) refuses rather than truncates. A pointer
  cast goes only between bytes and the records that live in them, or from the `void*` an allocator returns.
- **Others' code keeps its own level.** Third-party sources compile as their projects compile them, and their headers
  are included as system headers.

## The preprocessor

- **Includes**: `"..."` for the library's own headers and dd.h, `<...>` for the standard's and, in fenced files, the
  system's. A `.c` file includes its own header first, which proves that the header compiles alone.
- **Guards**: `#ifndef XX_PATH_H`, `#define XX_PATH_H`, `#endif`, not `#pragma once`. dd.h's guard also carries its
  version.
- **C++**: `#ifdef __cplusplus` around `extern "C"`, and `_Noreturn` spelled `[[noreturn]]` for C++. Beside the guards,
  these are the only conditionals outside fenced files.
- **Two macros.** `DD_STR("literal")`, in dd.h, makes a string of a literal as an initialiser, so it stands in a static
  table and in a descriptor's field. `XX_CHECK(condition)`, in each base, stops the program with the condition's text
  and place. No other macro stands in for a function, a type, a constant or an attribute, but for tests' checks
  (`DD_EXPECT` and its kin, in dd_test.h), which pass their text and place as `XX_CHECK` does. One switch is defined:
  `DD_TEST_MAIN`, by a test program's file with `main`, which ends by including dd_test.h a second time for its crash
  handlers ([testing.md](testing.md#crashes)).
- **Constants are C**: an integer constant is an `enum` member, and related ones form a named enum type; a constant of
  any other type is a `static const` object.
- **Platforms are chosen in fenced files** - `#if defined(_WIN32)`, a compiler, an architecture - and build options
  choose files in CMake, never lines within a file.
- **Resources**: a Windows program's resource identifiers are `#define`s in the header its `.rc` script includes.

## Names

- `snake_case`, and every external name carries the library's prefix ([workspace.md](workspace.md)): functions, types,
  enumeration constants (upper case: `LF_FORMAT_JPEG`) and macros. A library's internal, non-static functions are
  prefixed too.
- A function is named for what it acts on, then what it does: `c64_machine_create`, `lf_block_string`. `_size`,
  `_init`, `_create`, `_destroy` and `_free` mean what [memory.md](memory.md#instances-one-block) says.
- **Parameters come in one order**: what the call acts on; what it reads; where its memory comes from - an allocator,
  then a scratch arena; what it writes; the error, last.
- A function is `static` unless a header declares it. A file-scope object is `static`, and in a library `const`.
- A function is declared once, in its header, and a `.c` file that calls it includes that header: a declaration written
  in another file is never checked against the definition, so a stale one passes the arguments wrongly.
- No name is reused in an inner scope, and none begins with an underscore or holds two in a row.
- A struct's tag is its typedef name. Sources are `.c` and `.h`; fenced files are named for what they fence - `_win.c`,
  `_posix.c`, `_avx2.c`, `_neon.c`, `_jit.c` - and listed by name in CMake.

## Pointers and attributes

- **`const` says what is read**: a pointer a function only reads through is `const`, a result is returned `const`, and
  so is every string literal. Nothing casts `const` away but `dd_block_free`.
- **Null**: a pointer parameter is never null unless its comment says it may be, and then it is checked before use.
- **`restrict`** goes, in a `.c` file, on the pointers a function unpacks its slices into, once it has checked that what
  it writes does not overlap what it reads; the header's comment makes the same promise. Where ranges may overlap,
  nothing is `restrict` and copies use `memmove`.
- **No attributes outside fenced files.** What one would declare is said by the declaration's comment, checked by
  `XX_CHECK` or the tools: clang-tidy's `bugprone-unused-return-value` for an unused status, views for lengths,
  tallies and sanitizers for leaks.

## Control flow

- Every body is braced, however short, and a condition is a `bool`: a pointer is compared with `NULL`, a number with a
  number.
- A switch on an enum handles every member and has no `default`; a switch on a number from input has one. Each case
  ends in `break` or `return`; cases share a body only as stacked labels.
- No `goto`, `setjmp` or `longjmp`, but in a fenced file that a C library leaves no other way out of: a codec's error
  exit, or a crash handler's walk of a stack that faults. A function may return early, before it holds anything it must
  release.
- **Releasing what a function holds**, by its structure:
  - most functions hold nothing: scratch goes back with one arena restore, and what a call returns is made last, when
    nothing after it can fail;
  - one resource, one function: a function that acquires something passes it to a function that does the work and
    releases it when that returns, whatever it returned;
  - resources held together are an object with one `close`, which releases what it holds newest first and skips what it
    does not, so a half-made object closes as a whole one does;
  - a resource taken in a loop's iteration is released in that iteration.

## Errors and checks

- A fallible function returns a `dd_status` and writes its results through out-parameters.
- **A status is never ignored**: it is tested, returned or kept; where a failure truly does not matter, `(void)` says
  so and a comment says why. clang-tidy's `bugprone-unused-return-value` holds `dd_status` to this.
- Where a failure must say why, the function takes a `dd_error*` (which may be null), filled with `snprintf`. No error
  allocates.
- A failed call leaves its outputs as they were, unless its header says otherwise.
- `errno` is in no interface: a fenced file reads it at once and returns a status.
- **A check is for a bug alone.** `XX_CHECK` stops the program in every build, release included. It guards an
  invariant the code itself keeps - an index in range, a state the code reached, a thread - never something the run can
  meet: a refused allocation, a missing or malformed file, a late result, a closed view, a full queue. Those are
  statuses, handled or logged where they arise. This matters most in callbacks, workers, create functions and lazy
  singletons, where a stop takes the user's work with it.

## A library's base

dd.h holds what every library shares, so a library's own base is small: `src/xx_base.h`, internal, included by its
sources and tests.

- **`XX_CHECK(condition)`** and its trap, `xx_trap`: the one macro a base defines, because it passes the condition's
  text and place. The trap prints them to `stderr` and calls `abort`.
- **Checked accessors** of dd.h's views and slices, for the element types the library uses: `_sub`, `_from` and `_at`
  stop the program on an index out of range, where dd.h's constructors can only normalise.
- **Nothing else**: no heap, no arena, packer or reader of its own, no status enum. Its records, instances and host
  tables live in its public headers.

```c
/* src/xx_base.h */
#include "dd.h"

/* A broken invariant: a bug, never malformed input. Reports what failed and where, then aborts. */
_Noreturn void xx_trap(const char* what, const char* file, int line);

#define XX_CHECK(condition) ((condition) ? (void)0 : xx_trap(#condition, __FILE__, __LINE__))

/* [off, off + len) of v. */
static inline dd_view_u8 xx_view_u8_sub(dd_view_u8 v, size_t off, size_t len)
{
	XX_CHECK(off <= v.len && len <= v.len - off);
	return dd_view_u8_make(v.p != NULL ? v.p + off : NULL, len);
}

/* src/xx_base.c */
_Noreturn void xx_trap(const char* what, const char* file, int line)
{
	(void)fprintf(stderr, "xx: check failed: %s at %s:%d\n", what, file, line);
	(void)fflush(stderr);
	abort();
}
```

libdesktop's base is public, because its applications check their own invariants with it: `LD_CHECK` and `ld_trap`
in `include/libdesktop/base/check.h`. Its one hook, `ld_trap_set_hook`, is sys's crash reporter's, which keeps what
failed and where for its report.

## The operating system and fenced files

- **A library makes no system call.** What it needs of the system it asks for through a host table in its public
  header - a struct of function pointers and a `void* ctx` the caller fills: dd.h's file reader and writer for files,
  and a library's own for the rest, such as libdos's `dos_host` and llmcpu's `llmcpu_host`.
- **`sys`**, libdesktop's bottom layer, is the system in C: files and folders, mapping, threads, locks, atomics and the
  worker pool, time, processes, the environment and the CPU's features. An application fills a library's host tables
  from it, and a command-line tool links `sys` alone.
- **Fenced files** hold what must step outside the rules: system calls and the `#if`s that choose among them, SIMD
  intrinsics, atomics, the JIT and its executable memory, compiler attributes, adapters to third-party codecs, and the
  C++ and Objective-C adapters. They are small, named for what they fence, listed in CMake, and take views and slices
  at their edges; inside, every other rule holds. A SIMD kernel has a plain-C twin the tests hold it to.

## Applications in C

- An application follows these rules as a library does, but calls the system: `sys` and `platform` on libdesktop, the
  Windows SDK directly for ImageWalker 1.0 and 2.x, COM through its C interfaces.
- **State is static**: one struct, defined once (`static app_state app;`) and never allocated. What the user opens - a
  document, a folder's listing, a level - is one block or one arena, made when it opens and freed whole when it closes;
  nothing is allocated per line, item or string.
- **It provides the allocator** every library and libdesktop take memory from. Memory a system interface requires - the
  clipboard's `HGLOBAL`, a shell item list from `CoTaskMemAlloc` - is allocated and released where that interface is
  called, as its documentation says.
- **On libdesktop**, the UI is views the application defines and owns ([apps.md](apps.md)).
- **No wrappers**: an application calls the C APIs directly - no facade, forwarding header or compatibility alias over a
  library.

## Fenced C++

- C++ includes the C headers and calls them as they are; dd.h's types pass between libraries unchanged.
- **Tests are C**, on dd_test.h's runner ([testing.md](testing.md)). That a public header compiles as C++ is checked by
  a C++ file that includes it and does nothing else; a third-party reference a test compares against, written in C++,
  is reached through a fenced adapter with a C interface.
- A C++ function a library calls - a host table's, an allocator's - must not throw.

## ddc

Building these libraries is a goal for ddc, not a constraint on their design. ddc needs at least the standard headers
above and structs passed and returned by value, and, before ddc-built code links into applications, unwind data and
debug information. ddc is C under its own repository's rules, and vendors dd.h for what it shares with the rest.

## Where this lives

- [`dd.h`](../dd.h): `DD_STR`, `dd_status` and `dd_fail`, `dd_size_to_u32`, and the views and slices the public header
  rules are written over.
- [`cmake/dd-c.cmake`](../cmake/dd-c.cmake): `dd_c_target`, the warning set of the table above, and `DD_WERROR`.
- [`dd_test.h`](../dd_test.h): `DD_EXPECT` and its kin, and the `DD_TEST_MAIN` switch.
- `XX_CHECK` and `xx_trap` are each library's own, in its `src/xx_base.h`; none is in dd.
