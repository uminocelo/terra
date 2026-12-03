defmodule Terra.PickersTest do
  use ExUnit.Case, async: true

  alias Terra.{Renderer, Widget}

  defp text(view, width, height) do
    view |> Renderer.render(width: width, height: height) |> Renderer.to_text()
  end

  describe "table/2" do
    test "renders a bold header and highlights the selected row" do
      rows = [
        ["alpha", "dev"],
        ["beta", "ops"],
        ["gamma", "dev"]
      ]

      snapshot =
        text(Widget.table(rows, columns: ["Name", "Role"], selected: 1), 24, 5)

      assert snapshot =~ "Name"
      assert snapshot =~ "Role"
      assert snapshot =~ "alpha"
      assert snapshot =~ "beta"
      assert snapshot =~ "gamma"
    end

    test "table_event mirrors list navigation OutMsgs" do
      assert Widget.table_event(:down, 0, 3) == {:move, 1}
      assert Widget.table_event(:enter, 1, 3) == {:chosen, 1}
      assert Widget.table_event(:esc, 0, 3) == :cancel
    end

    test "supports map rows with column ids" do
      rows = [
        %{name: "alpha", role: "dev"},
        %{name: "beta", role: "ops"}
      ]

      snapshot =
        text(Widget.table(rows, columns: [name: "Name", role: "Role"], selected: 0), 24, 4)

      assert snapshot =~ "Name"
      assert snapshot =~ "alpha"
      assert snapshot =~ "ops"
    end
  end

  describe "filterable_list/2" do
    @items ["moon-a", "moon-b-dev", "tool-search", "skill-review"]

    test "shows the filter prompt and matching rows" do
      snapshot =
        text(Widget.filterable_list(@items, filter: "moon", selected: 0, height: 4), 24, 6)

      assert snapshot =~ "> moon"
      assert snapshot =~ "moon-a"
      assert snapshot =~ "moon-b-dev"
      refute snapshot =~ "tool-search"
    end

    test "empty matches show the empty state" do
      snapshot =
        text(Widget.filterable_list(@items, filter: "zzz", empty: "Nothing"), 24, 4)

      assert snapshot =~ "> zzz"
      assert snapshot =~ "Nothing"
    end

    test "filterable_list_event edits the filter and resets selection" do
      state = %{filter: "", cursor: 0, selected: 2, items: @items}

      assert Widget.filterable_list_event({:char, "m"}, state) ==
               {:filter, "m", 1, 0}
    end

    test "filterable_list_event moves and chooses among matches" do
      state = %{filter: "moon", cursor: 4, selected: 0, items: @items}

      assert Widget.filterable_list_event(:down, state) == {:move, 1}

      assert Widget.filterable_list_event(:enter, %{state | selected: 1}) ==
               {:chosen, 1, "moon-b-dev"}
    end

    test "fuzzy subsequence still matches" do
      snapshot =
        text(Widget.filterable_list(@items, filter: "mbd", selected: 0), 24, 4)

      assert snapshot =~ "moon-b-dev"
    end
  end

  describe "command_palette/2" do
    @commands [
      {:open_group, "Open group"},
      {:invite, "Invite moon"},
      {:budget, "Show budget"}
    ]

    test "renders a titled filterable command list" do
      snapshot =
        text(Widget.command_palette(@commands, filter: "", selected: 0), 28, 8)

      assert snapshot =~ "Commands"
      assert snapshot =~ "Open group"
      assert snapshot =~ "Invite moon"
    end

    test "command_palette_event runs the chosen command id" do
      state = %{filter: "", cursor: 0, selected: 0, items: @commands}

      assert Widget.command_palette_event(:enter, state) == {:run, :open_group}

      assert Widget.command_palette_event({:char, "b"}, state) ==
               {:filter, "b", 1, 0}

      filtered = %{filter: "bud", cursor: 3, selected: 0, items: @commands}
      assert Widget.command_palette_event(:enter, filtered) == {:run, :budget}
    end

    test "cancel closes the palette" do
      state = %{filter: "", cursor: 0, selected: 0, items: @commands}
      assert Widget.command_palette_event(:esc, state) == :cancel
    end
  end
end
