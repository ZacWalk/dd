# dd.h

The one header every repository shares: what the libraries' interfaces have in common, so an application hands one
library's view, block, allocator, status, picture or file to another unchanged. Its master is [`dd.h`](../dd.h) here;
every repository vendors an identical copy at `include/dd.h`.

## What it holds

- **Definitions, and the mechanisms over them**: the standard headers its types need (`<stdbool.h>`, `<stddef.h>`,
  `<stdint.h>`, `<string.h>`), types, enumerations, `DD_STR`, and the `static inline` code every library shares -
  checked arithmetic, the arena, the packer, the block resolvers, the bounded reader and writer, files in memory.
- **No system call and no `malloc`**: memory comes only from the allocator a caller passes.

| What | Types | For |
| --- | --- | --- |
| Views | `dd_view_u8`, `dd_slice_u8`; views and slices of `u16`, `i16`, `u32`, `i32`, `u64`, `i64`, `f32`, `f64` | a pointer and its length, always together: read-only and writable |
| Text | `dd_string`, `dd_view_string`, `DD_STR` | UTF-8 with a length; lists of strings |
| Packed blocks | `dd_ref`, `dd_span`, `dd_block`, `dd_packer`, `dd_pack_make` | bytes and records by offset inside a block; the header every packed result begins with; the two-pass packer |
| Memory | `dd_allocator`, `dd_pack`, `dd_arena` | the allocator the application provides; where a packed result goes; scratch |
| Reading | `dd_reader`, `dd_writer` | untrusted bytes, read and written through a bound that stays failed |
| Outcomes | `dd_status`, `dd_error`, `dd_fail` | the one status every library returns; a reason in words |
| Pictures | `dd_image_view`, `dd_image_slice`, `dd_pixel_format`, `dd_orientation`, `dd_yuv_matrix`, `dd_chroma_siting`, `dd_image_layout` | pixels shared by libfiles, libmug and libdesktop, read and written; the size a picture needs |
| Files | `dd_file_reader`, `dd_file_writer`; `dd_view_file`, `dd_memory_file` | a file read and written by position, through functions its opener fills; files in memory |
| Work | `dd_dispatch`, `dd_progress` | work spread over the application's threads, returning when all is done; progress and stopping |
| Helpers | `dd_add_size`, `dd_mul_size`, `dd_size_to_u32`, `dd_align_size`; `dd_block_bytes`, `dd_block_string`, `dd_block_array`, `dd_block_check`, `dd_block_free` | checked arithmetic, bounds-checked resolution |

```c
typedef struct dd_view_u8 { const uint8_t* p; size_t len; } dd_view_u8;  /* read-only bytes */
typedef struct dd_slice_u8 { uint8_t* p; size_t len; } dd_slice_u8;     /* writable bytes */
typedef struct dd_string { const uint8_t* p; size_t len; } dd_string;    /* UTF-8, not NUL-terminated */
typedef struct dd_ref { uint32_t off; uint32_t len; } dd_ref;            /* bytes inside the owning block */
typedef struct dd_span { uint32_t off; uint32_t count; } dd_span;        /* records inside the owning block */

typedef struct dd_allocator /* the application's */
{
	void* (*alloc)(void* ctx, size_t size);       /* aligned to at least 8, not zeroed; null when refused */
	void (*free)(void* ctx, void* p, size_t size); /* sized: the size alloc was asked for */
	void* ctx;
} dd_allocator;

typedef struct dd_pack /* where a packed result goes */
{
	dd_slice_u8 buffer;        /* tried first; may be empty */
	const dd_allocator* alloc; /* used when the buffer is too small; null: answer DD_TOO_SMALL instead */
	uint32_t tag;              /* written into the block's header: a generation */
	size_t needed;             /* written: the result's size */
	bool allocated;            /* written: it came from alloc, and goes back with dd_block_free */
} dd_pack;
```

[memory.md](memory.md) says how the allocator, arenas and packed blocks are used; [threads.md](threads.md) how
`dd_dispatch` is.

