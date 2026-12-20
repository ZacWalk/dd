# Memory

How every library and application here owns its memory, so that memory safety is a property of the design, not of
care. [threads.md](threads.md) says where work runs, [c.md](c.md) holds the language rules, and Diffractor, the most
demanding application, is [the model](#diffractor-the-model).

## The rules

1. **The application provides the allocator.** No library has a door to the heap.
2. **Memory comes in few large pieces, freed whole**: an instance's block, a result's block, an arena's chunks, an
   array's buffer. Never an allocation per object, string, line or item.
3. **Sizes are known first**: a result is fixed, bounded, streamed or packed, in that order of preference.
4. **One owner per piece; what is shared is immutable.** Mutable state has one owning thread. A block shared between
   threads is filled once and never written after.
5. **A hand-off moves ownership whole.** A post delivers its block or releases it: the poster never has to guess which.
6. **No raw pointer outlives its target unchecked.** Inside a block, offsets; across time, a key looked up again;
   across a move, a generation checked at use.
7. **Every cache has a budget**, and a trim that keeps what is shown.
8. **Every allocation can be refused**, and the refusal is handled where it happens: a status, never a silent cut.
9. **A broken invariant stops the program**; anything the run can meet is a status or a log.

## The allocator

- The application makes one `dd_allocator` - `sys_heap_allocator()` on libdesktop, or over `malloc` and `free` in one
  file of its own - and passes it to every library. [`alloc-sites`](build.md#the-checks) fails a build that calls
  `malloc` anywhere else.
- A call takes an allocator only when it returns memory that outlives it, and what frees that memory takes the same
  allocator back.
- **Frees are sized**: an instance records its size, a block's header holds it, a chunk carries it. An allocator keeps no
  header of its own, and a test's tally checks every free against its allocation.
- A block records the allocator it came from and goes back to it, even after a test installs another.
- What lives as long as the process - an intern pool, a process-wide cache - comes from the process's allocator, not a
  test's tally. It is small, named, and has a budget like any cache.

## Instances: one block

An instance - a machine, a model, a network, a detector, a session - lives in one block whose size is known before it is
allocated:

```c
size_t    c64_machine_size(const c64_config* config);
dd_status c64_machine_init(dd_slice_u8 block, const c64_config* config, c64_machine** out);
dd_status c64_machine_create(const c64_config* config, const dd_allocator* alloc, c64_machine** out);
void      c64_machine_destroy(c64_machine* machine, const dd_allocator* alloc); /* its one free */
```

- `init` carves the parts out of the block with checked arithmetic and writes every byte it uses. The caller places the
  block anywhere - statically, inside a block of its own, in mapped memory - or lets `create` take it from the
  allocator.
- What an instance must grow - a document's text, a cache - grows through the allocator its config names, within a
  budget fixed when it is made.
- What an application builds up and changes - an XMP document it edits, a plan of changes to a file - is an instance,
  not a result.

## Arenas: scratch

- A call that needs memory for its own work takes a `dd_arena`: *fixed*, over a block the caller supplies, or
  *growable*, taking chunks from the caller's allocator. Chunks never move. One arena serves every library a call passes
  it to.
- Nothing in an arena is freed alone: the arena is freed whole, or restored to a mark (`dd_arena_save`,
  `dd_arena_restore`), which is how a call gives its scratch back.
- Once an arena refuses an allocation it refuses every one until restored, so a run of allocations is checked once, at
  its end.
- Under AddressSanitizer, what a chunk has not handed out, or has taken back with a restore, is poisoned: a piece used
  after its restore, or read past its end into the chunk's free space, is reported where it happens. Pieces lie end to
  end without red zones, and a caller's block is never poisoned.

## Results

| Shape | When | How | Allocates |
| --- | --- | --- | --- |
| Fixed | the type fixes the size | a `T*` the caller passes | never |
| Bounded | the size is known before the call, or capped | a `dd_slice_u8` the caller passes; `DD_TOO_SMALL` and the size needed, writing nothing | never |
| Streamed | unbounded, but usable in pieces | a cursor that fills the caller's array each call | never |
| Packed | unbounded, and kept whole | a `dd_pack`: the caller's buffer first, then the caller's allocator | only when the buffer is too small |

**Large uniform data** - pixels, samples - is fixed or bounded: memory the application owns, sized by a function that
says how big it must be.

### Packed blocks

- **Made in three steps.** *Interpret*: read the input once into a draft in scratch, pointers and all. *Measure*: a
  layout function walks the draft and counts the struct, records and text at their alignments. *Pack*: the same
  function writes them, into the caller's buffer if it fits, else into one allocation of exactly that size.
  `dd_pack_make` checks that the passes agree. With no allocator and too small a buffer, the call answers
  `DD_TOO_SMALL` with the size in `needed`.
- **No pointer inside.** The block begins with a `dd_block` header - a magic number naming the library and the kind of
  result, the layout's version, the size - and refers to its records, arrays and text by `dd_ref` and `dd_span`, offsets
  from its start. It can be copied with `memcpy`, handed to another thread, written to a cache and read back
  (`dd_block_check`) by any build with the same layout version.
- **Immutable and self-contained.** It copies what it keeps of its input, is returned `const`, and any number of threads
  may read it at once.
- **Read only through the resolvers** (`dd_block_bytes`, `dd_block_string`, `dd_block_array`), which answer empty for a
  ref that does not lie inside it, so even a corrupt block read back from a cache cannot reach outside itself.
- **Freed with one call**, `dd_block_free`, to the allocator it came from, or not at all when it sits in the caller's
  buffer.
- **Its records** hold only fixed-width integers, `float`, `double`, refs and spans - no pointer, `size_t`, `bool` or
  enum type; an enumeration is stored as a `uint32_t`. Fields go largest first with explicit, zeroed padding, a
  `_Static_assert` pins each record's size, and a record aligns to at most 8.

### Making sizes knowable

A result whose size depends on its input can usually be split so that most of it is fixed:

- a **fixed record** of what callers need at once, with short text capped and a flag where it was cut;
- a **locator** for each variable part instead of a copy: where it is, its stored and expanded lengths, its encoding;
- **reads by locator** into the caller's buffer, whose size the locator gives;
- a **packed result** only for what is derived, or what the input gives no size for.

libfiles' scan is the model: a folder scans into one array of fixed records, with EXIF, XMP, ICC and thumbnails as
locators, read only for the file that is shown.

## References

- **Inside one piece**, anything may point to anything else: an arena's or an instance's parts live and die together. A
  packed block refers only inside itself, by offset.
- **Into another owner's memory**, only for the call, unless the callee's header says it holds the pointer and until
  when: an instance given a frozen network to read; libdesktop given a view's block until its closed event, or a
  binding's records until they are bound again.
- **Across time** - a worker's result, a timer, a deferred decode, a cache entry naming its item - by a key, looked up
  again where it is used. A key that no longer resolves is a stale request, dropped.
- **Across a move.** A growable array's records move when it grows. Its allocation carries a generation - never 0 while
  it holds records, new each time they move, 0 once freed - and a binding over the records is tagged with it
  (`ui_binding.tags`), so libdesktop refuses the binding, or stops the program, rather than read memory that moved.
- **Lifetime is not currency.** That a target still exists does not make a result about it current: check the
  generation, request id, key, path, size or status before applying it. A missing check presents as correct data on the
  wrong item.
- **Frozen data** - ROMs, networks, model weights, interned text - is never written after it is made.

## Sharing between threads

- **A shared block is immutable**: one allocation, filled once by its maker, never written after it is shared, retained
  by each holder and freed whole by the last release. Packed blocks are this by construction. An application's own
  shared blocks carry a small header: a reference count, a **kind** the reader checks before it casts, the size and
  allocator for the sized free, and a release function for what the block holds of others'.
- **Kinds are one registry**: one enum, every value unique. Kinds numbered module by module collide, and a collision
  lets a reader cast the wrong block.
- **The last release runs where its work is allowed.** One that touches UI-owned state - textures in a window's table -
  is handed to the UI thread when another thread makes it; one that frees plain memory runs wherever it is made.
- **Mutable state is not shared.** State that changes - a picture being loaded, its textures and fades - belongs to the
  UI thread. A worker gets an immutable request, copied values or a retained block, and posts its result back to be
  applied there.
- **Publication is whole**: a new version is built and finished, then swapped in by one atomic store, so a reader sees
  the old version or the new, never half of one.

## Hand-offs

- **Small messages are copied.** A payload is at most 48 bytes for a `sys` task and 64 for a `platform` post, checked
  at compile time, and holds keys, numbers and interned text: nothing that can go away.
- **A block moves whole.** An owned post takes the block and a release function. The task gets the block, or, when the
  post is refused or later dropped, the release runs instead - on the poster's thread for a refusal - and undoes what
  the post set up: a hold, a counter, a pending flag. The poster does not touch the block after the call.
- **A completion that must arrive** - the answer to what the user asked for, or a block going home to its owner - is a
  parcel inside the block it delivers. Posting one allocates nothing and cannot fail: when the mailbox refuses it, it
  is parked, and the next frame delivers it.
- **Newest wins** where only the latest request matters. The block waits in a latest slot; the task takes it, an older
  task finds none, and a block replaced before it ran is released, never leaked.
- **A release is safe on any thread** and makes no owned post of its own, so a release cannot start a chain of them.

## Caches

- **Every cache has a budget in bytes**, fixed when it is made, and a trim that keeps what is shown: the visible
  window, the selection, what is loading. Above the budget, what lies farthest from the window goes first, decoded
  surfaces before encoded images.
- **An entry no live item needs is removed.** An item whose entry went loses its flags and asks again when shown.
- **Entries are found by key**: a pointer to an entry does not survive a trim.
- **Memory grows with windows, views and budgets**, never with items, rows or controls.

## Failure

- **Every allocation can be refused**, and the code that asked handles it there: a call returns `DD_NO_MEMORY` with
  its outputs untouched, a refused post releases its block, a completion that cannot be posted is parked.
- **Nothing is cut short silently.** A path or name too long for its buffer is refused with `DD_TOO_LARGE`, because a
  path cut short names another file. Text that is only shown may be cut at a character's boundary.
- **Keeping text answers a status.** An intern pool that is refused, or given text over its limit, says so: an empty
  answer for text that is not empty would name something else.
- **A check is for a bug, never for something the run can meet.** `XX_CHECK` stops release builds too. A refused
  allocation, a missing file, a late result, a closed view and a full queue are statuses, handled or logged - above all
  in callbacks, workers, create functions and lazy singletons, where a stop takes the user's work with it.

## Safety rules

1. **Arrays are views or slices**, indexed only in a loop bounded by their own length or through a checked accessor. No
   function takes a pointer and a separate length. Pointer arithmetic stays inside the view it starts from.
2. **A broken invariant stops the program** (`XX_CHECK`): it is a bug, and must not become a wrong memory access.
   **Malformed input is an error**, returned as a status.
3. **Untrusted bytes are read through a reader** (`dd_reader`) whose error stays set once a read runs past the end, so a
   parser checks once, after reading a structure; it never indexes raw input.
4. **Sizes computed from input are checked** (`dd_add_size`, `dd_mul_size`) before they size an allocation, a copy or
   a loop.
5. **Integers never overflow by accident**: arithmetic that may wrap is unsigned; a left shift is of a `uint32_t` or a
   `uint64_t`, by less than its width, with bytes widened first.
6. **Bytes become values through the reader or `memcpy`**, never through a byte pointer cast to a wider type.
7. **Nothing is freed piece by piece**: an instance, a result, an array or an arena is freed whole, in one call.
8. **Frozen data stays frozen**, and the system protects large frozen blocks where the host allows.
9. **Concurrency is structured** ([threads.md](threads.md)): no slice outlives the block it views.
10. **Unsafe code is fenced**, small, and tested on its own ([c.md](c.md#the-operating-system-and-fenced-files)).

## How it is checked

| Check | What it catches |
| --- | --- |
| `alloc-sites` | `malloc` and its kin outside the application's allocator and the listed fenced files |
| A tally per test (`dd_tally`) | a leak, a free of the wrong size, a double free: every test ends at zero |
| The refusal sweep (`dd_test_refuse_each`) | a call that fails dirty: each of its allocations is refused in turn |
| AddressSanitizer, UndefinedBehaviorSanitizer | a use after free, an overflow, an arena's piece used after its restore, undefined behaviour |
| Binding tags | a list read after its records moved or were freed |
| Kind tags | a shared block cast to the wrong type |
| Thread checks | UI-only code reached from a worker |

[testing.md](testing.md) and [build.md](build.md) say how each runs.

## Diffractor, the model

Diffractor holds the most state across the most threads, so its mechanisms are the reference implementation. The
names are stable; its headers own the details.

| Mechanism | Symbols | Header |
| --- | --- | --- |
| The allocator, a test's, the process's | `df_alloc`, `df_alloc_use`, `df_alloc_process` | `src/df_base.h` |
| Growable arrays with a generation | `df_array`, `df_array_tag` | `src/df_base.h`, `src/ui_view.h` |
| Shared immutable blocks and their kinds | `df_shared`, `df_shared_kind`, `df_shared_retain`, `df_shared_release` | `src/df_base.h` |
| Last releases handed to the UI thread | `df_shared_set_ui_release_hooks`, `df_shared_release_deferred` | `src/df_base.h` |
| Swapping a shared block | `df_shared_slot_load`, `df_shared_slot_store`, `df_shared_slot_replace` | `src/df_base.h` |
| Owned posts | `df_async_post_owned`, `df_ui_post_owned` | `src/df_async.h` |
| Parcels | `df_ui_parcel`, `df_ui_post_parcel`, `df_ui_deliver_parked` | `src/df_async.h` |
| Newest wins | `df_latest`, `df_async_post_latest`, `df_latest_take` | `src/df_async.h` |
| Payloads checked at compile time | `DF_PAYLOAD`, `DF_TASK_PAYLOAD` | `src/df_async.h` |
| Cancellation | `df_cancel`, `df_cancelled` | `src/df_base.h` |
| Text that is kept, paths that are refused | `df_intern_checked`, `df_path_copy` | `src/df_base.h` |
| UI-owned state, workers posting back | `df_texture_state` | `src/model.h` |
| A cache's budget and window | `df_item_trim_thumbnails`, `df_thumb_keep`, `df_tile_surface` | `src/model_items.h` |
| Thread checks | `df_is_ui_thread` | `src/df_async.h` |

## Where this lives

- [`dd.h`](../dd.h): `dd_allocator`, `dd_alloc` and `dd_free`; `dd_arena` with `dd_arena_init`,
  `dd_arena_init_growable`, `dd_arena_save`, `dd_arena_restore`, `dd_arena_reserve` and `dd_arena_grow`; `dd_pack`,
  `dd_pack_make` and `dd_packer`; `dd_block`, `dd_block_check`, `dd_block_free` and `dd_block_array`; `dd_ref` and
  `dd_span`; and `dd_memory_file`.
- [`dd_test.h`](../dd_test.h): `dd_tally`, the allocator each test is given, and `dd_test_refuse_each`.
