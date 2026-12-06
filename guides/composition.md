# Composition guide

Terra keeps **parent-owned state**. Widgets are pure functions: they turn the
values you pass in into a `Terra.View`, and their `*_event` helpers return
documented OutMsgs for your `update/2`. Nothing under `Terra.Widget` runs a
loop, spawns a GenServer, or owns a process.

That is intentional. Nested Bubbles-style child runtimes are a hard non-goal.
Compose by nesting **views** and routing events in the parent app.

## The pattern

1. Keep widget state in the app (`draft`, `cursor`, `offset`, `selected`, …).
2. Build the frame in `view/1` by calling widget render functions.
3. In `event_to_msg/2` / `update/2`, call the matching `*_event` helper and
   pattern-match the OutMsg.

```elixir
defmodule ChatShell do
  use Terra
  alias Terra.{Focus, Widget}

  def init(_opts) do
    %{
      focus: :prompt,
      log: "welcome\n",
      offset: 0,
      stick: true,
      draft: "",
      cursor: 0,
      moons: ["moon-a", "moon-b"],
      selected: 0
    }
  end

  def event_to_msg(event, state) do
    case Focus.event(event, Focus.ids(view(state)), state.focus) do
      {:focus, id} -> {:focus, id}
      :ignore -> route(event, state)
    end
  end

  defp route(event, %{focus: :prompt} = state) do
    Widget.textarea_event(event, state.draft, state.cursor)
  end

  defp route(event, %{focus: :sidebar} = state) do
    Widget.list_event(event, state.selected, length(state.moons))
  end

  defp route(event, state) do
    Widget.viewport_event(event, state.offset,
      height: 10,
      line_count: length(String.split(state.log, "\n"))
    )
  end

  def update({:focus, id}, state), do: %{state | focus: id}

  def update({:edit, draft, cursor}, state),
    do: %{state | draft: draft, cursor: cursor}

  def update({:submit, text}, state) do
    %{state | log: state.log <> text <> "\n", draft: "", cursor: 0, stick: true}
  end

  def update({:move, index}, state), do: %{state | selected: index}
  def update({:scroll, offset, stick}, state), do: %{state | offset: offset, stick: stick}
  def update(_msg, state), do: state

  def view(state) do
    sidebar =
      Focus.focus(
        box(Widget.list(state.moons, selected: state.selected), title: "moons"),
        :sidebar
      )

    log =
      Focus.focus(
        Widget.viewport(state.log,
          offset: state.offset,
          height: 10,
          stick_bottom: state.stick
        ),
        :log
      )

    prompt =
      Focus.focus(
        Widget.textarea(state.draft,
          cursor: state.cursor,
          focused: state.focus == :prompt,
          max_height: 4
        ),
        :prompt
      )

    hstack([
      box(sidebar, width: 18),
      vstack([box(log, grow: 1), box(prompt, height: 5)], grow: 1)
    ])
  end
end
```

## What to nest

| Piece | Parent owns | Helper |
| --- | --- | --- |
| Scrollable log | `offset`, `stick`, lines | `Widget.viewport` / `viewport_event` |
| Multiline prompt | `draft`, `cursor` | `Widget.textarea` / `textarea_event` |
| Sidebar roster | `selected`, items | `Widget.list` / `list_event` |
| Tabs / modal / palette | open flag + selection | `Widget.tabs`, `modal`, `command_palette` |
| Popup / popover | `open?`, cursor, optional rect | `Widget.popup` / `popup_event` + overlay `:anchor` |
| Toast queue | list of `{id, message, level}` + ticks | `Widget.toast` / `toast_tick` / `toast_event` |
| Tree (channels → moons) | `expanded` MapSet + selected id | `Widget.tree` / `tree_event` |
| Setup wizard | field values, errors, focus | `Widget.form` / `form_event` / `form_validate` |
| Attach file | `cwd`, entry list, selected | `Widget.file_picker` / `file_picker_event` |
| Badge / pages / timer / spark | label, page index, elapsed ms, series | `badge`, `paginator`, `timer`, `sparkline` |

Use `View.overlay/3` to layer a modal, command palette, popup, or toast over the
main shell. Use `Terra.Key` so the same binding list drives matching and help.

### Modal vs toast vs popup vs palette

| Widget | Role | Placement |
| --- | --- | --- |
| `modal` | Blocking confirm / prompt / error | Absolute `:row`/`:col` (often centered) |
| `toast` | Transient notice with timeout | Absolute corner / edge |
| `popup` | Anchored panel or context menu | `:anchor` + `:placement` via `resolve_placement/2` |
| `command_palette` | Fuzzy command runner | Absolute (typically top-center) |

Popup does not replace the others: it is the anchored/generic case. The parent
still owns `open?` and menu cursor; call `popup_event/2` only while open.

### Anchored popup recipe

```elixir
shell = hstack([box(sidebar, width: 18), box(log, grow: 1)])

if state.menu_open? do
  menu =
    Widget.popup(state.actions,
      kind: :menu,
      cursor: state.menu_cursor,
      title: "Actions"
    )

  overlay(shell, [
    {menu,
     anchor: %{row: state.selected + 1, col: 0, width: 18, height: 1},
     placement: :below,
     clamp: true}
  ])
else
  shell
end
```

In `update/2`, route keys to `Widget.popup_event/2` while `menu_open?` is true:
`:dismiss` closes, `{:cursor, n}` moves, `{:select, id}` applies the action and
closes. Outside-click dismiss works when you pass `rect: {row, col, w, h}` in
the event state and the runtime delivers `{:mouse, :click, …}` coords.

### Later widgets (US-13)

Toasts, trees, form controls, and the file picker follow the same parent-owned
rule: render with the widget function, keep state in the app, and pattern-match
OutMsgs from `*_event` helpers. File picker unit tests pass fixture entry lists
(`%{name:, type: :file | :dir}`) — the widget never reads the filesystem; apps
that need a listing use `{:read_file, …}` / port commands after a pick.

## Reference in this repo

`examples/chat.exs` / `examples/chat_app.exs` is the Terra 1.2 walking skeleton:
flex sidebar + viewport log + textarea prompt + streaming port. Headless
coverage lives in `test/terra/chat_example_test.exs`.

`examples/popup.exs` / `examples/popup_app.exs` shows an anchored context menu
over a sidebar (`m` / Enter open, Esc dismiss, Enter select → log). Headless
coverage: `test/terra/popup_example_test.exs`.

## What not to do

- Do not start a GenServer per widget.
- Do not put `update/2` inside a child module that Terra calls for you — the
  runtime only calls your app module.
- Do not reach for a nested component framework; lift state and pass OutMsgs.