## The statuses

`DD_OK` (zero), `DD_INVALID_ARGUMENT`, `DD_UNSUPPORTED`, `DD_MALFORMED`, `DD_TRUNCATED`, `DD_TOO_LARGE`, `DD_TOO_SMALL`,
`DD_NO_MEMORY`, `DD_LIMIT`, `DD_NOT_FOUND`, `DD_EXISTS`, `DD_ACCESS_DENIED`, `DD_IS_DIRECTORY`, `DD_NOT_DIRECTORY`,
`DD_NOT_EMPTY`, `DD_CHANGED`, `DD_IO`, `DD_REFUSED`, `DD_CANCELLED` and `DD_TIMEOUT`.

A library says more in a `dd_error`'s text (`dd_fail` fills it), never with a status of its own; an outcome two
libraries need is added here.

## The rules for its types

They hold for a library's own types too:

- **Views and slices** carry a pointer and its length together, always, and a pointer is null only when the length is
  0. A list of a library's own records is written the same way:
  `typedef struct lf_property_list { const lf_property* p; size_t len; } lf_property_list;`.
- **Lengths are `size_t`**, and narrowing is checked.
- **Text is `dd_string`**: UTF-8 bytes with a length. Where a system needs a terminator, the code that calls it makes
  one; every string in a packed block is followed by a zero byte.
- **Variants are tagged unions**: an enum says which member holds the value, and only that member is read, in a `switch`
  on the tag.
- **Enumerations are closed.** A `switch` on an enum names every member and has no `default`, so a member added later is
  a compile error at every switch yet to handle it. An enum has no count member: its count is a constant beside it, and
  a table indexed by the enum is held to it by `_Static_assert`. A number from input or a record becomes the enum only
  through a function that checks it.
- **Assumptions are asserted** where the compiler can check them: `_Static_assert` pins a record's size, a table's
  length, and any width or layout the code depends on.

## What stays in a library

- **Its base**: `XX_CHECK` and the view accessors that stop on a bad index, because they need its trap
  ([c.md](c.md#a-librarys-base)).
- **Its own types**: its records, its instances, and its host tables beyond the file reader and writer. A shape two
  libraries share moves into dd.h.

## Changing it

1. **Change the master** here, and increment the version in its guard when a definition changes: a copy of another
   version included beside it stops the build.

   ```c
   #ifndef DD_H
   #define DD_H 4
   /* ... */
   #elif DD_H != 4
   #error "dd.h: two versions in one build"
   #endif
   ```

   Format it as the repositories are formatted, since each one's `dd fmt` formats its copy too. dd has no
   `.clang-format` of its own, so from the workspace's root:

   ```powershell
   clang-format -i --style=file:libdesktop/.clang-format dd/dd.h dd/dd_test.h
   ```

2. **Copy it out in the same step**: `pwsh dd/sync.ps1` refreshes every repository's copy ([README](../README.md)).
3. **Build and test every consumer**: a change to dd.h is an API change, and updates every consumer in the same step.

Each repository's `dd-h` test fails when any of its four shared-file copies differs from the sibling `dd` checkout,
and without one checks that the header copies carry their guards and that all four files are present.

## Where this lives

- [`dd.h`](../dd.h): the guard `DD_H`, and every definition above - `dd_view_u8` and its kin, `dd_string`,
  `dd_status` with `dd_status_name` and `dd_status_from_u32`, `dd_fail`, `dd_allocator`, `dd_arena`, `dd_pack` with
  `dd_pack_make`, `dd_block`, `dd_reader`, `dd_writer`, `dd_image_layout`, `dd_file_reader`, `dd_memory_file`,
  `dd_dispatch` and `dd_progress`.
- [`cmake/dd-h.cmake`](../cmake/dd-h.cmake): the check that a repository's copies match.
- [`sync.ps1`](../sync.ps1): copies the masters out, and with `-Check` reports the copies that differ.
