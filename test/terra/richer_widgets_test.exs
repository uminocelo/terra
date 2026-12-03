defmodule Terra.RicherWidgetsTest do
  use ExUnit.Case, async: true

  alias Terra.{Renderer, View, Widget}

  defp text(view, width, height) do
    view |> Renderer.render(width: width, height: height) |> Renderer.to_text()
  end

  describe "toast/2 and toast_event/2" do
    test "renders a bordered message suitable for overlay" do
      snapshot = text(Widget.toast("moon joined", level: :info), 40, 6)
      assert snapshot =~ "moon joined"
      assert snapshot =~ "Info"
    end

    test "layers under View.overlay without crashing" do
      base = View.text("main shell........")
      layer = Widget.toast("ping", level: :success)
      snapshot = text(View.overlay(base, {layer, [row: 0, col: 0]}), 40, 8)
      assert snapshot =~ "ping"
    end

    test "toast_tick builds a dismiss command and toast_event keeps ids" do
      assert Widget.toast_tick(timeout: 1_500, id: :join) ==
               {:tick, 1_500, {:toast_dismiss, :join}}

      assert Widget.toast_tick(timeout: nil, id: :x) ==
               {:tick, 3_000, {:toast_dismiss, :x}}

      assert Widget.toast_tick(timeout: -5) ==
               {:tick, 3_000, {:toast_dismiss, :default}}

      assert Widget.toast_event(:esc, %{id: :join}) == {:dismiss, :join}
      assert Widget.toast_event(:enter, []) == {:dismiss, :default}
      assert Widget.toast_event({:toast_dismiss, :join}, %{}) == {:dismiss, :join}
      assert Widget.toast_event(:left, %{}) == :ignore
    end

    test "levels style without crashing" do
      for level <- [:info, :success, :warn, :error] do
        assert text(Widget.toast("x", level: level), 40, 8) =~ "x"
      end
    end
  end

  describe "badge/1 and aliases" do
    test "renders a compact label" do
      snapshot = text(Widget.badge("claude"), 20, 1)
      assert snapshot =~ "claude"
    end

    test "tag and pill alias badge" do
      assert text(Widget.tag("unread", fg: :yellow), 20, 1) =~ "unread"
      assert text(Widget.pill("ok", style: [bold: true]), 20, 1) =~ "ok"
    end
  end

  describe "paginator/2 and paginator_event/3" do
    test "fraction mode shows current/total for first middle and last" do
      assert text(Widget.paginator(1, total: 10), 10, 1) =~ "1/10"
      assert text(Widget.paginator(5, total: 10), 10, 1) =~ "5/10"
      assert text(Widget.paginator(10, total: 10), 10, 1) =~ "10/10"
    end

    test "dots mode highlights the current page" do
      snapshot = text(Widget.paginator(2, total: 3, mode: :dots), 12, 1)
      assert snapshot =~ "○"
      assert snapshot =~ "●"
    end

    test "paginator_event pages prev and next with clamping" do
      assert Widget.paginator_event(:right, 0, 3) == {:page, 1}
      assert Widget.paginator_event(:left, 0, 3) == {:page, 0}
      assert Widget.paginator_event(:page_down, 2, 3) == {:page, 2}
      assert Widget.paginator_event({:char, "h"}, 2, 3) == {:page, 1}
      assert Widget.paginator_event(:up, 1, 3) == :ignore
    end
  end

  describe "timer/2 and stopwatch/2" do
    test "formats running and paused elapsed ms" do
      assert text(Widget.timer(65_000, running: true), 16, 1) =~ "▶ 01:05"
      assert text(Widget.timer(65_000, running: false), 16, 1) =~ "⏸ 01:05"
      assert text(Widget.stopwatch(3_661_000, format: :hms), 16, 1) =~ "1:01:01"
    end

    test "accepts started_at and now opts" do
      snapshot =
        text(Widget.timer(started_at: 1_000, now: 4_000, running: true), 16, 1)

      assert snapshot =~ "▶ 00:03"
    end

    test "timer_format covers mmss and hms" do
      assert Widget.timer_format(0) == "00:00"
      assert Widget.timer_format(61_000) == "01:01"
      assert Widget.timer_format(3_661_000, format: :hms) == "1:01:01"
    end
  end

  describe "tree/2 and tree_event/2" do
    @nodes [
      %{
        id: :channels,
        label: "Channels",
        children: [
          %{id: :ui, label: "#ui-refactor", children: []},
          %{id: :ops, label: "#ops"}
        ]
      },
      {:skills, "Skills", [{:lint, "lint"}]}
    ]

    test "empty tree shows empty state" do
      assert text(Widget.tree([], empty: "None"), 20, 2) =~ "None"
    end

    test "renders collapsed roots and expands children" do
      collapsed = text(Widget.tree(@nodes, selected: :channels), 30, 6)
      assert collapsed =~ "Channels"
      assert collapsed =~ "Skills"
      refute collapsed =~ "#ui-refactor"

      expanded =
        text(
          Widget.tree(@nodes, expanded: MapSet.new([:channels]), selected: :ui),
          30,
          8
        )

      assert expanded =~ "#ui-refactor"
      assert expanded =~ "#ops"
    end

    test "tree_event moves, toggles, and chooses" do
      state = %{nodes: @nodes, expanded: MapSet.new(), selected: :channels}

      assert Widget.tree_event(:down, state) == {:move, :skills}

      assert {:toggle, :channels, expanded} = Widget.tree_event({:char, " "}, state)
      assert MapSet.member?(expanded, :channels)

      open = %{state | expanded: expanded, selected: :channels}
      assert Widget.tree_event(:down, open) == {:move, :ui}

      leaf = %{open | selected: :ui}
      assert Widget.tree_event(:enter, leaf) == {:chosen, :ui}
    end
  end

  describe "sparkline/2" do
    test "handles empty and single-point series" do
      assert text(Widget.sparkline([]), 8, 1) == ""
      snapshot = text(Widget.sparkline([3]), 8, 1)
      assert String.trim(snapshot) != ""
    end

    test "width 1 resamples multi-point series without crashing" do
      snapshot = text(Widget.sparkline([1, 4, 2, 8], width: 1), 8, 1)
      assert String.length(String.trim(snapshot)) == 1
    end

    test "renders flat and varying series within width" do
      flat = text(Widget.sparkline([2, 2, 2, 2], width: 4), 8, 1)
      assert String.length(String.trim(flat)) == 4

      varying = text(Widget.sparkline([1, 4, 2, 8, 3], width: 5), 10, 1)
      assert String.length(String.trim(varying)) == 5
    end

    test "multi-row height stacks bars" do
      snapshot = text(Widget.sparkline([1, 4, 2], height: 3, min: 0, max: 4), 8, 4)
      assert snapshot =~ "█"
    end
  end

  describe "checkbox/2, radio/2, select/2" do
    test "checkbox renders and toggles" do
      assert text(Widget.checkbox(true, label: "On"), 20, 1) =~ "[x] On"
      assert text(Widget.checkbox(false, label: "Off", focused: false), 20, 1) =~ "[ ] Off"
      assert Widget.checkbox_event({:char, " "}, false) == {:toggle, true}
      assert Widget.checkbox_event(:enter, true) == {:toggle, false}
      assert Widget.checkbox_event(:left, true) == :ignore
    end

    test "radio renders group and moves selection" do
      opts = [{"a", "Alpha"}, {"b", "Beta"}]
      snapshot = text(Widget.radio(opts, selected: 1), 24, 3)
      assert snapshot =~ "(•) Beta"
      assert snapshot =~ "( ) Alpha"
      assert Widget.radio_event(:up, 1, 2) == {:select, 0}
      assert Widget.radio_event(:enter, 1, 2) == {:chosen, 1}
    end

    test "select opens, moves, and chooses" do
      options = [{:ex, "Elixir"}, {:rs, "Rust"}]
      assert text(Widget.select(options, selected: 0), 20, 1) =~ "Elixir"

      open = text(Widget.select(options, selected: 1, open: true), 20, 4)
      assert open =~ "Rust"

      state = %{options: options, selected: 0, open: false}
      assert Widget.select_event(:enter, state) == {:open, true}

      opened = %{state | open: true}
      assert Widget.select_event(:down, opened) == {:select, 1}

      assert Widget.select_event(:enter, %{opened | selected: 1}) ==
               {:chosen, 1, {:rs, "Rust"}}

      assert Widget.select_event(:esc, opened) == {:open, false}
    end
  end

  describe "form/2, form_event/2, form_validate/2" do
    @fields [
      %{id: :name, label: "Name", type: :input, required: true},
      %{id: :agree, label: "Agree", type: :checkbox, required: true},
      %{
        id: :provider,
        label: "Provider",
        type: :radio,
        options: [{:claude, "Claude"}, {:grok, "Grok"}]
      }
    ]

    test "renders fields with focus and errors" do
      state = %{
        fields: @fields,
        values: %{name: "x", agree: false, provider: :claude},
        errors: %{agree: "required"},
        focus: :agree
      }

      snapshot = text(Widget.form(state), 40, 16)
      assert snapshot =~ "Name:"
      assert snapshot =~ "Agree:"
      assert snapshot =~ "required"
    end

    test "toggles checkbox and changes radio via form_event" do
      state = %{
        fields: @fields,
        values: %{name: "", agree: false, provider: :claude},
        errors: %{},
        focus: :agree
      }

      assert Widget.form_event({:char, " "}, state) == {:change, :agree, true}
      assert Widget.form_event(:tab, state) == {:focus, :provider}

      radio_focus = %{state | focus: :provider}
      assert Widget.form_event(:down, radio_focus) == {:change, :provider, :grok}
    end

    test "valid and invalid submit" do
      assert Widget.form_validate(@fields, %{name: "", agree: false, provider: :claude}) ==
               {:error, %{name: "required", agree: "required"}}

      values = %{name: "moon", agree: true, provider: :grok}
      assert Widget.form_validate(@fields, values) == {:ok, values}

      state = %{
        fields: @fields,
        values: %{name: "", agree: false, provider: :claude},
        focus: :agree
      }

      assert Widget.form_event(:enter, state) ==
               {:invalid, %{name: "required", agree: "required"}, :name}

      valid = %{state | values: values, focus: :agree}
      assert Widget.form_event(:enter, valid) == {:submit, values}
    end

    test "custom validate fun" do
      fields = [
        %{
          id: :n,
          label: "N",
          type: :input,
          validate: fn v -> if v == "ok", do: :ok, else: {:error, "bad"} end
        }
      ]

      assert Widget.form_validate(fields, %{n: "no"}) == {:error, %{n: "bad"}}
      assert Widget.form_validate(fields, %{n: "ok"}) == {:ok, %{n: "ok"}}
    end

    test "form :select is a radio alias (inline options, no dropdown)" do
      fields = [
        %{
          id: :provider,
          label: "Provider",
          type: :select,
          options: [{:claude, "Claude"}, {:grok, "Grok"}]
        }
      ]

      state = %{
        fields: fields,
        values: %{provider: :claude},
        errors: %{},
        focus: :provider
      }

      snapshot = text(Widget.form(state), 40, 8)
      assert snapshot =~ "(•) Claude"
      assert snapshot =~ "( ) Grok"
      refute snapshot =~ "▼"

      assert Widget.form_event(:down, state) == {:change, :provider, :grok}
    end
  end

  describe "file_picker/2 and file_picker_event/2" do
    @entries [
      %{name: "lib", type: :dir},
      %{name: "mix.exs", type: :file},
      {"README.md", :file},
      %{name: "src", type: :dir},
      "notes.txt"
    ]

    test "distinguishes dirs and files and filters extensions" do
      snapshot = text(Widget.file_picker(@entries, selected: 0, cwd: "/proj"), 40, 10)
      assert snapshot =~ "/proj"
      assert snapshot =~ "lib/"
      assert snapshot =~ "mix.exs"

      filtered =
        text(Widget.file_picker(@entries, extensions: [".exs", ".md"]), 40, 10)

      assert filtered =~ "lib/"
      assert filtered =~ "mix.exs"
      assert filtered =~ "README.md"
      refute filtered =~ "notes.txt"
    end

    test "navigates, enters dirs, selects files, and goes up" do
      state = %{entries: @entries, selected: 0}

      assert Widget.file_picker_event(:down, state) == {:move, 1}
      assert Widget.file_picker_event(:enter, state) == {:enter_dir, %{name: "lib", type: :dir}}

      file_state = %{state | selected: 1}

      assert Widget.file_picker_event(:enter, file_state) ==
               {:select, %{name: "mix.exs", type: :file}}

      assert Widget.file_picker_event(:left, state) == :up_dir
      assert Widget.file_picker_event(:esc, state) == :cancel
    end

    test "extension filter applies in events without touching the filesystem" do
      state = %{entries: @entries, selected: 0, extensions: [".exs"]}
      # dirs + mix.exs only → index 0 is lib, index 1 is mix.exs
      assert Widget.file_picker_event(:down, state) == {:move, 1}

      assert Widget.file_picker_event(:enter, %{state | selected: 1}) ==
               {:select, %{name: "mix.exs", type: :file}}
    end
  end
end
