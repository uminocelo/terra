# Changelog

## Unreleased

### Added

- **Terra 1.3 app chrome** (US-9):
  - `View.spacer/1` — zero-size grow child for pushing siblings in stacks.
  - `View.overlay/3` — base + absolute layers (later placements paint on top);
    measure equals the base; layer rects fill opaque before place.
  - Widgets: `tabs/2` + `tabs_event/3`, `status_bar/2` / `footer/2`,
    `modal/2` + `modal_event/2` (confirm / prompt / error). Parent-owned only.

- **Mouse events and key modifiers** (US-8):
  - SGR mouse reporting on Terminal enter (`1000h`/`1006h`); disabled on restore
    (modes torn down before leaving the alt screen).
  - Parser events `{:mouse, :click, button, row, col}` and
    `{:mouse, :wheel, direction, row, col}` (0-based cells; click/wheel on press).
  - `{:shift, :tab | nav}` / `{:alt, nav}` / `{:alt|:shift, {:char, g}}` via ESC,
    CSI letter/tilde mods, Kitty CSI-u, and xterm `27;mod;code~`.
  - `Terra.Terminal.ANSI.mouse_tracking/1`; viewport wheel scrolls via
    `Widget.viewport_event/3`.

### Changed

- Shift-Tab now emits `{:shift, :tab}` (was `{:ctrl, :tab}`). `Terra.Focus`
  still accepts `{:ctrl, :tab}` as a compatibility alias.

- **Terra 1.3 effects foundation** (US-7):
  - `{:batch, [cmd]}` and `{:sequence, [cmd]}` (nested lists flatten; sequence
    waits for one-shot results / stream exit; nested batch waits for all children).
  - `{:task, fun, msg}` — run a 0-arity function off the view path; delivers
    `{msg, {:ok, value} | {:error, reason}}`.
  - Runtime option `:coalesce_ms` — optional render coalescing (off by default);
    `Terra.Test.paint_count/1` for assertions.

- **Terra 1.2 chat-capable stack** (MVP walking skeleton):
  - `{:stream, cmd, msg}` / opts with `line: true`; `{:port_write, id, iodata, msg}`;
    `{:port_kill, id, msg}` (`{:port, …}` unchanged).
  - `Terra.Runtime.send/2` and `Terra.Test.inject/2` / `feed_stream/3`.
  - Bracketed paste, navigation keys, shift/alt+enter.
  - Flex `:grow` / min/max and text `wrap: :word|:hard|:ellipsis`.
  - Widgets: viewport (stick-to-bottom), textarea, password; styled `text/1` spans.
  - `examples/chat.exs` — sidebar + scrolling log + prompt + streaming reply.

## 1.1.0

### Added

- `{:read_file, path, msg}` and `{:port, cmd, msg}` commands. `init/1` and
  `update/2` return them as data; the runtime runs the work off the view path
  and delivers `{msg, {:ok, data} | {:error, reason}}` back to `update/2`.
  `view/1` stays pure. See `Terra.Command` and `guides/effects.md`.
- `examples/keys.exs`, a key debugger showing the last 20 parsed input events.
- `examples/test_watcher.exs`, a mix test watcher: runs `mix test --no-color`
  as a port command, parses failures into file, line, name and assertion, and
  renders them in a selectable list with an assertion pane and progress while
  the suite runs.
- Input parser fixtures covering split CSI sequences, split UTF-8 graphemes,
  Ctrl+C and unknown escape sequences.

Still zero runtime dependencies.

## 1.0.0

First stable release: the runtime (`init` / `update` / `view`), the restore
contract, input events with buffered partial sequences, cell-grid diffing,
`vstack` / `hstack` / `box` / `text`, list, progress, spinner and text input
widgets, focus, themes, `{:tick, ms, msg}` commands, `{:resize, w, h}` events,
`Terra.Test`, and the counter, tick, menu, todo and pomodoro examples.
