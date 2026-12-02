# Changelog

## Unreleased

### Added

- `{:stream, cmd, msg}` and `{:stream, cmd, msg, opts}` commands. The runtime
  delivers `{msg, {:chunk, data, id}}` (or `{msg, {:line, data, id}}` with
  `line: true`) while the process runs, then `{msg, {:exit, status, id}}`.
  Start failures arrive as `{msg, {:error, reason}}` with no id.
- `{:port_write, id, iodata, msg}` and `{:port_kill, id, msg}` to write stdin
  and cancel a live stream by opaque id (`:killed` exit status on kill).
- `{:port, …}` one-shot behaviour is unchanged.
- `Terra.Runtime.send/2` casts an app message into a live Elm loop (pid is the
  capability). Dead or quit runtimes return `{:error, :noproc}`.
- `Terra.Test.inject/2` wraps send for headless machines; safe after quit.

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
