defmodule Terra.KeyHelpTest do
  use ExUnit.Case, async: true

  alias Terra.{Key, Renderer, Widget}

  defp text(view, width, height) do
    view |> Renderer.render(width: width, height: height) |> Renderer.to_text()
  end

  defp bindings do
    Key.bind([
      {:quit, [{:char, "q"}, :esc], "Quit"},
      {:help, [{:char, "?"}], "Toggle help"},
      {:palette, [{:ctrl, :k}, {:char, ":"}], "Command palette"}
    ])
  end

  describe "Key.bind/1 and match/2" do
    test "normalizes tuples into binding maps" do
      assert [%{id: :quit, keys: [{:char, "q"}, :esc], help: "Quit"} | _] = bindings()
    end

    test "match returns the binding id for any listed key" do
      assert Key.match(bindings(), {:char, "q"}) == {:ok, :quit}
      assert Key.match(bindings(), :esc) == {:ok, :quit}
      assert Key.match(bindings(), {:ctrl, :k}) == {:ok, :palette}
      assert Key.match(bindings(), {:char, ":"}) == {:ok, :palette}
      assert Key.match(bindings(), {:char, "x"}) == :unbound
    end

    test "format_keys joins alternatives" do
      assert Key.format_keys([{:char, "q"}, :esc]) == "q/esc"
      assert Key.format_key({:ctrl, :k}) == "ctrl+k"
    end
  end

  describe "help widgets" do
    test "help_short renders key hints on one row" do
      snapshot = text(Widget.help_short(bindings()), 72, 1)

      assert snapshot =~ "q/esc Quit"
      assert snapshot =~ "? Toggle help"
      assert snapshot =~ "ctrl+k/: Command palette"
    end

    test "help_full renders aligned key and description rows" do
      snapshot = text(Widget.help_full(bindings(), title: "Keys"), 40, 6)

      assert snapshot =~ "Keys"
      assert snapshot =~ "q/esc"
      assert snapshot =~ "Quit"
      assert snapshot =~ "Command palette"
    end

    test "short and full help come from the same binding list" do
      assert length(Key.help_short(bindings())) == length(Key.help_full(bindings()))
      assert Key.help_short(bindings()) == Key.help_full(bindings())
    end
  end
end
