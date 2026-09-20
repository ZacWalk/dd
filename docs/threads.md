# Threads

Where work runs, who owns what while it runs, and how results come back. [memory.md](memory.md) says how the memory
that crosses threads is owned; this says how the threads cross it.

## The rules

1. **A library creates no thread.** Work it spreads over threads goes through the caller's `dd_dispatch`, which returns
   once every task has finished, so nothing a task borrowed is gone when it runs. Work queued for later belongs to
   applications and to `sys`.
2. **Every mutable object has one owning thread.** An instance is used by one thread at a time unless its header says
   otherwise. A view's block and its bound records belong to its window's thread.
3. **Work and results are posted**, never shared: a worker gets copied values, an immutable block or a retained
   reference, and posts its result back to the owner.
4. **A post can be refused**, and the poster settles it.
5. **Currency is checked where a result is applied.**
6. **A result is applied in one bounded batch**, and nothing is published half built.
7. **Locks are rare and short.**
8. **Atomics are fenced.** Only a fenced file names the compilers' intrinsics: `sys/atomic.h` on libdesktop
   (`sys_atomic_*`, sequentially consistent), and a library's own fenced file where it has no `sys`.

## Where work runs

- **`sys`'s scheduler** runs an application's background work on its pool's threads. A *queue* holds tasks in order - a
  function, its context and a payload of up to `SYS_TASK_PAYLOAD` (48) bytes, copied in, so a post allocates nothing. A
  *strand* serves one or more queues, by priority (`SYS_PRIORITY_INTERACTIVE` first, `SYS_PRIORITY_BULK` last).
- **`max_concurrency` 1** makes a strand strictly serial: what must not overlap, such as reads from one spinning disk,
  or an object a queue owns. More lets that many of its tasks run at once, each on its own thread.
- **`replace`** drops what waits and adds the new work; **`replace_after`** also holds the queue until a delay passes
  with nothing newer, so a burst of requests settles once.
- **A dedicated thread** is for a real-time loop, a system's thread affinity, or a connection that must stay on one
  thread - a SQLite connection opened, used and closed there, with SQLite's own locking off.
- **The UI thread** runs each window's loop and every view's callback.

## Posting

- **To a view**: `pf_post` copies a token and up to `PF_POST_PAYLOAD` (64) bytes into the mailbox, and `pf_post_block`
  hands over a packed block whole. The view hears it as `UI_EV_POSTED` on its window's thread, in the order posts were
  made, carrying the view's generation the work was asked for; it compares that with its own and drops the work of a
  showing since ended. A post for a view no longer shown is dropped, its block freed.
- **A refusal is settled by the poster**: `DD_LIMIT`, `DD_NO_MEMORY`, `DD_CANCELLED` or `DD_NOT_FOUND` means the work
  will not run, so the poster frees the block it carried and resets the flag or count its task would have. Plain data
  may be dropped, with a comment saying why. **Never spin to retry**: a mailbox that refuses is full because the loop is
  held up, and spinning holds it up longer.
- **An application's own posts** follow [memory.md's hand-offs](memory.md#hand-offs): owned posts that deliver their
  block or release it, parcels for completions that must arrive, a latest slot where newest wins.
- **A payload holds no pointer that can go away** - keys, numbers, interned text - and its size is checked at compile
  time.

## Currency

**Lifetime is not currency.** That the target of a result still exists does not make the result current: between the
request and the result, the user may have moved on, the folder may have been listed again, the item may have changed.
Before applying a result, check what it was asked for against what is there now:

- the **view's generation**, for a posted result;
- a **request id** or **cancel generation**, for work the owner has since replaced;
- the **key, path, size, modified time or CRC**, for a result about a file or an item.

A missing check is the classic stale-result bug, and presents as correct data on the wrong item. A long task polls its
cancel token between steps and stops early; a result it posts anyway is still checked at apply.

## Applying results

- **One bounded batch per pass.** A result is applied on its owning thread, and a flood of results - thumbnails, a
  folder's scan - is applied in batches, so the UI thread keeps drawing.
- **Nothing is published half built.** A new version of shared state is built and finished, then swapped in by one
  atomic store; a reader sees the old version or the new.
- **Changes are announced once.** Applying a result marks what changed; the views redraw once per pass, not once per
  result.

## Callbacks

On libdesktop, a callback is safe with no guards, scopes or deferred deletion, because:

1. A callback runs on the window's thread, from the loop, and never inside another.
2. A view's block lives until its closed event. A view closed during its own callback closes after the callback.
3. A worker never touches a block or a bound record: it posts, and the view hears the result as an event.

## Locks

- **A lock guards an invariant**, not a field. A new lock, event or synchronized field states its owning threads, the
  invariant it protects, and why moved values or an immutable snapshot would not do. If those three cannot be written,
  the lock is the wrong fix.
- **Never held across** I/O, a database call, decoding, a callback, a sort, a post, or a large or unbounded allocation.
- **Short and leaf-level**: a lock is not taken while another is held, unless a fixed order is written beside both.
- **Copy-on-write instead**, where readers are many: build the new version, then swap the pointer.

## Checks

- **UI-only entry points check their thread** (`LD_CHECK(pf_is_ui_thread())`, or the application's wrapper), so code
  reached from a worker stops at once in testing rather than racing.
- **Tests post and drain** through the same mailbox and queues, headless. New work that posts results comes with a
  stale-result test, proven to fail when its currency check is removed.
- **No ThreadSanitizer build** exists here; a change to locking or atomics is reviewed against these rules, and run
  under AddressSanitizer with the tests that drive it.

## Diffractor, the model

| Mechanism | Symbols | Header |
| --- | --- | --- |
| Its queues, on `sys` strands and two dedicated database threads | `df_queue`, `df_async_start`, `df_async_serve_database` | `src/df_async.h` |
| Posts, owned posts, delays, replacement | `df_async_post`, `df_async_post_owned`, `df_async_post_after`, `df_async_replace` | `src/df_async.h` |
| Results to the UI thread | `df_ui_post`, `df_ui_post_owned`, `df_ui_post_parcel` | `src/df_async.h` |
| Cancellation | `df_cancel`, `df_cancel_begin`, `df_cancelled` | `src/df_base.h` |
| Thread checks | `df_is_ui_thread` | `src/df_async.h` |
| Publishing a complete payload | `df_shared_slot_replace` | `src/df_base.h` |

## Where this lives

- [`dd.h`](../dd.h): `dd_dispatch` with `dd_dispatch_run` and `dd_dispatch_width`, and `dd_progress` with
  `dd_progress_report`.
- libdesktop's `sys` (in [`libdesktop`](../../libdesktop/)): its strands, which serve work in order on the pool's
  threads, are declared in [`tasks.h`](../../libdesktop/include/libdesktop/sys/tasks.h), and the worker pool in
  [`pool.h`](../../libdesktop/include/libdesktop/sys/pool.h), implemented in
  [`pool.c`](../../libdesktop/src/sys/pool.c).
