defmodule Terra.WidgetTest.ListApp do
  @moduledoc false
  use Terra

  alias Terra.Widget

  @items ["One", "Two", "Three"]

  def init(_opts), do: %{index: 0, chosen: nil}

  def update({:move, index}, state), do: %{state | index: index}
  def update({:chosen, index}, state), do: %{state | chosen: index}
  def update(:cancel, state), do: {:quit, state}
  def update(_msg, state), do: state

  def event_to_msg(event, state), do: Widget.list_event(event, state.index, length(@items))

  def view(state) do
    box(Widget.list(@items, selected: state.index), title: "Pick")
  end
end

defmodule Terra.WidgetTest.InputApp do
  @moduledoc false
  use Terra

  alias Terra.Widget

  def init(_opts), do: %{value: "", cursor: 0, submitted: nil}

  def update({:edit, value, cursor}, state), do: %{state | value: value, cursor: cursor}
  def update({:submit, value}, state), do: %{state | submitted: value}
  def update(:cancel, state), do: {:quit, state}
  def update(_msg, state), do: state

  def event_to_msg(event, state), do: Widget.input_event(event, state.value, state.cursor)

  def view(state) do
    box(hstack([text("> "), Widget.input(state.value, cursor: state.cursor)]))
  end
end

defmodule Terra.WidgetTest do
  use ExUnit.Case, async: true

  alias Terra.Widget
  alias Terra.{Renderer, View}

  defp text(view, width \\ 24, height \\ 4) do
    view |> Renderer.render(width: width, height: height) |> Renderer.to_text()
  end

  describe "list/2" do
    test "marks and highlights the selected row" do
      snapshot = text(Widget.list(["One", "Two", "Three"], selected: 1))

      assert snapshot == "  One\n\u203A Two\n  Three"
    end

    test "the window scrolls so the selection stays visible at a fixed height" do
      view = View.box(Widget.list(["a", "b", "c", "d"], selected: 3, height: 2))
      snapshot = text(view, 8, 4)

      assert snapshot == """
             \u250C──────\u2510
             │  c   │
             │\u203A d   │
             \u2514──────\u2518\
             """

      refute snapshot =~ "a"
      refute snapshot =~ "b"
    end

    test "a fixed height keeps the top rows when the selection is near the start" do
      snapshot = text(Widget.list(["a", "b", "c", "d"], selected: 0, height: 2), 8, 2)
      assert snapshot == "\u203A a\n  b"
    end

    test "an unfocused list underlines instead of reversing" do
      placements =
        View.place(Widget.list(["a", "b"], selected: 0, focused: false), {0, 0}, {8, 2})

      assert Enum.any?(placements, fn {_r, _c, g, s} -> g == "a" and s == [underline: true] end)
      refute Enum.any?(placements, fn {_r, _c, _g, s} -> s == [reverse: true] end)
    end
  end

  describe "list_event/3" do
    test "moves with arrows and j/k, wrapping at both ends" do
      assert Widget.list_event(:down, 0, 3) == {:move, 1}
      assert Widget.list_event(:up, 0, 3) == {:move, 2}
      assert Widget.list_event({:char, "j"}, 2, 3) == {:move, 0}
      assert Widget.list_event({:char, "k"}, 2, 3) == {:move, 1}
      assert Widget.move_index(0, 0, :down) == 0
    end

    test "emits chosen and cancel as data" do
      assert Widget.list_event(:enter, 2, 3) == {:chosen, 2}
      assert Widget.list_event(:esc, 0, 3) == :cancel
      assert Widget.list_event(:tab, 0, 3) == :ignore
    end
  end

  describe "progress/2" do
    test "a 0..1 value fills proportionally" do
      assert text(Widget.progress(0.5, width: 10), 10, 1) == "█████░░░░░"
      assert text(Widget.progress(0.0, width: 10), 10, 1) == "░░░░░░░░░░"
      assert text(Widget.progress(1.0, width: 10), 10, 1) == "██████████"
    end

    test "a 0..100 range needs :max" do
      assert text(Widget.progress(25, max: 100, width: 8), 8, 1) == "██░░░░░░"
      assert Widget.progress_percent(25, max: 100) == 25
      assert Widget.progress_percent(0.42) == 42
    end

    test "out-of-range values are clamped" do
      assert text(Widget.progress(-1, width: 4), 4, 1) == "░░░░"
      assert text(Widget.progress(2, width: 4), 4, 1) == "████"
      assert Widget.progress_percent(5, max: 0) == 0
    end
  end

  describe "spinner/2" do
    test "advances a frame per tick and wraps" do
      assert Widget.spinner_frame(0) == "|"
      assert Widget.spinner_frame(1) == "/"
      assert Widget.spinner_frame(2) == "-"
      assert Widget.spinner_frame(3) == "\\"
      assert Widget.spinner_frame(4) == "|"

      assert text(Widget.spinner(1), 2, 1) == "/"
    end

    test "accepts custom frames" do
      assert Widget.spinner_frame(1, frames: ["a", "b"]) == "b"
      assert Widget.spinner_frame(3, frames: ["a", "b"]) == "b"
    end
  end

  describe "input/2" do
    test "renders the value with a cursor cell at the position" do
      placements = View.place(Widget.input("ab", cursor: 1), {0, 0}, {4, 1})

      assert Enum.any?(placements, fn {_r, _c, g, s} -> g == "b" and s == [reverse: true] end)
      assert text(Widget.input("ab", cursor: 1), 4, 1) == "ab"
    end

    test "shows the placeholder when empty and unfocused shows plain text" do
      assert text(Widget.input("", placeholder: "type"), 8, 1) == "type"
      assert text(Widget.input("hi", focused: false), 4, 1) == "hi"
    end

    test "the default cursor is at the end" do
      assert Widget.cursor("abc") == 3
      assert Widget.cursor("abc", cursor: 1) == 1

      placements = View.place(Widget.input("abc"), {0, 0}, {6, 1})
      refute Enum.any?(placements, fn {_r, _c, g, s} -> g == "c" and s == [reverse: true] end)
    end
  end

  describe "input_event/3" do
    test "inserts, deletes and moves the cursor" do
      assert Widget.input_event({:char, "a"}, "", 0) == {:edit, "a", 1}
      assert Widget.input_event({:char, "b"}, "a", 1) == {:edit, "ab", 2}
      assert Widget.input_event(:backspace, "ab", 2) == {:edit, "a", 1}
      assert Widget.input_event(:backspace, "ab", 0) == {:edit, "ab", 0}
      assert Widget.input_event(:left, "ab", 2) == {:edit, "ab", 1}
      assert Widget.input_event(:right, "ab", 0) == {:edit, "ab", 1}
      assert Widget.input_event(:left, "ab", 0) == {:edit, "ab", 0}
      assert Widget.input_event(:right, "ab", 2) == {:edit, "ab", 2}
    end

    test "submits on enter and cancels on escape" do
      assert Widget.input_event(:enter, "hi", 2) == {:submit, "hi"}
      assert Widget.input_event(:esc, "hi", 2) == :cancel
      assert Widget.input_event(:up, "hi", 2) == :ignore
    end

    test "editing helpers work on graphemes, not bytes" do
      assert Widget.insert("", 0, "\u65E5") == {"\u65E5", 1}
      assert Widget.backspace("\u65E5", 1) == {"", 0}
      assert Widget.insert("a\u65E5", 2, "b") == {"a\u65E5b", 3}
    end
  end

  describe "viewport/2" do
    test "shows a window of lines at the given offset" do
      content = Enum.join(Enum.map(1..6, &"L#{&1}"), "\n")
      snapshot = text(Widget.viewport(content, offset: 2, height: 2, stick_bottom: false), 4, 2)

      assert snapshot == "L3\nL4"
    end

    test "stick_bottom snaps to the last page" do
      content = Enum.join(Enum.map(1..5, &"L#{&1}"), "\n")
      snapshot = text(Widget.viewport(content, offset: 0, height: 2, stick_bottom: true), 4, 2)

      assert snapshot == "L4\nL5"
    end

    test "accepts a list of lines and clamps offset" do
      snapshot =
        text(Widget.viewport(["a", "b", "c"], offset: 99, height: 2, stick_bottom: false), 4, 2)

      assert snapshot == "b\nc"
    end
  end

  describe "viewport_event/3 and viewport_follow/2" do
    test "up and down change offset and clear stick when leaving the bottom" do
      meta = [height: 2, line_count: 5, stick_bottom: true]

      assert Widget.viewport_event(:up, 3, meta) == {:scroll, 2, false}
      assert Widget.viewport_event(:down, 2, meta) == {:scroll, 3, true}
      assert Widget.viewport_event(:page_up, 3, meta) == {:scroll, 1, false}
      assert Widget.viewport_event(:page_down, 0, meta) == {:scroll, 2, false}
      assert Widget.viewport_event(:page_down, 2, meta) == {:scroll, 3, true}
      assert Widget.viewport_event(:left, 1, meta) == :ignore

      assert Widget.viewport_event({:mouse, :wheel, :up, 0, 0}, 3, meta) ==
               {:scroll, 2, false}

      assert Widget.viewport_event({:mouse, :wheel, :down, 1, 2}, 2, meta) ==
               {:scroll, 3, true}
    end

    test "manual scroll disables stick until follow returns to bottom" do
      content = "a\nb\nc\nd\ne"
      meta = %{offset: 3, stick_bottom: true, height: 2}

      assert {:scroll, 2, false} = Widget.viewport_event(:up, 3, Map.put(meta, :line_count, 5))

      assert Widget.viewport_follow(content, %{offset: 2, stick_bottom: false, height: 2}) ==
               {2, false}

      grown = content <> "\nf\ng"

      assert Widget.viewport_follow(grown, %{offset: 2, stick_bottom: false, height: 2}) ==
               {2, false}

      assert Widget.viewport_follow(grown, %{offset: 2, stick_bottom: true, height: 2}) ==
               {5, true}

      assert {:scroll, 5, true} =
               Widget.viewport_event(:down, 4, height: 2, line_count: 7)
    end

    test "follow clamps when content shrinks" do
      assert Widget.viewport_follow("only", %{offset: 4, stick_bottom: false, height: 2}) ==
               {0, true}
    end
  end

  describe "textarea/2 and textarea_event/3" do
    test "paste inserts text and shift/alt enter insert a newline" do
      assert Widget.textarea_event({:paste, "hi\r\nthere"}, "", 0) ==
               {:edit, "hi\nthere", 8}

      assert Widget.textarea_event({:shift, :enter}, "ab", 1) == {:edit, "a\nb", 2}
      assert Widget.textarea_event({:alt, :enter}, "ab", 2) == {:edit, "ab\n", 3}
      assert Widget.textarea_event(:enter, "ab", 2) == {:submit, "ab"}
      assert Widget.textarea_event(:esc, "ab", 2) == :cancel
    end

    test "arrows home end and delete edit across lines" do
      assert Widget.textarea_event(:down, "ab\ncd", 1) == {:edit, "ab\ncd", 4}
      assert Widget.textarea_event(:up, "ab\ncd", 4) == {:edit, "ab\ncd", 1}
      assert Widget.textarea_event(:home, "ab\ncd", 4) == {:edit, "ab\ncd", 3}
      assert Widget.textarea_event(:end, "ab\ncd", 3) == {:edit, "ab\ncd", 5}
      assert Widget.textarea_event(:delete, "ab\ncd", 1) == {:edit, "a\ncd", 1}
      assert Widget.textarea_event({:char, "x"}, "a", 1) == {:edit, "ax", 2}
    end

    test "renders multiple lines with a cursor cell" do
      placements = View.place(Widget.textarea("ab\nc", cursor: 1, max_height: 3), {0, 0}, {6, 3})

      assert Enum.any?(placements, fn {_r, _c, g, s} -> g == "b" and s == [reverse: true] end)
      assert Enum.any?(placements, fn {_r, _c, g, _s} -> g == "c" end)
    end
  end

  describe "password/2 and password_event/3" do
    test "masks graphemes in the render and keeps the real value in edits" do
      snapshot = text(Widget.password("secret", cursor: 2), 8, 1)
      assert snapshot == "******"
      refute snapshot =~ "secret"
      refute snapshot =~ "e"

      placements = View.place(Widget.password("ab", cursor: 1), {0, 0}, {4, 1})
      assert Enum.any?(placements, fn {_r, _c, g, s} -> g == "*" and s == [reverse: true] end)
      refute Enum.any?(placements, fn {_r, _c, g, _s} -> g in ["a", "b"] end)

      assert Widget.password_event({:char, "x"}, "ab", 2) == {:edit, "abx", 3}
      assert Widget.password_event(:enter, "ab", 2) == {:submit, "ab"}
      assert Widget.password_event({:paste, "yz"}, "a", 1) == {:edit, "ayz", 3}
    end
  end

  describe "widgets in a headless app" do
    test "list moves with key sequences and reports the choice" do
      machine = Terra.Test.start(Terra.WidgetTest.ListApp, width: 12, height: 5)

      Terra.Test.send_keys(machine, "jj")
      assert Terra.Test.state(machine).index == 2
      assert Terra.Test.render(machine) =~ "\u203A Three"

      Terra.Test.send_keys(machine, [:up])
      assert Terra.Test.state(machine).index == 1

      Terra.Test.send_keys(machine, [:enter])
      assert Terra.Test.state(machine).chosen == 1

      Terra.Test.stop(machine)
    end

    test "a list cancel quits the app" do
      machine = Terra.Test.start(Terra.WidgetTest.ListApp, width: 12, height: 5)
      ref = Process.monitor(machine)

      Terra.Test.send_keys(machine, [:esc])
      assert_receive {:DOWN, ^ref, :process, ^machine, :normal}
    end

    test "the input widget edits with key sequences and submits on enter" do
      machine = Terra.Test.start(Terra.WidgetTest.InputApp, width: 20, height: 3)

      Terra.Test.send_keys(machine, "hi")
      assert Terra.Test.state(machine).value == "hi"
      assert Terra.Test.state(machine).cursor == 2

      Terra.Test.send_keys(machine, [:backspace])
      assert Terra.Test.state(machine).value == "h"

      Terra.Test.send_keys(machine, [:left])
      assert Terra.Test.state(machine).cursor == 0

      Terra.Test.send_keys(machine, "X")
      assert Terra.Test.state(machine).value == "Xh"

      Terra.Test.send_keys(machine, [:enter])
      assert Terra.Test.state(machine).submitted == "Xh"

      Terra.Test.stop(machine)
    end

    test "an input cancel quits the app" do
      machine = Terra.Test.start(Terra.WidgetTest.InputApp, width: 20, height: 3)
      ref = Process.monitor(machine)

      Terra.Test.send_keys(machine, [:esc])
      assert_receive {:DOWN, ^ref, :process, ^machine, :normal}
    end
  end

  describe "tabs/2 and tabs_event/3" do
    test "highlights the selected tab" do
      placements = View.place(Widget.tabs(["One", "Two"], selected: 1), {0, 0}, {20, 1})

      assert Enum.any?(placements, fn {_r, _c, g, s} -> g == "T" and s == [reverse: true] end)
      refute Enum.any?(placements, fn {_r, _c, g, s} -> g == "O" and s == [reverse: true] end)
      assert text(Widget.tabs([{:a, "One"}, {:b, "Two"}], selected: 0), 20, 1) =~ "One"
    end

    test "cycles selection and reports chosen" do
      assert Widget.tabs_event(:right, 0, 3) == {:select, 1}
      assert Widget.tabs_event(:left, 0, 3) == {:select, 2}
      assert Widget.tabs_event(:tab, 2, 3) == {:select, 0}
      assert Widget.tabs_event({:ctrl, :tab}, 0, 3) == {:select, 2}
      assert Widget.tabs_event(:enter, 1, 3) == {:chosen, 1}
      assert Widget.tabs_event(:up, 1, 3) == :ignore
      assert Widget.tabs_event(:right, 0, 0) == :ignore
    end
  end

  describe "status_bar/2 and footer/2" do
    test "joins segments and supports left/right clusters" do
      assert text(Widget.status_bar(["ready", "q quit"]), 20, 1) == "ready │ q quit"

      snapshot =
        text(Widget.status_bar([{:left, ["L"]}, {:right, ["R"]}], width: 10), 10, 1)

      assert String.starts_with?(snapshot, "L")
      assert String.ends_with?(snapshot, "R")
      assert text(Widget.footer(["hint"]), 10, 1) == "hint"

      # Reversed cluster order and non-list cluster items.
      assert text(
               Widget.status_bar([{:right, "R"}, {:left, "L"}], width: 10),
               10,
               1
             ) == "L        R"
    end
  end

  describe "modal/2 and modal_event/2" do
    test "confirm renders and maps keys" do
      snapshot = text(Widget.modal("Delete?", kind: :confirm), 40, 8)

      assert snapshot =~ "Confirm"
      assert snapshot =~ "Delete?"
      assert snapshot =~ "y/enter"

      assert Widget.modal_event(:enter, %{kind: :confirm}) == :confirm
      assert Widget.modal_event({:char, "y"}, %{kind: :confirm}) == :confirm
      assert Widget.modal_event({:char, "n"}, %{kind: :confirm}) == :cancel
      assert Widget.modal_event(:esc, %{kind: :confirm}) == :cancel
      assert Widget.modal_event(:left, %{kind: :confirm}) == :ignore
    end

    test "prompt edits through input helpers" do
      snapshot =
        text(Widget.modal("Name:", kind: :prompt, value: "ab", cursor: 1), 40, 8)

      assert snapshot =~ "Prompt"
      assert snapshot =~ "Name:"
      assert snapshot =~ "ab"

      state = %{kind: :prompt, value: "ab", cursor: 2}
      assert Widget.modal_event({:char, "c"}, state) == {:edit, "abc", 3}
      assert Widget.modal_event(:enter, state) == {:submit, "ab"}
      assert Widget.modal_event(:esc, state) == :cancel
    end

    test "error dismisses on enter or esc" do
      snapshot = text(Widget.modal("Boom", kind: :error), 40, 8)

      assert snapshot =~ "Error"
      assert snapshot =~ "Boom"
      assert snapshot =~ "dismiss"

      assert Widget.modal_event(:enter, %{kind: :error}) == :dismiss
      assert Widget.modal_event(:esc, %{kind: :error}) == :dismiss
      assert Widget.modal_event({:char, "x"}, %{kind: :error}) == :ignore
    end
  end

  describe "popup/2 and popup_event/2" do
    test "panel renders title and bordered body" do
      snapshot = text(Widget.popup("Hi there", kind: :panel, title: "Info"), 40, 8)

      assert snapshot =~ "Info"
      assert snapshot =~ "Hi there"
    end

    test "menu highlights cursor and supports {id, label} items" do
      items = [{:copy, "Copy"}, {:paste, "Paste"}, {:quit, "Quit"}]
      snapshot = text(Widget.popup(items, kind: :menu, cursor: 1, title: "Actions"), 40, 10)

      assert snapshot =~ "Actions"
      assert snapshot =~ "Copy"
      assert snapshot =~ "Paste"
      assert snapshot =~ "Quit"
    end

    test "empty menu shows documented empty state" do
      snapshot = text(Widget.popup([], kind: :menu, title: "Empty"), 30, 6)

      assert snapshot =~ "(empty)"
    end

    test "panel events dismiss on esc or enter" do
      assert Widget.popup_event(:esc, %{kind: :panel}) == :dismiss
      assert Widget.popup_event(:enter, %{kind: :panel}) == :dismiss
      assert Widget.popup_event(:up, %{kind: :panel}) == :ignore
    end

    test "menu events move cursor with clamp, select id, and dismiss" do
      items = [{:a, "A"}, {:b, "B"}, {:c, "C"}]
      state = %{kind: :menu, items: items, cursor: 1}

      assert Widget.popup_event(:up, state) == {:cursor, 0}
      assert Widget.popup_event(:down, state) == {:cursor, 2}
      assert Widget.popup_event({:char, "k"}, %{state | cursor: 0}) == {:cursor, 0}
      assert Widget.popup_event({:char, "j"}, %{state | cursor: 2}) == {:cursor, 2}
      assert Widget.popup_event(:enter, state) == {:select, :b}
      assert Widget.popup_event(:esc, state) == :dismiss
      assert Widget.popup_event(:left, state) == :ignore
    end

    test "outside click dismisses when rect is provided" do
      state = %{kind: :panel, rect: {2, 2, 10, 5}}

      assert Widget.popup_event({:mouse, :click, :left, 0, 0}, state) == :dismiss
      assert Widget.popup_event({:mouse, :click, :left, 3, 4}, state) == :ignore
      assert Widget.popup_event({:mouse, :click, :left, 10, 2}, state) == :dismiss
    end
  end
end
