# Changelog

## Unreleased

## 1.5.1

Terra 1.5.1 fixes running inside IEx ([#10](https://github.com/uminocelo/terra/issues/10)).

### Changed

- `Terra.run/2` returns `{:error, :shell_running}` inside IEx instead of running
  with line-buffered input, where every key waited for Enter
  ([#10](https://github.com/uminocelo/terra/issues/10)). Run apps with
  `mix run` or `elixir`.

### Fixed

- Wait for terminal cleanup before returning a successful result from `Terra.run/2`.
- Preserve UTF-8 borders and text when IEx keeps standard output in Unicode
  mode ([#10](https://github.com/uminocelo/terra/issues/10)).

## 1.5.0

Terra 1.5 Later+ — anchored popup / popover (US-15).

### Added

- **Anchored popup** (US-15):
  - `View.resolve_placement/2` and overlay layer opts `:anchor`, `:placement`
    (`:below` / `:above` / `:start` / `:end` / `:center`), `:offset`, `:clamp`.
    Absolute `:row`/`:col` keep pre-1.5 clip-at-edge behaviour (clamp defaults
    on only when `:anchor` is set).
  - `Widget.popup/2` (`:panel` | `:menu`) and `popup_event/2` — `:dismiss`,
    `{:cursor, n}`, `{:select, id}`, outside-click dismiss when `state.rect`
    and mouse click coords are present.
  - Composition guide recipe; `examples/popup.exs` / `popup_app.exs` with
    headless coverage.

## 1.4.0

Terra 1.4 Later polish — richer widgets (US-13) and terminal DX (US-14).

### Added

- **Richer widgets** (US-13):
  - `Widget.toast/2`, `toast_tick/1`, `toast_event/2` — overlay-friendly notifications
    with parent-owned queue; dismiss OutMsg is `{:dismiss, id}` (timeout coerced).
  - `Widget.badge/1` (`tag/1` / `pill/1` aliases), `paginator/2` + `paginator_event/3`,
    `timer/2` / `stopwatch/2` + `timer_format/2`.
  - `Widget.tree/2` + `tree_event/2` — expand/collapse, keyboard selection, empty state.
  - `Widget.sparkline/2` — fixed-width bars; empty/single-point safe; optional min/max/height.
  - Form controls: `checkbox/2`, `radio/2`, `select/2` with event helpers; `form/2`,
    `form_event/2`, `form_validate/2` (submit validation, focus first error).
    Form field `type: :select` is a documented radio-like alias; standalone `select/2`
    keeps open/close dropdown behaviour.
  - `Widget.file_picker/2` + `file_picker_event/2` — dirs vs files, navigate/select,
    optional extension filter (fixture entries; no FS in unit tests).

- **Terminal DX** (US-14):
  - Runtime/Terminal `screen: :inline` skips the alternate screen so quit leaves
    scrollback visible; default remains `:alt`.
  - `Terra.Terminal.window_title/1` (OSC 2) and `cursor_shape/1` (DECSCUSR);
    unsupported terminals ignore the bytes. Restore resets cursor shape.
  - `{:exec, cmd, msg}` leaves the TUI, runs a shell string or `{exe, args}` on
    the inherited TTY (`Port` `:nouse_stdio`), then restores; `lines` is usually
    `[]` (stdout not captured). `Terra.Command.editor/2` builds a
    `$VISUAL`/`$EDITOR` exec. Start failures / `:busy` deliver errors without
    corrupting the terminal; runtime skips paint while external and full-repaints
    after resume.
  - `{:suspend, msg}` leave/resume round-trip; on a real Unix TTY best-effort
    `SIGTSTP` / `SIGCONT` (`{:error, :suspend_failed}` if signaling fails).
    Ctrl+Z arrives as `{:ctrl, :z}` (ISIG off) — map it to suspend/exec in the app.
  - Opt-in `kitty_keyboard: true` pushes Kitty keyboard protocol on enter and
    pops on exit; parser accepts unmodified CSI-u and Ctrl-modified reports.
  - `Terra.Markdown` syntax highlighting for `elixir` / `json` / `text` fences,
    plus a pluggable `:lexer` callback; unknown languages stay plain green.

## 1.3.0

Ships Terra 1.2 (chat-capable MVP) and Terra 1.3 (app shell) together — first
Hex release after 1.1.2.

### Added

- **Goldens, composition, Markdown** (US-12):
  - `Terra.Test.assert_golden/2-3` and `diff_frames/2`; rewrite fixtures with
    `TERRA_UPDATE_GOLDENS=1`.
  - `guides/composition.md` — parent-owned widget nesting (no child GenServers).
  - `Terra.Markdown.to_view/1` — headings, emphasis, lists, quotes, fenced code
    → View tree (zero-dependency subset).

- **Key map and pickers** (US-10):
  - `Terra.Key` bindings helper.
  - Widgets: `help` / `help_short`, `table`, `filterable_list`, `command_palette`
    with documented OutMsgs (parent-owned).

- **Terminal polish** (US-11):
  - `Terra.Terminal.Capabilities` from `COLORTERM` / `TERM` / `TERM_PROGRAM` /
    `COLORFGBG`.
  - Style RGB `{r,g,b}` with downsample to 256 / 16 / mono; `Theme.adaptive/2`
    and `resolve_style/3`.
  - `Terminal.copy/1` (OSC 52); `Terra.log_to_file/1` (file Logger).

- **App chrome** (US-9):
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

- **Effects foundation** (US-7):
  - `{:batch, [cmd]}` and `{:sequence, [cmd]}` (nested lists flatten; sequence
    waits for one-shot results / stream exit; nested batch waits for all children).
  - `{:task, fun, msg}` — run a 0-arity function off the view path; delivers
    `{msg, {:ok, value} | {:error, reason}}`.
  - Runtime option `:coalesce_ms` — optional render coalescing (off by default);
    `Terra.Test.paint_count/1` for assertions.

- **Chat-capable stack** (Terra 1.2 MVP):
  - `{:stream, cmd, msg}` / opts with `line: true`; `{:port_write, id, iodata, msg}`;
    `{:port_kill, id, msg}` (`{:port, …}` unchanged).
  - `Terra.Runtime.send/2` and `Terra.Test.inject/2` / `feed_stream/3`.
  - Bracketed paste, navigation keys, shift/alt+enter.
  - Flex `:grow` / min/max and text `wrap: :word|:hard|:ellipsis`.
  - Widgets: viewport (stick-to-bottom), textarea, password; styled `text/1` spans.
  - `examples/chat.exs` — sidebar + scrolling log + prompt + streaming reply.

### Changed

- Shift-Tab now emits `{:shift, :tab}` (was `{:ctrl, :tab}`). `Terra.Focus`
  still accepts `{:ctrl, :tab}` as a compatibility alias.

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
