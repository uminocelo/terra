# Effects as data

`view/1` is pure: it takes state and returns a tree of text, stacks and boxes.
It never reads a file, runs a shell command, or talks to the network. Effects
in Terra are **commands**, and commands are plain data returned from `init/1`
and `update/2`.

```elixir
def update(:refresh, state) do
  {state, [{:read_file, "data/todos.txt", :loaded}]}
end
```

The runtime executes the command off the view path and delivers the result to
`update/2` like any other message, wrapped as `{msg, result}`:

```elixir
def update({:loaded, {:ok, contents}}, state), do: %{state | text: contents}
def update({:loaded, {:error, reason}}, state), do: %{state | error: inspect(reason)}
```

## The shapes

| Command | Delivered to `update/2` |
| --- | --- |
| `{:tick, ms, msg}` | `msg` after `ms` milliseconds |
| `{:read_file, path, msg}` | `{msg, {:ok, contents} \| {:error, reason}}` |
| `{:port, cmd, msg}` | `{msg, {:ok, {lines, status}}}` when the command finishes, `{msg, {:error, reason}}` when the port cannot start, closes, or crashes |
| `{:stream, cmd, msg}` | `{msg, {:chunk, data, id}}` as output arrives, then `{msg, {:exit, status, id}}`; start failure is `{msg, {:error, reason}}` with no id |
| `{:stream, cmd, msg, opts}` | Same, with `line: true` to get `{msg, {:line, data, id}}` instead of chunks (partial final line flushed on exit) |
| `{:port_write, id, iodata, msg}` | `{msg, :ok}` or `{msg, {:error, :unknown_id \| reason}}` |
| `{:port_kill, id, msg}` | `{msg, {:exit, :killed, id}}` or `{msg, {:error, :unknown_id}}` |
| `{:batch, [cmd]}` | Starts every child without waiting; nested lists flatten |
| `{:sequence, [cmd]}` | Starts the next child after the previous completes |
| `{:task, fun, msg}` | `{msg, {:ok, value}}` or `{msg, {:error, reason}}` (raise/throw/exit) |
| `{:exec, cmd, msg}` | Leaves the TUI, runs `cmd` on the inherited TTY (`:nouse_stdio`), restores; `{msg, {:ok, {lines, status}}}` (`lines` usually `[]`) or `{msg, {:error, reason}}` (`:busy` if already external) |
| `{:suspend, msg}` | Leaves the TUI, best-effort Unix `SIGTSTP` on a real TTY, restores; `{msg, :ok}` or `{msg, {:error, reason}}` (`:suspend_failed` / `:busy`) |

A non-zero exit status from a port or stream command is data, not an error: the
command ran and produced output, and your app decides what that output means. A
failing `mix test` run is still parseable. Empty stream chunks are skipped.

### External editor and Ctrl+Z

Terra turns off tty `ISIG` while it owns the terminal, so Ctrl+Z arrives as
`{:ctrl, :z}` instead of suspending the process. Map it to `{:suspend, msg}` or
`{:exec, …}` when you want a shell suspend or `$EDITOR` round-trip:

```elixir
def update({:ctrl, :z}, state), do: {state, [{:suspend, :resumed}]}
def update(:edit, state), do: {state, [Terra.Command.editor(state.path, :edited)]}
def update({:edited, {:ok, _}}, state), do: reload(state)
def update({:edited, {:error, reason}}, state), do: %{state | error: reason}
```

`leave_for_external` / `resume_after_external` keep the restore contract: a
failure to start the editor still returns the TTY to Terra's modes. The child
inherits the VM's TTY (editors work interactively); stdout is not captured, so
treat `status` as the useful result. After resume the runtime full-repaints
(`prev_grid` cleared) because the alt screen was rebuilt.

`{:port, …}` is unchanged: one-shot, result only at exit. Use `{:stream, …}` when
you need tokens or lines while the process is still running; keep the opaque
`id` from chunk/line/exit deliveries to write stdin or cancel.

Use `{:batch, …}` when several effects should start together, and `{:sequence, …}`
when the next effect must wait for the previous result (or stream exit). Nested
lists inside batch/sequence are flattened; a nested batch inside a sequence waits
for all of its children before the next step. `{:task, fun, msg}` runs any
0-arity function off the view path (HTTP, hashing, keychain reads).

### Frame coalescing

Pass `coalesce_ms: 16` (or any positive integer) to `Terra.run/2` /
`Terra.Test.start/2` to coalesce rapid renders into at most one paint per
window. The latest state is always painted when the window ends. Default is
off, so each update still paints immediately.

Return a list of commands to schedule several at once, and return commands from
`init/1` to start work immediately:

```elixir
def init(_opts) do
  {%{status: :running},
   [
     {:batch,
      [
        {:port, "mix test --no-color", :ran},
        {:tick, 150, :tick}
      ]}
   ]}
end
```

```elixir
def update(:ask, state) do
  {state, [{:stream, "claude -p --output-format stream-json", :token}]}
end

def update({:token, {:chunk, data, id}}, state) do
  %{state | buf: state.buf <> data, stream_id: id}
end

def update({:token, {:exit, _status, _id}}, state), do: %{state | stream_id: nil}

def update(:cancel, %{stream_id: id} = state) when is_reference(id) do
  {state, [{:port_kill, id, :token}]}
end
```

## The worked examples

- `examples/keys.exs` is the key debugger: a ring buffer of the last 20 parsed
  events, useful when you suspect the input layer before your own app. Run it
  with `mix run examples/keys.exs`.
- `examples/test_watcher.exs` is the reason this page exists: it runs
  `mix test --no-color` as a port command, parses the output into failures, and
  renders them in a selectable list with an assertion pane. No IO touches
  `view/1`; re-running is just returning the same command data again.
- `examples/chat.exs` is the Terra 1.2 chat shell: flex sidebar + viewport log +
  textarea, live `{:stream, …}` replies, cancel with `c`, and optional
  `Terra.Runtime.send/2` system lines. Headless tests use
  `Terra.Test.feed_stream/3` so CI does not need a real model CLI. Run it with
  `mix run examples/chat.exs`.

These apps are plain `Terra.App` modules you can read top to bottom, and they
are driven headlessly in the test suite.

## The restore contract still holds

Commands change nothing about the terminal. Whether your app quits from
`update/2`, receives Ctrl+C, crashes in a callback, or dies while a port is
still running, the runtime restores cooked mode, a visible cursor and the main
screen. Pending command runners are stopped before the restore, so a slow
`mix test` cannot outlive its window.
