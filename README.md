# Terra

[![Hex.pm](https://img.shields.io/hexpm/v/terra.svg)](https://hex.pm/packages/terra)
[![Hex Docs](https://img.shields.io/badge/hex-docs-lightgreen.svg)](https://hexdocs.pm/terra)
[![License](https://img.shields.io/hexpm/l/terra.svg)](https://github.com/uminocelo/terra/blob/main/LICENSE)
[![CI](https://github.com/uminocelo/terra/actions/workflows/ci.yml/badge.svg)](https://github.com/uminocelo/terra/actions/workflows/ci.yml)

Zero-dependency terminal UI for Elixir. An Elm-style `init` / `update` / `view` loop, a cell grid that paints only what changed, and a restore contract that gives your terminal back on every exit.

Terra has no NIFs, no port drivers, and no runtime dependencies. Widgets are functions of state you own. `view/1` stays pure. Effects are data the runtime runs for you.

## Demos

Select a screenshot to watch the GIF. The demos use sample data and a custom color palette.

**[Test watcher](examples/test_watcher.exs)** · [Watch the rerun](docs/demos/watcher.gif)

Browse failures with the arrow keys, inspect the selected assertion, and press `r` to rerun the suite.

[![Terra test watcher showing a selected failure beside its assertion](docs/screenshots/watcher.png)](docs/demos/watcher.gif)

| [Chat](examples/chat.exs) · [Watch the stream](docs/demos/chat.gif) | [Popup menu](examples/popup.exs) · [Watch the menu](docs/demos/popup.gif) |
| --- | --- |
| [![Chat with a sidebar, a scrolling conversation and a draft in the prompt](docs/screenshots/chat.png)](docs/demos/chat.gif) | [![Actions menu anchored below moon-a with Archive highlighted](docs/screenshots/popup.png)](docs/demos/popup.gif) |
| Draft your next message while the reply streams in. | Press `m` to open the menu, then Enter to select or Esc to dismiss. |

[Run the examples](#examples) · [Compare Terra with other libraries](#how-terra-fits)

## Features

- **Elm loop.** `init/1`, `update/2`, `view/1`, and an optional `event_to_msg/2`. Keys arrive as events (`{:char, "j"}`, `:up`, `:interrupt`), never as raw bytes.
- **Layout.** `text`, `vstack`, `hstack`, `box`, `spacer`, and `overlay`, with grow, wrap, alignment, padding, borders, and anchored popups.
- **Widgets as data.** Lists, inputs, textareas, viewports, tables, forms, trees, modals, command palettes, toasts, and more. Each widget returns a view plus a documented message. Your app keeps the state.
- **Effects as data.** Timers, file reads, shell commands, streaming ports, tasks, batches, sequences, and suspend/exec so an editor or Ctrl+Z can borrow the TTY and hand it back.
- **Headless tests.** `Terra.Test` renders frames and sends keys with no terminal. Golden snapshots diff in CI.
- **Restore contract.** Quit, Ctrl+C, a crash, or a killed runtime all leave the terminal in cooked mode, on the main screen, with the cursor visible.

## Requirements

- Elixir 1.18 or newer
- OTP 28 or newer

## Installation

```elixir
def deps do
  [
    {:terra, "~> 1.5"}
  ]
end
```

## Usage

Save this as `counter.exs` and run `elixir counter.exs`. Inside a Mix project that already depends on Terra, drop the `Mix.install/1` line and run it with `mix run counter.exs`.

```elixir
Mix.install([{:terra, "~> 1.5"}])

defmodule Counter do
  use Terra

  def init(_opts), do: 0

  def update({:char, "j"}, count), do: count + 1
  def update({:char, "k"}, count), do: count - 1
  def update({:char, "q"}, count), do: {:quit, count}
  def update(_event, count), do: count

  def view(count) do
    box([
      text("Count: #{count}"),
      text("j/k to change, q to quit")
    ])
  end
end

Terra.run(Counter)
```

`j` and `k` change the count. `q` quits and restores the terminal.

`use Terra` adds the `Terra.App` behaviour, imports the layout primitives, and defines a pass-through `event_to_msg/2` you can override.

Map keys to your own messages when you want a smaller `update/2`:

```elixir
def event_to_msg({:char, " "}, _state), do: :toggle
def event_to_msg(_event, _state), do: :ignore
```

`update/2` returns the next state, `{:quit, state}`, or `{state, commands}`.

```elixir
def init(_opts), do: {0, [{:tick, 100, :tick}]}

def update(:tick, ticks), do: {ticks + 1, [{:tick, 100, :tick}]}
```

Command shapes live in `Terra.Command`: `{:tick, ms, msg}`, `{:read_file, path, msg}`, `{:port, cmd, msg}`, `{:stream, cmd, msg}`, `{:task, fun, msg}`, `{:batch, cmds}`, `{:sequence, cmds}`, `{:exec, cmd, msg}`, and `{:suspend, msg}`. Results come back through `update/2`. `view/1` never runs them.

Other processes can push a message with `Terra.Runtime.send/2`. Resize arrives as `{:resize, width, height}`.

## Widgets

`Terra.Widget` builds views from values you pass in. A list, for example:

```elixir
Terra.Widget.list(["One", "Two", "Three"], selected: index, height: 5)
Terra.Widget.list_event(event, index, length(items))
#=> {:move, index} | {:chosen, index} | :cancel | :ignore
```

The same pattern covers inputs, scrolling logs, tables, forms, trees, popups, and the rest of the kit. `Terra.Focus` handles Tab order. `Terra.Theme` supplies `fg`, `bg`, `accent`, and `border` colors. `Terra.Markdown` turns a small Markdown subset into a view. `Terra.Key` holds key bindings for help widgets.

See [`Terra.Widget`](https://hexdocs.pm/terra/Terra.Widget.html) for the full set and the message each helper returns.

## Testing

No terminal required:

```elixir
machine = Terra.Test.start(Counter, width: 26, height: 4)

machine
|> Terra.Test.send_keys("jj")
|> Terra.Test.render()
```

`Terra.Test.assert_golden/2` compares a frame to a fixture. Set `TERRA_UPDATE_GOLDENS=1` to rewrite fixtures on purpose.

`mix test` is the supported non-interactive path. Piped stdin is not a way to drive the UI: if stdin is not a TTY, Terra does not enter raw mode, and a usable full-screen app is not promised.

## Running an app

Run from a Mix project with `mix run path/to/app.exs`, or with `elixir path/to/app.exs`.

**`iex -S mix` is not supported.** IEx owns stdin, so raw mode, rendering, and restore are not guaranteed. A TTY fallback for IEx may come later.

For a one-shot CLI that should leave scrollback on screen, pass `screen: :inline` (the default is the alternate screen). Opt in to the Kitty keyboard protocol with `kitty_keyboard: true`.

Route logs to a file before `Terra.run/1` so Logger does not write over the UI:

```elixir
Terra.log_to_file("terra.log")
```

## Examples

The examples below are in the [GitHub repository](https://github.com/uminocelo/terra). They are not part of the Hex package. From a checkout:

```bash
mix run examples/counter.exs
```

| Script | What it shows |
| --- | --- |
| `examples/counter.exs` | The smallest app |
| `examples/todo.exs` | A list you can edit |
| `examples/pomodoro.exs` | A timer driven by `{:tick, _, _}` |
| `examples/chat.exs` | Sidebar, scrolling log, textarea, cancellable stream |
| `examples/popup.exs` | Anchored menus and floating panels |
| `examples/keys.exs` | The last parsed input events |
| `examples/test_watcher.exs` | `mix test` as a port command |

## Restore contract

Terra owns the terminal only while the app runs. It puts the terminal back on every exit path:

- `{:quit, state}` from `update/2`
- Ctrl+C (`:interrupt`)
- a crash in `init/1`, `update/2`, or `view/1`
- the process that called `Terra.run/1` dying, or the runtime being killed

After each path the terminal is in cooked mode, the cursor is visible, and you are back on the main screen. If a callback raises, Terra restores first and then re-raises. The error is never swallowed.

[![Ctrl+C leaves a shell that can echo](docs/restore.gif)](docs/restore.gif)

## Documentation

- [Getting started](https://hexdocs.pm/terra/getting_started.html) — install, events, commands, layout, tests
- [Tutorial](https://hexdocs.pm/terra/tutorial.html) — counter, ticks, menus, styling
- [Effects as data](https://hexdocs.pm/terra/effects.html) — files, ports, streams
- [Composition](https://hexdocs.pm/terra/composition.html) — parent-owned widgets, no child processes
- [API reference](https://hexdocs.pm/terra)
- [Teaching site](https://uminocelo.github.io/terra/)

## How Terra fits

[Owl](https://github.com/fuelen/owl) works well for a Mix task that prompts for input, shows a spinner, and prints a results table. Terra fits a different workflow, like keeping the test watcher open while you browse failures and rerun tests.

[Ratatouille](https://github.com/ndreynolds/ratatouille) and Terra both use an Elm-style loop. Ratatouille uses a declarative view DSL backed by termbox through `ex_termbox`. Terra renders a grid of cells and writes changes using ANSI sequences, with no runtime dependencies. You can simulate keystrokes and check the rendered output in ExUnit with [Terra.Test](#testing).

[TermUI](https://github.com/agentjido/term_ui) is also Elm-style, with a larger widget set, charts, extra backends, and an optional NIF for control-key input. [Tuix](https://github.com/ryanwinchester/tuix) is a LiveView-style component framework and needs OTP 29. Use Terra when you want the loop, widgets as functions of your state, and the restore contract.

Terra does not ship NIFs, a nested-component runtime, an SSH server, or a charting engine.

## Development

Elixir 1.18+ and OTP 28+. No runtime dependencies.

```bash
mix deps.get
mix test
mix run examples/keys.exs
```

`mix test` needs no terminal. See [CONTRIBUTING.md](CONTRIBUTING.md) for the rest.

The teaching site is a Vite app under `site/`. `.github/workflows/pages.yml` builds it on every push to `main`.

## License

[MIT](LICENSE)
