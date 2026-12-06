# Anchored popup menu used by examples/popup.exs.
#
# Kept in its own file so tests can load the app without taking a terminal.

defmodule PopupDemo do
  @moduledoc """
  Sidebar roster with an anchored context menu.

  Select a row with j/k or arrows, press `m` or Enter to open a menu anchored
  below the row, Esc to dismiss, Enter to select an action into the log.
  `q` quits.
  """

  use Terra

  alias Terra.Widget

  @sidebar_width 18
  @actions [
    {:rename, "Rename"},
    {:archive, "Archive"},
    {:delete, "Delete"}
  ]

  @impl Terra.App
  def init(opts) do
    items = Keyword.get(opts, :items, ["moon-a", "moon-b", "moon-c"])

    %{
      items: items,
      selected: 0,
      menu_open?: false,
      menu_cursor: 0,
      log: "Select a row, m/Enter opens menu.\n"
    }
  end

  @impl Terra.App
  def event_to_msg(event, state) do
    cond do
      event in [{:char, "q"}, :interrupt] ->
        event

      state.menu_open? ->
        {:popup, event}

      true ->
        event
    end
  end

  @impl Terra.App
  def update({:popup, event}, state) do
    popup_state = %{
      kind: :menu,
      items: @actions,
      cursor: state.menu_cursor
    }

    case Widget.popup_event(event, popup_state) do
      :dismiss ->
        %{state | menu_open?: false, menu_cursor: 0}

      {:cursor, cursor} ->
        %{state | menu_cursor: cursor}

      {:select, id} ->
        label = action_label(id)
        item = Enum.at(state.items, state.selected)

        %{
          state
          | menu_open?: false,
            menu_cursor: 0,
            log: state.log <> "#{label} → #{item}\n"
        }

      :ignore ->
        state
    end
  end

  def update({:char, "q"}, state), do: {:quit, state}
  def update(:interrupt, state), do: {:quit, state}

  def update(event, state) when event in [:up, {:char, "k"}] do
    %{state | selected: max(state.selected - 1, 0)}
  end

  def update(event, state) when event in [:down, {:char, "j"}] do
    %{state | selected: min(state.selected + 1, length(state.items) - 1)}
  end

  def update(event, state) when event in [:enter, {:char, "m"}] do
    %{state | menu_open?: true, menu_cursor: 0}
  end

  def update(:esc, state), do: state
  def update(_msg, state), do: state

  @impl Terra.App
  def view(state) do
    sidebar =
      box(Widget.list(state.items, selected: state.selected),
        title: "moons",
        width: @sidebar_width
      )

    log = box(Widget.viewport(state.log, offset: 0, height: 8, stick_bottom: true), grow: 1)
    hint = text("j/k move · m/Enter menu · q quit", dim: true)
    shell = vstack([hstack([sidebar, log]), hint])

    if state.menu_open? do
      menu =
        Widget.popup(@actions,
          kind: :menu,
          cursor: state.menu_cursor,
          title: "Actions",
          hint: "enter select · esc dismiss"
        )

      # +1 accounts for the sidebar box top border row.
      anchor = %{row: state.selected + 1, col: 0, width: @sidebar_width, height: 1}

      overlay(shell, [
        {menu, [anchor: anchor, placement: :below, clamp: true]}
      ])
    else
      shell
    end
  end

  defp action_label(id) do
    case Enum.find(@actions, fn {action_id, _} -> action_id == id end) do
      {^id, label} -> label
      nil -> to_string(id)
    end
  end
end
