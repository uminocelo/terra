# Changelog

## Unreleased

### Added

- **Terra 1.3 app chrome** (US-9):
  - `View.spacer/1` — zero-size grow child for pushing siblings in stacks.
  - `View.overlay/3` — base + absolute layers (later placements paint on top);
    measure equals the base.
  - Widgets: `tabs/2` + `tabs_event/3`, `status_bar/2` / `footer/2`,
    `modal/2` + `modal_event/2` (confirm / prompt / error). Parent-owned only.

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
