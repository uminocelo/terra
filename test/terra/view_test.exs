defmodule Terra.ViewTest do
  use ExUnit.Case, async: true

  alias Terra.View
  alias Terra.Width

  describe "measure/1" do
    test "text uses the widest line and the line count" do
      assert View.measure(View.text("hello")) == {5, 1}
      assert View.measure(View.text("a\nbc")) == {2, 2}
      assert View.measure(View.text("")) == {0, 1}
      assert View.measure(View.text("hi", fg: :green, bold: true)) == {2, 1}
    end

    test "text width counts cells, not codepoints" do
      assert View.measure(View.text("日本")) == {4, 1}
      assert Width.string("日本") == 4
      assert Width.string("e\u0301") == 1
    end

    test "vstack and hstack sum their children" do
      assert View.measure(View.vstack([View.text("ab"), View.text("c")])) == {2, 2}
      assert View.measure(View.vstack([View.text("ab"), View.text("c")], gap: 1)) == {2, 3}
      assert View.measure(View.hstack([View.text("ab"), View.text("c")])) == {3, 1}
      assert View.measure(View.hstack([View.text("ab"), View.text("c")], gap: 1)) == {4, 1}
    end

    test "box adds border and padding" do
      assert View.measure(View.box(View.text("hi"))) == {4, 3}
      assert View.measure(View.box(View.text("hi"), border: false)) == {2, 1}
      assert View.measure(View.box(View.text("hi"), padding: 1)) == {6, 5}
      assert View.measure(View.box(View.text("hi"), padding: [top: 1, left: 2])) == {6, 4}
    end

    test "fixed sizes override the natural size" do
      assert View.measure(View.vstack([View.text("ab")], width: 10, height: 4)) == {10, 4}
      assert View.measure(View.box(View.text("ab"), width: 8, height: 5)) == {8, 5}
    end
  end

  describe "place/3" do
    test "text places graphemes left to right" do
      placements = View.place(View.text("ab"), {0, 0}, {5, 1})
      assert placements == [{0, 0, "a", []}, {0, 1, "b", []}]
    end

    test "text places later lines on later rows" do
      placements = View.place(View.text("a\nb"), {2, 3}, {5, 2})
      assert placements == [{2, 3, "a", []}, {3, 3, "b", []}]
    end

    test "content wider or taller than the area is clipped, not wrapped or crashed" do
      assert View.place(View.text("abcdef"), {0, 0}, {3, 1}) == [
               {0, 0, "a", []},
               {0, 1, "b", []},
               {0, 2, "c", []}
             ]

      assert View.place(View.text("a\nb\nc"), {0, 0}, {1, 2}) == [
               {0, 0, "a", []},
               {1, 0, "b", []}
             ]
    end

    test "wide graphemes advance two columns" do
      placements = View.place(View.text("日本"), {0, 0}, {10, 1})
      assert placements == [{0, 0, "日", []}, {0, 2, "本", []}]
    end

    test "a wide grapheme that would straddle the edge is dropped" do
      placements = View.place(View.text("a日"), {0, 0}, {2, 1})
      assert placements == [{0, 0, "a", []}]
    end

    test "vstack align centers children horizontally" do
      view = View.vstack([View.text("a"), View.text("abc")], align: :center)
      placements = View.place(view, {0, 0}, {5, 2})

      assert {0, 2, "a", []} in placements
      assert {1, 1, "a", []} in placements
    end

    test "vstack gap and right alignment" do
      view = View.vstack([View.text("a"), View.text("b")], gap: 1, align: :right)
      placements = View.place(view, {0, 0}, {4, 4})
      assert {0, 3, "a", []} in placements
      assert {2, 3, "b", []} in placements
    end

    test "hstack align places children vertically" do
      view =
        View.hstack([View.text("a"), View.vstack([View.text("a"), View.text("b")])],
          align: :bottom
        )

      placements = View.place(view, {0, 0}, {4, 3})

      assert {2, 0, "a", []} in placements
      assert {1, 1, "a", []} in placements
      assert {2, 1, "b", []} in placements
    end

    test "box draws a border, then padding, then content" do
      placements = View.place(View.box(View.text("hi"), padding: 1), {0, 0}, {6, 5})

      assert {0, 0, "┌", [fg: :border]} in placements
      assert {0, 5, "┐", [fg: :border]} in placements
      assert {4, 0, "└", [fg: :border]} in placements
      assert {4, 5, "┘", [fg: :border]} in placements
      assert {0, 1, "─", [fg: :border]} in placements
      assert {1, 0, "│", [fg: :border]} in placements

      content = Enum.filter(placements, fn {_r, _c, g, _s} -> g == "h" end)
      assert content == [{2, 2, "h", []}]
    end

    test "box align and valign place content inside the inner area" do
      view = View.box(View.text("x"), width: 5, height: 5, align: :center, valign: :center)
      placements = View.place(view, {0, 0}, {5, 5})

      assert {2, 2, "x", []} in placements

      bottom = View.box(View.text("x"), width: 5, height: 5, valign: :bottom, align: :right)
      assert {3, 3, "x", []} in View.place(bottom, {0, 0}, {5, 5})
    end

    test "a box smaller than 2x2 drops the border" do
      placements = View.place(View.box(View.text("x")), {0, 0}, {1, 1})
      refute Enum.any?(placements, fn {_r, _c, g, _s} -> g in ["┌", "─", "│"] end)
    end

    test "nested vstack-in-box-in-hstack is deterministic" do
      view =
        View.hstack([
          View.box(View.vstack([View.text("a"), View.text("b")])),
          View.text("c")
        ])

      first = View.place(view, {0, 0}, {20, 5})
      second = View.place(view, {0, 0}, {20, 5})
      assert first == second

      texts = Enum.filter(first, fn {_r, _c, g, _s} -> g in ["a", "b", "c"] end)
      assert texts == [{1, 1, "a", []}, {2, 1, "b", []}, {0, 3, "c", []}]
    end

    test "placement never escapes the area" do
      view = View.box(View.vstack([View.text("abcdef"), View.text("ghijkl")]))
      placements = View.place(view, {0, 0}, {6, 4})

      assert Enum.all?(placements, fn {row, col, _g, _s} ->
               row >= 0 and row < 4 and col >= 0 and col < 6
             end)
    end
  end

  defp top_row(view, width \\ 8) do
    view
    |> Terra.Renderer.render(width: width, height: 3)
    |> Terra.Renderer.to_text()
    |> String.split("\n")
    |> hd()
  end

  describe "border styles" do
    test "at least two styles render differently" do
      single = top_row(View.box(View.text("x"), border: :single))
      double = top_row(View.box(View.text("x"), border: :double))
      rounded = top_row(View.box(View.text("x"), border: :rounded))
      thick = top_row(View.box(View.text("x"), border: :thick))
      ascii = top_row(View.box(View.text("x"), border: :ascii))

      assert single == "\u250C\u2500\u2500\u2500\u2500\u2500\u2500\u2510"
      assert String.first(double) == "\u2554"
      assert String.first(rounded) == "\u256D"
      assert String.first(thick) == "\u250F"
      assert ascii == "+------+"

      assert Enum.uniq([single, double, rounded, thick, ascii]) |> length() == 5
    end

    test "the default border is single" do
      assert top_row(View.box(View.text("x"))) ==
               top_row(View.box(View.text("x"), border: :single))
    end

    test "border: false draws no border" do
      placements = View.place(View.box(View.text("x"), border: false), {0, 0}, {3, 1})
      assert placements == [{0, 0, "x", []}]
    end

    test "an unknown border style falls back to single" do
      assert top_row(View.box(View.text("x"), border: :nope)) ==
               top_row(View.box(View.text("x"), border: :single))
    end
  end

  describe "box titles" do
    test "a title is drawn into the top border" do
      top = top_row(View.box(View.text("x"), title: "Hi"), 10)

      assert top =~ " Hi "
      assert String.starts_with?(top, "\u250C")
      assert String.ends_with?(top, "\u2510")
    end

    test "a title widens the natural size so it fits" do
      assert View.measure(View.box(View.text("x"), title: "Hello")) == {9, 3}
    end

    test "a title is clipped to the box width" do
      placements = View.place(View.box(View.text("x"), title: "Much too long"), {0, 0}, {6, 3})
      title_cells = Enum.filter(placements, fn {row, _col, _g, _s} -> row == 0 end)

      assert Enum.all?(title_cells, fn {_row, col, _g, _s} -> col >= 0 and col < 6 end)

      text =
        title_cells
        |> Enum.sort_by(&elem(&1, 1))
        |> Enum.map_join(fn {_r, _c, g, _s} -> g end)

      refute text =~ "long"
    end

    test "a title on a borderless box is ignored" do
      placements =
        View.place(View.box(View.text("x"), border: false, title: "Hi"), {0, 0}, {6, 1})

      assert placements == [{0, 0, "x", []}]
      assert View.measure(View.box(View.text("x"), border: false, title: "Hi")) == {1, 1}
    end
  end

  describe "flex grow" do
    test "hstack fixed sidebar width + grow sibling fills remaining columns" do
      view =
        View.hstack([
          View.box(View.text("S"), width: 5, height: 3),
          View.box(View.text("C"), grow: 1)
        ])

      placements = View.place(view, {0, 0}, {12, 3})

      assert {0, 0, "┌", [fg: :border]} in placements
      assert {0, 4, "┐", [fg: :border]} in placements
      assert {0, 5, "┌", [fg: :border]} in placements
      assert {0, 11, "┐", [fg: :border]} in placements
      assert {1, 1, "S", []} in placements
      assert {1, 6, "C", []} in placements
    end

    test "vstack fixed bottom + grow middle fills remaining rows" do
      view =
        View.vstack([
          View.text("tabs"),
          View.box(View.text("chat"), grow: 1),
          View.box(View.text("prompt"), height: 3)
        ])

      placements = View.place(view, {0, 0}, {10, 10})

      # tabs=1, prompt=3, chat natural=3 → leftover 3 → chat assigned 6 rows (1..6)
      assert {0, 0, "t", []} in placements
      assert {1, 0, "┌", [fg: :border]} in placements
      assert {6, 0, "└", [fg: :border]} in placements
      assert {7, 0, "┌", [fg: :border]} in placements
      assert {9, 0, "└", [fg: :border]} in placements
      assert {2, 1, "c", []} in placements
      assert {8, 1, "p", []} in placements
    end

    test "multiple grow weights split leftover proportionally" do
      view =
        View.hstack([
          View.box(View.text("a"), grow: 1, height: 3),
          View.box(View.text("b"), grow: 3, height: 3)
        ])

      placements = View.place(view, {0, 0}, {12, 3})

      # natural each is 3 wide; leftover 6 → +1.5 and +4.5 → +1/+5 after int, remainder to first
      # total_grow=4, leftover=6 → shares floor 6*1/4=1 and 6*3/4=4, remainder 1 → first gets +1 → 2 and 4
      # assigned: 3+2=5 and 3+4=7
      assert {0, 0, "┌", [fg: :border]} in placements
      assert {0, 4, "┐", [fg: :border]} in placements
      assert {0, 5, "┌", [fg: :border]} in placements
      assert {0, 11, "┐", [fg: :border]} in placements
    end

    test ":flex aliases :grow" do
      with_grow =
        View.place(
          View.hstack([View.text("a", width: 2), View.box(View.text("x"), grow: 1, height: 3)]),
          {0, 0},
          {10, 3}
        )

      with_flex =
        View.place(
          View.hstack([View.text("a", width: 2), View.box(View.text("x"), flex: 1, height: 3)]),
          {0, 0},
          {10, 3}
        )

      assert with_grow == with_flex
      assert {0, 9, "┐", [fg: :border]} in with_flex
    end

    test "min widths that exceed available are assigned in order" do
      view =
        View.hstack([
          View.text("aaaaa", min_width: 5),
          View.text("bbbbb", min_width: 5, grow: 1)
        ])

      placements = View.place(view, {0, 0}, {6, 1})

      # mins 5+5 > 6 → first gets 5, second gets the remaining 1
      assert Enum.count(placements, fn {_r, _c, g, _s} -> g == "a" end) == 5
      assert Enum.count(placements, fn {_r, _c, g, _s} -> g == "b" end) == 1
      assert Enum.map(placements, &elem(&1, 1)) |> Enum.sort() == [0, 1, 2, 3, 4, 5]
    end

    test "max_width clamps a grow assignment" do
      view =
        View.hstack([
          View.box(View.text("a"), grow: 1, max_width: 4, height: 3),
          View.text("z")
        ])

      placements = View.place(view, {0, 0}, {20, 3})

      assert {0, 0, "┌", [fg: :border]} in placements
      assert {0, 3, "┐", [fg: :border]} in placements
      assert {0, 4, "z", []} in placements
    end
  end

  describe "styled spans" do
    test "places each span with its own style" do
      view = View.text([{"alice", fg: :accent}, ": hello ", {"code", fg: :green}])
      placements = View.place(view, {0, 0}, {20, 1})

      assert {0, 0, "a", [fg: :accent]} in placements
      assert {0, 5, ":", []} in placements
      assert {0, 13, "c", [fg: :green]} in placements
      assert View.measure(view) == {17, 1}
    end

    test "still accepts a plain binary with style opts" do
      assert View.place(View.text("hi", fg: :green), {0, 0}, {2, 1}) == [
               {0, 0, "h", [fg: :green]},
               {0, 1, "i", [fg: :green]}
             ]
    end

    test "word wrap preserves styles across the break" do
      view = View.text([{"hello ", fg: :red}, {"world", fg: :blue}], wrap: :word)
      placements = View.place(view, {0, 0}, {5, 2})

      assert placements == [
               {0, 0, "h", [fg: :red]},
               {0, 1, "e", [fg: :red]},
               {0, 2, "l", [fg: :red]},
               {0, 3, "l", [fg: :red]},
               {0, 4, "o", [fg: :red]},
               {1, 0, "w", [fg: :blue]},
               {1, 1, "o", [fg: :blue]},
               {1, 2, "r", [fg: :blue]},
               {1, 3, "l", [fg: :blue]},
               {1, 4, "d", [fg: :blue]}
             ]
    end

    test "hard wrap preserves styles mid-span" do
      view = View.text([{"abcdef", fg: :yellow}], wrap: :hard)
      placements = View.place(view, {0, 0}, {3, 2})

      assert placements == [
               {0, 0, "a", [fg: :yellow]},
               {0, 1, "b", [fg: :yellow]},
               {0, 2, "c", [fg: :yellow]},
               {1, 0, "d", [fg: :yellow]},
               {1, 1, "e", [fg: :yellow]},
               {1, 2, "f", [fg: :yellow]}
             ]
    end

    test "outer paint merges under span styles" do
      view = View.text([{"x", fg: :red}, "y"], bold: true)
      placements = View.place(view, {0, 0}, {2, 1})

      assert {0, 0, "x", [bold: true, fg: :red]} in placements
      assert {0, 1, "y", [bold: true]} in placements
    end
  end

  describe "text wrap" do
    test "default clip still clips" do
      assert View.place(View.text("abcdef"), {0, 0}, {3, 1}) == [
               {0, 0, "a", []},
               {0, 1, "b", []},
               {0, 2, "c", []}
             ]
    end

    test "word wrap breaks on spaces where possible" do
      placements = View.place(View.text("hello world", wrap: :word), {0, 0}, {8, 2})

      assert placements == [
               {0, 0, "h", []},
               {0, 1, "e", []},
               {0, 2, "l", []},
               {0, 3, "l", []},
               {0, 4, "o", []},
               {1, 0, "w", []},
               {1, 1, "o", []},
               {1, 2, "r", []},
               {1, 3, "l", []},
               {1, 4, "d", []}
             ]
    end

    test "hard wrap splits at width" do
      placements = View.place(View.text("abcdefgh", wrap: :hard), {0, 0}, {3, 3})

      assert placements == [
               {0, 0, "a", []},
               {0, 1, "b", []},
               {0, 2, "c", []},
               {1, 0, "d", []},
               {1, 1, "e", []},
               {1, 2, "f", []},
               {2, 0, "g", []},
               {2, 1, "h", []}
             ]
    end

    test "ellipsis truncates with a visible marker" do
      placements = View.place(View.text("abcdef", wrap: :ellipsis), {0, 0}, {4, 1})

      assert placements == [
               {0, 0, "a", []},
               {0, 1, "b", []},
               {0, 2, "c", []},
               {0, 3, "…", []}
             ]
    end

    test "measure uses wrapped height when width is fixed" do
      assert View.measure(View.text("hello world", wrap: :word, width: 5)) == {5, 2}
      assert View.measure(View.text("abcdefgh", wrap: :hard, width: 3)) == {3, 3}
    end

    test "grow text with wrap uses the assigned width" do
      view =
        View.hstack([
          View.text("side", width: 4),
          View.text("hello world", wrap: :word, grow: 1)
        ])

      placements = View.place(view, {0, 0}, {10, 2})

      assert {0, 0, "s", []} in placements
      assert {0, 4, "h", []} in placements
      assert {1, 4, "w", []} in placements
    end
  end

  describe "spacer/1" do
    test "measures as 0x0 and defaults to grow 1" do
      assert View.measure(View.spacer()) == {0, 0}
      assert elem(View.spacer(), 1)[:grow] == 1
      assert View.place(View.spacer(), {0, 0}, {4, 2}) == []
    end

    test "pushes a sibling to the bottom of a vstack" do
      view =
        View.vstack([
          View.text("top"),
          View.spacer(),
          View.text("bottom")
        ])

      placements = View.place(view, {0, 0}, {6, 5})

      assert {0, 0, "t", []} in placements
      assert {4, 0, "b", []} in placements
      refute Enum.any?(placements, fn {row, _, _, _} -> row in 1..3 end)
    end

    test "pushes a sibling to the end of an hstack" do
      view =
        View.hstack([
          View.text("L"),
          View.spacer(),
          View.text("R")
        ])

      placements = View.place(view, {0, 0}, {8, 1})

      assert {0, 0, "L", []} in placements
      assert {0, 7, "R", []} in placements
    end
  end

  describe "overlay/3" do
    test "measure equals the base size" do
      base = View.box(View.text("main"), width: 10, height: 4)
      layer = View.text("X")
      assert View.measure(View.overlay(base, layer)) == View.measure(base)
      assert View.measure(View.overlay(base, layer, width: 12, height: 6)) == {12, 6}
    end

    test "layers paint above the base and later placements win" do
      base = View.text("AAAA")
      layer = View.text("BB")
      view = View.overlay(base, {layer, [row: 0, col: 1]})

      placements = View.place(view, {0, 0}, {4, 1})
      snapshot = Terra.Test.render(view, width: 4, height: 1)

      assert {0, 0, "A", []} in placements
      assert {0, 1, "B", []} in placements
      assert {0, 2, "B", []} in placements
      assert {0, 3, "A", []} in placements
      assert snapshot == "ABBA"
    end

    test "accepts a list of layers with absolute offsets" do
      view =
        View.overlay(View.text("........"), [
          {View.text("1"), [row: 0, col: 0]},
          {View.text("2"), [row: 0, col: 7]}
        ])

      assert Terra.Test.render(view, width: 8, height: 1) == "1......2"
    end

    test "layer rect covers the base (opaque fill under boxes)" do
      base =
        View.vstack([View.text("ZZZZZZZZZZ"), View.text("ZZZZZZZZZZ"), View.text("ZZZZZZZZZZ")])

      layer = Terra.Widget.modal("Hi", kind: :confirm, title: "Confirm")
      {lw, lh} = View.measure(layer)
      view = View.overlay(base, {layer, [row: 0, col: 0, width: lw, height: lh]})

      snapshot = Terra.Test.render(view, width: max(lw, 10), height: max(lh, 3))
      # Modal body padding must not show the Z base through empty cells.
      refute snapshot =~ "ZHi"
      refute snapshot =~ "ZZZZZZZZZZ"
      assert snapshot =~ "Hi"
      assert snapshot =~ "Confirm"
    end

    test "row/col on overlay/3 position a bare layer view" do
      view = View.overlay(View.text("AAAA"), View.text("B"), row: 0, col: 2)
      assert Terra.Test.render(view, width: 4, height: 1) == "AABA"
    end

    test "anchor placement opts on overlay/3 position a bare layer" do
      anchor = %{row: 0, col: 0, width: 2, height: 1}
      view = View.overlay(View.text("AAAA"), View.text("B"), anchor: anchor, placement: :end)
      assert Terra.Test.render(view, width: 4, height: 1) == "AABA"
    end

    test "anchored layer via {view, opts} places below the anchor" do
      base = View.vstack([View.text("........"), View.text("........"), View.text("........")])
      layer = View.text("XX")
      anchor = %{row: 0, col: 1, width: 2, height: 1}

      view =
        View.overlay(base, [
          {layer, [anchor: anchor, placement: :below, clamp: true]}
        ])

      assert Terra.Test.render(view, width: 8, height: 3) == "........\n.XX.....\n........"
    end

    test "absolute row/col near the edge clips instead of moving the layer" do
      base =
        View.vstack([View.text("1111"), View.text("2222"), View.text("3333"), View.text("4444")])

      layer = View.vstack([View.text("AAA"), View.text("BBB"), View.text("CCC")])
      view = View.overlay(base, {layer, [row: 2, col: 0]})

      # Pre-US-15 behavior: keep origin, shrink into remaining height (no clamp-move).
      assert Terra.Test.render(view, width: 4, height: 4) == "1111\n2222\nAAA3\nBBB4"
    end

    test "anchored overlay clamps by default when the popup would overflow" do
      base = View.vstack([View.text("........"), View.text("........"), View.text("........")])
      layer = View.vstack([View.text("XX"), View.text("YY")])
      anchor = %{row: 2, col: 6, width: 2, height: 1}

      view =
        View.overlay(base, [
          {layer, [anchor: anchor, placement: :below]}
        ])

      # :below would be row 3; default clamp pins into height 3 → row 1.
      assert Terra.Test.render(view, width: 8, height: 3) == "........\n......XX\n......YY"
    end
  end

  describe "resolve_placement/2" do
    @anchor %{row: 5, col: 10, width: 4, height: 2}
    @size {6, 3}

    test "absolute row/col without anchor" do
      assert View.resolve_placement(@size, row: 2, col: 3, clamp: false) == {2, 3}
      assert View.resolve_placement(@size, []) == {0, 0}

      # Without :anchor, clamp defaults false so absolute origin is preserved.
      assert View.resolve_placement({3, 3},
               row: 2,
               col: 0,
               container_width: 4,
               container_height: 4
             ) == {2, 0}

      assert View.resolve_placement({3, 3},
               row: 2,
               col: 0,
               container_width: 4,
               container_height: 4,
               clamp: true
             ) == {1, 0}
    end

    test "placement relative to anchor" do
      assert View.resolve_placement(@size, anchor: @anchor, placement: :below, clamp: false) ==
               {7, 10}

      assert View.resolve_placement(@size, anchor: @anchor, placement: :above, clamp: false) ==
               {2, 10}

      assert View.resolve_placement(@size, anchor: @anchor, placement: :start, clamp: false) ==
               {5, 4}

      assert View.resolve_placement(@size, anchor: @anchor, placement: :end, clamp: false) ==
               {5, 14}

      # div/2 truncates toward zero, so a 3-row popup on a 2-row anchor stays at row 5.
      assert View.resolve_placement(@size, anchor: @anchor, placement: :center, clamp: false) ==
               {5, 9}
    end

    test "keyword-accessible anchor and default placement :below" do
      anchor = [row: 5, col: 10, width: 4, height: 2]

      assert View.resolve_placement(@size, anchor: anchor, clamp: false) == {7, 10}
    end

    test "offset is applied after placement" do
      assert View.resolve_placement(@size,
               anchor: @anchor,
               placement: :below,
               offset: {1, -2},
               clamp: false
             ) == {8, 8}
    end

    test "clamp pins into the container near the bottom-right edge" do
      assert View.resolve_placement({8, 4},
               anchor: %{row: 18, col: 15, width: 2, height: 1},
               placement: :below,
               container_width: 20,
               container_height: 20,
               clamp: true
             ) == {16, 12}

      # Omitting :clamp still clamps when :anchor is present.
      assert View.resolve_placement({8, 4},
               anchor: %{row: 18, col: 15, width: 2, height: 1},
               placement: :below,
               container_width: 20,
               container_height: 20
             ) == {16, 12}
    end

    test "clamp false still floors at zero" do
      assert View.resolve_placement({4, 3},
               anchor: %{row: 1, col: 1, width: 2, height: 1},
               placement: :above,
               clamp: false
             ) == {0, 1}
    end
  end
end
