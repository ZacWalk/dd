# Applications

How an application is built on libdesktop. [c.md](c.md#applications-in-c) holds the rules every application follows,
[memory.md](memory.md) and [threads.md](threads.md) the rules for its memory and threads. libdesktop's own documents
say how each layer works ([ui](../../libdesktop/docs/ui.md), [platform](../../libdesktop/docs/platform.md),
[the agent's session](../../libdesktop/docs/mcp.md)), and its headers own the exact API.

## The design in brief

- **A window holds views.** A view - Diffractor's address bar, its items, its status bar - is a logical window: its own
  layout, layer, damage, focus, callback and accessibility, composited into the native window that shows it.
- **The UI is data the application owns.** A view is a constant definition and one block, made once - most at startup -
  and never moved. libdesktop allocates nothing per control, per item or per frame.
- **One callback per view.** Controls handle their own pointer, keys, IME, clipboard and undo, and the view hears what
  they mean: a press, a change, a selection, a rename. libdesktop also asks the view questions, which it answers into
  buffers libdesktop provides.
- **Variable data is bound**, not copied: a list, table, grid, tree or chart reads the application's records in place,
  through a static table of their fields.
- **A canvas is the one low-level path**, for the application's own content: a game, an emulator's screen, a web page,
  a drawing.

## The run

```c
int main(void)
{
	static const pf_app app = {.ctx = &state, .start = app_start, .stop = app_stop};
	const pf_config config = {.name = DD_STR("Diffractor"), .alloc = sys_heap_allocator(), .ui = &app_tables};
	return pf_run(&config, &app);
}
```

- **`pf_config` names the application** - its log, settings and folders are named from it - and takes its allocator,
  which must be safe from any thread, as `sys_heap_allocator()` is: the platform calls it from the loop, the rasteriser's
  bands and any worker making a block to post.
- **`start`** opens the first window and shows its views; **`step`** is a game's fixed step; **`stop`** saves what must
  be saved, and the application's workers have stopped by the time it returns.
- **The application's tables** - strings, commands, menus and the theme (`ui_app_def`), and what only it can tell the
  agent (`ui_agent_app`) - are constant, and outlive the run.

## Views in slots

A window's arrangement is static data: slots docked to its edges, with splitters. The application puts a view in each
slot and swaps it (`ui_window_set_view`), as Diffractor's client area swaps the items, the viewer and each task's view.
Native windows serve only what must leave the main window: popups, menus, tooltips, dialogs, and a view on a second
monitor, which is the same view in another window.

A view is two things, joined by offsets:

- **The definition**: a `static const` table of `ui_def` rows - each control's kind, id, layout and label, and where in
  the block its state lives. It is shared by every instance of the view, and tests and the agent enumerate it.
- **The block**: the application's own struct - a `ui_view` header naming the definition, each control's fixed-size
  state, and fixed buffers for the text it changes. A block is static, made at startup, or taken from the allocator
  when its dialog opens.

```c
enum { ID_TEXT = 1, ID_PROGRESS };

typedef struct status_view
{
	ui_view view; /* the header: its definition, size, layer and focus */
	ui_label_state text;
	char text_buf[160];
	ui_progress_state progress;
} status_view;

static const ui_def status_def[] = {
	{.kind = UI_ROW, .children = 2, .pad = 4, .gap = 8},
	{.kind = UI_LABEL, .id = ID_TEXT, .grow = 1, .state = offsetof(status_view, text),
	 .buffer = offsetof(status_view, text_buf), .capacity = sizeof(((status_view*)0)->text_buf)},
	{.kind = UI_PROGRESS, .id = ID_PROGRESS, .width = 160, .state = offsetof(status_view, progress)},
};

static status_view status = {.view = {.def = status_def, .count = 3, .size = sizeof status}};

ui_window_set_view(window, SLOT_STATUS, &status.view, status_event, &state); /* at startup */

snprintf(status.text_buf, sizeof status.text_buf, "%u items", count); /* when it changes */
ui_update(&status.view, ID_TEXT);
```

- **A view is checked when it is shown**: every offset and capacity inside the block, every id unique, every count of
  children consistent. Anything else stops the program.
- **The application writes its block and calls `ui_update`.** What it changes is never reported back as an event.
- **ui holds the block** from `UI_EV_OPENED` to `UI_EV_CLOSED`; then it is the application's again.
- **Modes are data**: panels are visibility flags and switches in a definition that holds every variant; a whole mode
  is a view swapped into a slot. A dialog is a view in a window its owner owns (`ui_dialog_show`); its answer is an
  event, and no loop nests.

## One callback per view

```c
typedef uint32_t ui_view_fn(void* app, ui_view* view, const ui_event* e, ui_reply* reply);
```

| Events | What they are |
| --- | --- |
| Notifications | press, command, toggle, change, commit, cancel, select, open, expand, rename, drop, context, sort, link. A menu row, a key, a button and the agent's command are the same press |
| Queries | libdesktop asks and the view answers into `reply`, a buffer with a stated capacity: an item's picture, a tooltip, a menu's dynamic rows, completions, a command's state and why it is disabled, a drag's data |
| A canvas's input | paint, with a draw recorder; the raw pointer, keys and text; a step at a fixed rate |
| The view's own life | opened, closed, resized, focus, theme, scale, a posted result, a timer (`ui_view_timer`) |

A callback returns `UI_DEFAULT`, so the control or the window does its default and an unhandled key or command passes
on to the window; `UI_DONE`; or `UI_ANSWERED`, with a query's answer in `reply`. A callback is safe with no guards,
scopes or deferred deletion, under [the three rules](threads.md#callbacks).

## Variable data

The application binds its records through a static table of their fields; the control reads them in place, lays out
only what shows, and draws each record from a template.

```c
static const ui_field item_fields[] = {
	{.use = UI_USE_KEY, .type = UI_TYPE_U64, .at = offsetof(item, key)},
	{.use = UI_USE_TITLE, .type = UI_TYPE_REF, .at = offsetof(item, name)},
	{.use = UI_USE_STATE, .type = UI_TYPE_U8, .at = offsetof(item, ui_state)},
};

ui_bind(&items.view, ID_ITEMS, (ui_binding){
	.fields = item_fields, .field_count = 3,
	.records = listing->items, .count = listing->count, .stride = sizeof(item),
	.base = listing->block,                        /* what UI_TYPE_REF fields are refs into */
	.order = order, .order_count = order_count,    /* the application's sort and filter */
	.generation = listing->block->tag,             /* the base block's tag when bound */
	.tags = {{.at = &listing->generation, .value = listing->generation}}});
```

- **The control does the work**: virtualisation, layout, selection, the keyboard, inline rename, drag and drop,
  accessibility, and the agent's reading of rows. The view hears what they mean, and answers the picture query with a
  texture, or "pending" while it loads one; when the picture arrives it calls `ui_changed` with the record's key.
- **Nothing is allocated per item.** A control's state for a record is a byte in the record, so a selection survives
  sorting; the order and section arrays are the application's.
- **A binding lasts until it is bound again or unbound** (`ui_unbind`). Its `generation` and `tags` make ui stop the
  program where it would read a block freed or an array moved without a binding again
  ([memory.md](memory.md#references)).
- **The same binding serves every collection**: tables bound again each sample, ring buffers for charts, trees by
  parent and child indices, packed properties in a property grid, memory in a hex view, a text screen in a
  character-cell grid, pixels in a framebuffer.
- **Small variable sets** - a breadcrumb's segments, tabs, chips - are a repeat over a bounded array in the block.

## Commands

A static table - id, name, text, keys, icon - read by menus, the menu bar, toolbars, keys and chords, macOS's global
menu and the agent. Menus list rows by command id; a dynamic section - open-with applications, recent places - is filled
by query into a bounded buffer. The application keeps command state in an array it updates; why a command is disabled
comes by query when it is hovered.

## Background work

Work runs on `sys`'s pool through strands, and results come back as posts the view hears as `UI_EV_POSTED`, checked
against the view's generation before they are applied ([threads.md](threads.md)). A worker never touches a block or a
bound record.

## Rules for the UI

- **The UI thread does no slow work**: no file, database, decoding, hashing or network call in a callback or a paint.
  A paint lacking data asks for it and draws what it has.
- **Existence is not visibility**: a hidden panel still binds, counts and ticks; only its drawing waits until it shows.
- **A control the user is moving keeps its value**: refreshes it triggered coalesce, drop superseded results, and never
  write back to it.
- **A command the system cannot perform is absent, not dimmed**, and that is asked of the running system, not fixed at
  build time.
- **Every renderer draws the same picture.** Animation is decoration: with it off, every transition completes at once,
  to the same result.

## Agent mode

- **Every application serves libdesktop's MCP session**: `-mcp` for an MCP client, `-tool:` for one call. The generic
  tools read views, press, set, select and scroll through the same events as input, and take screenshots out of sight
  ([libdesktop/docs/mcp.md](../../libdesktop/docs/mcp.md)).
- **An application adds tools only for what the generic ones cannot reach**, and documents its server, permission
  tiers and tools in its own `docs/mcp.md`.
- **Its agent test** is `libdesktop_add_agent_test()`, headless on Windows, Linux and macOS.
- **README screenshots** are taken through a session, out of sight, with libdesktop's `tools/mcp_client.py`, which also
  prints a client's configuration with `--config`.

## Rendering

Diffractor and ImageWalker choose the renderer automatically. The other applications draw on the CPU by default;
`dd run -gpu` (the price-app viewer: `dd app -gpu`) opts into automatic GPU selection, and `-cpu` selects software
explicitly. The same switches work on the executable; the wrappers pass them through without changing the build.

## Diffractor and ImageWalker

- **Diffractor first**: when a shared library's trade-off arises, Diffractor's experience wins and the others adapt.
- **ImageWalker 3.0** (`imagewalker/src30`) is a reduced Diffractor - no index or complex search - with Light and Dark
  themes, following the system's by default. Shared views, monitors, metadata blocks, codecs and file dialogs stay in
  step with Diffractor's through the parity tables in both repositories' `AGENTS.md`.
- **ImageWalker's preserved releases**, 1.0 (`src10`) and 2.x (`src2x`, one folder with a build per release), are C on
  the Windows SDK and libfiles. Each keeps its features, look, resources, menus, shortcuts, dialogs, formats, settings,
  logs and x86 build, and changes only to fix a defect, to follow a shared library's API, or to move to C.
