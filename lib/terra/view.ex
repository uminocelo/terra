defmodule Terra.View do
  @moduledoc """
  Layout primitives: plain data, measured and placed with no terminal involved.

  A view is a tagged tuple. Building one touches nothing: `text/2`, `vstack/2`,
  `hstack/2`, `box/2`, `spacer/1` and `overlay/3` just assemble data. `measure/1`
  returns the natural size in cells, and `place/3` turns a view into a flat list of
  placements for a renderer:

      {row, col, grapheme, style}

  Rows and columns are 0-based, so a renderer only has to offset them by one for
  ANSI. Placement clips to the available area by default (`wrap: :clip`). Text can
  opt into wrapping or ellipsis truncation; anything that still does not fit is
  dropped, never crashed on.

  ## Primitives

      text("hi", fg: :green)
      text(long, wrap: :word)
      text([{"alice", fg: :accent}, ": hello ", {"code", fg: :green}])
      vstack([a, b], gap: 1)
      hstack([left, right], align: :center)
      box(content, padding: 1, align: :center)
      box(chat, grow: 1, min_width: 20)
      spacer()
      overlay(main, modal_layer)
      overlay(main, [{toast, row: 0, col: 2}])

  Options:

  | Option | Primitives | Meaning |
  | --- | --- | --- |
  | `:width`, `:height` | all | fixed size, overriding the natural one |
  | `:grow`, `:flex` | stack children | weight for leftover main-axis space (default 0); `:flex` aliases `:grow` |
  | `:min_width`, `:max_width` | stack children | clamp assigned width |
  | `:min_height`, `:max_height` | stack children | clamp assigned height |
  | `:wrap` | `text` | `:clip` (default), `:word`, `:hard`, or `:ellipsis` |
  | `:gap` | stacks | blank cells between children (default 0) |
  | `:align` | `vstack`, `box` | horizontal: `:left`, `:center`, `:right` |
  | `:align` | `hstack` | vertical: `:top`, `:center`, `:bottom` |
  | `:valign` | `box` | vertical placement of content: `:top`, `:center`, `:bottom` |
  | `:padding` | `box` | integer or `[top:, right:, bottom:, left:]`, default 0 |
  | `:border` | `box` | `:single` (default), `:double`, `:rounded`, `:thick`, `:ascii`, or `false` |
  | `:title` | `box` | a label placed on the top border |
  | `:row`, `:col` | overlay layers | 0-based offset of a layer inside the overlay box |
  | `:anchor`, `:placement`, `:offset`, `:clamp` | overlay layers | anchored placement via `resolve_placement/2` |

  `box/1` accepts one view or a list; a list is stacked vertically, so
  `box([a, b])` is `box(vstack([a, b]))`. A `:title` is drawn into the top border
  and widens the natural size when it would not otherwise fit. Borders are dropped
  when the box is smaller than 2x2 cells.

  A box is placed in the area it is given, so an unsized root `box` fills the
  whole screen. Give it `:width`/`:height` when you want it compact.

  Stack children with `:grow` (or `:flex`) share leftover main-axis space after
  natural/fixed sizes and gaps. `hstack` distributes columns; `vstack` distributes
  rows. Weights are proportional. Min/max clamp the assigned size; when mins exceed
  the available space, mins are assigned in order and later children may get 0.

  `spacer/1` is a zero-size grow child (`grow: 1` by default). In a `vstack` it
  takes leftover height; in an `hstack` leftover width. Placement paints nothing.

  `overlay/3` paints `base` first, then each layer on top. Later placements win in
  the renderer, so layers cover the base. `measure/1` uses the base size only.
  Each layer may set `:row`/`:col` (and optional `:width`/`:height`) for absolute
  placement, or `:anchor` / `:placement` / `:offset` / `:clamp` for anchored
  placement resolved by `resolve_placement/2`.
  """

  alias Terra.Width

  @borders %{
    single: {"\u250C", "\u2510", "\u2514", "\u2518", "\u2500", "\u2502"},
    double: {"\u2554", "\u2557", "\u255A", "\u255D", "\u2550", "\u2551"},
    rounded: {"\u256D", "\u256E", "\u2570", "\u256F", "\u2500", "\u2502"},
    thick: {"\u250F", "\u2513", "\u2517", "\u251B", "\u2501", "\u2503"},
    ascii: {"+", "+", "+", "+", "-", "|"}
  }

  @layout_keys [
    :width,
    :height,
    :grow,
    :flex,
    :min_width,
    :max_width,
    :min_height,
    :max_height,
    :wrap,
    :gap,
    :align,
    :valign,
    :padding,
    :border,
    :title
  ]

  @ellipsis "…"

  @type style :: keyword
  @type text_span :: binary | {binary, style}
  @type text_content :: binary | [text_span]
  @type layer :: {t, keyword}
  @type t ::
          {:text, text_content, style}
          | {:vstack, [t], keyword}
          | {:hstack, [t], keyword}
          | {:box, t, keyword}
          | {:spacer, keyword}
          | {:overlay, t, [layer], keyword}
          | {:focus, term, t}

  @type placement :: {non_neg_integer, non_neg_integer, binary, style}

  @doc """
  Plain text, or a list of styled spans on one logical line.

  Span parts are binaries or `{binary, style}` tuples. Layout options such as
  `:wrap` and `:width` belong in the second argument; paint there merges under
  each span's own style.
  """
  @spec text(binary) :: t
  @spec text([text_span]) :: t
  def text(string)

  def text(string) when is_binary(string), do: {:text, string, []}
  def text(parts) when is_list(parts), do: {:text, normalize_spans(parts), []}

  @doc "Text with style/layout opts, or styled spans with layout opts."
  @spec text(binary, style) :: t
  @spec text([text_span], style) :: t
  def text(string, style)

  def text(string, style) when is_binary(string) and is_list(style), do: {:text, string, style}

  def text(parts, opts) when is_list(parts) and is_list(opts),
    do: {:text, normalize_spans(parts), opts}

  @doc "Stacks children top to bottom."
  @spec vstack([t]) :: t
  def vstack(children) when is_list(children), do: {:vstack, children, []}

  @doc "Stacks children top to bottom with options."
  @spec vstack([t], keyword) :: t
  def vstack(children, opts) when is_list(children) and is_list(opts),
    do: {:vstack, children, opts}

  @doc "Lays children left to right."
  @spec hstack([t]) :: t
  def hstack(children) when is_list(children), do: {:hstack, children, []}

  @doc "Lays children left to right with options."
  @spec hstack([t], keyword) :: t
  def hstack(children, opts) when is_list(children) and is_list(opts),
    do: {:hstack, children, opts}

  @doc "A bordered container around one view, or around a vertical stack of views."
  @spec box(t | [t]) :: t
  def box(content), do: box(content, [])

  @doc "A bordered container with options."
  @spec box(t | [t], keyword) :: t
  def box(children, opts) when is_list(children) and is_list(opts),
    do: {:box, vstack(children), opts}

  def box(view, opts) when is_list(opts), do: {:box, view, opts}

  @doc """
  A flexible empty child that absorbs leftover main-axis space.

  Natural size is `0×0` (unless `:width`/`:height` override). Defaults to
  `grow: 1`. Placement paints nothing.
  """
  @spec spacer() :: t
  @spec spacer(keyword) :: t
  def spacer(opts \\ [])

  def spacer(opts) when is_list(opts), do: {:spacer, Keyword.put_new(opts, :grow, 1)}

  @layer_placement_keys [:row, :col, :anchor, :placement, :offset, :clamp]

  @doc """
  Stacks layers above a base view. Later layers paint over earlier ones.

  `layer_or_layers` is one view, one `{view, opts}` pair, or a list of either.
  Layer opts: `:row`, `:col` (0-based offsets from the overlay origin), optional
  `:width`/`:height` for the layer place box (default: natural size, clamped to
  the remaining overlay area), and anchored placement via `:anchor`,
  `:placement`, `:offset`, and `:clamp` (see `resolve_placement/2`).

  `measure/1` equals `measure(base)`; layers do not expand the natural size.
  """
  @spec overlay(t, t | layer | [t | layer]) :: t
  def overlay(base, layer_or_layers), do: overlay(base, layer_or_layers, [])

  @doc "An overlay with options on the overlay itself (size, grow, …)."
  @spec overlay(t, t | layer | [t | layer], keyword) :: t
  def overlay(base, {view, layer_opts}, opts)
      when is_tuple(view) and is_list(layer_opts) and is_list(opts) do
    {:overlay, base, [{view, layer_opts}], opts}
  end

  def overlay(base, layers, opts) when is_list(layers) and is_list(opts) do
    {:overlay, base, normalize_layers(layers), opts}
  end

  def overlay(base, layer, opts) when is_tuple(layer) and is_list(opts) do
    # Placement keys on the 3rd arg position the single layer (common footgun).
    # Use `{layer, [width: …, height: …]}` for layer box size; remaining opts size the overlay.
    {layer_opts, overlay_opts} = Keyword.split(opts, @layer_placement_keys)
    {:overlay, base, [{layer, layer_opts}], overlay_opts}
  end

  @doc """
  Resolves a popup/layer origin `{row, col}` from size and placement opts.

  Size is `{popup_w, popup_h}`. Without `:anchor`, uses `:row`/`:col` (default 0)
  like absolute overlay placement. With `:anchor` (`%{row:, col:, width:, height:}`
  or keyword-accessible), `:placement` defaults to `:below`:

  - `:below` — top edge just under the anchor bottom
  - `:above` — bottom edge just above the anchor top
  - `:start` — right edge just left of the anchor
  - `:end` — left edge just right of the anchor
  - `:center` — center the popup over the anchor rect

  Then `:offset` `{drow, dcol}` (default `{0, 0}`) is added. When `:clamp` is
  true (default when `:anchor` is set; otherwise false for absolute `:row`/`:col`
  back-compat), the origin is pinned into
  `[0, max(0, container_w - popup_w)]` × the same for height, using
  `:container_width` / `:container_height`.
  """
  @spec resolve_placement({non_neg_integer, non_neg_integer}, keyword) ::
          {non_neg_integer, non_neg_integer}
  def resolve_placement({popup_w, popup_h}, opts \\ [])
      when is_integer(popup_w) and popup_w >= 0 and is_integer(popup_h) and popup_h >= 0 and
             is_list(opts) do
    {row, col, anchored?} =
      case Keyword.get(opts, :anchor) do
        nil ->
          {Keyword.get(opts, :row, 0), Keyword.get(opts, :col, 0), false}

        anchor ->
          {r, c} =
            placement_origin({popup_w, popup_h}, anchor, Keyword.get(opts, :placement, :below))

          {r, c, true}
      end

    {drow, dcol} = Keyword.get(opts, :offset, {0, 0})
    row = row + drow
    col = col + dcol

    # Absolute :row/:col must keep pre-US-15 clip-at-edge behavior (clamp false).
    # Anchored placement defaults clamp true per the Popup contract.
    if Keyword.get(opts, :clamp, anchored?) do
      container_w = Keyword.get(opts, :container_width)
      container_h = Keyword.get(opts, :container_height)
      {clamp_origin(row, container_h, popup_h), clamp_origin(col, container_w, popup_w)}
    else
      {max(row, 0), max(col, 0)}
    end
  end

  @doc """
  Natural size in `{columns, rows}`.

  Fixed `:width`/`:height` options override the natural size. Text with
  `:wrap` of `:word` or `:hard` and a fixed `:width` reports the wrapped height.
  """
  @spec measure(t) :: {non_neg_integer, non_neg_integer}
  def measure({:text, content, opts}) do
    lines = content |> text_runs(opts) |> styled_display_lines(opts, opts[:width])
    widths = Enum.map(lines, &styled_line_width/1)
    override({Enum.max(widths, fn -> 0 end), length(lines)}, opts)
  end

  def measure({:vstack, children, opts}) do
    {width, height} = stack_size(children, :vertical, opts)
    override({width, height}, opts)
  end

  def measure({:hstack, children, opts}) do
    {width, height} = stack_size(children, :horizontal, opts)
    override({width, height}, opts)
  end

  def measure({:spacer, opts}), do: override({0, 0}, opts)

  def measure({:overlay, base, _layers, opts}) do
    override(measure(base), opts)
  end

  def measure({:focus, _id, child}), do: measure(child)

  def measure({:box, child, opts}) do
    {glyphs, padding} = frame(opts)
    {top, right, bottom, left} = padding
    {cw, ch} = measure(child)
    border = border_width(glyphs)
    width = cw + 2 * border + left + right
    height = ch + 2 * border + top + bottom
    width = if glyphs, do: max(width, title_min_width(opts[:title])), else: width
    override({width, height}, opts)
  end

  @doc """
  Places a view inside the area starting at `{row, col}`, `{width, height}` in size.

  Returns a list of `{row, col, grapheme, style}`. Stack children with `:grow` share
  leftover main-axis space. Text respects `:wrap`. Anything outside the area is
  clipped.
  """
  @spec place(t, {non_neg_integer, non_neg_integer}, {non_neg_integer, non_neg_integer}) ::
          [placement]
  def place(view, {row, col}, {width, height}) do
    do_place(view, row, col, width, height)
  end

  defp do_place({:focus, _id, child}, row, col, width, height),
    do: do_place(child, row, col, width, height)

  defp do_place({:spacer, _opts}, _row, _col, _width, _height), do: []

  defp do_place({:text, content, opts}, row, col, width, height) do
    runs = text_runs(content, opts)
    wrap = Keyword.get(opts, :wrap, :clip)

    case wrap do
      :ellipsis ->
        place_ellipsis_styled(runs, row, col, width, height)

      mode when mode in [:word, :hard] ->
        place_wrapped_styled(runs, row, col, width, height, mode)

      _clip ->
        place_clipped_styled(runs, row, col, width, height)
    end
  end

  defp do_place({:vstack, children, opts}, row, col, width, height),
    do: place_vstack(children, opts, row, col, width, height)

  defp do_place({:hstack, children, opts}, row, col, width, height),
    do: place_hstack(children, opts, row, col, width, height)

  defp do_place({:overlay, base, layers, _opts}, row, col, width, height) do
    base_placements = do_place(base, row, col, width, height)

    layer_placements =
      Enum.flat_map(layers, fn {layer, layer_opts} ->
        place_overlay_layer(layer, layer_opts, row, col, width, height)
      end)

    base_placements ++ layer_placements
  end

  defp do_place({:box, child, opts}, row, col, width, height) do
    {glyphs, {top, right, bottom, left}} = frame(opts)
    border = border_width(glyphs)

    inner_row = row + border + top
    inner_col = col + border + left
    inner_width = max(width - 2 * border - left - right, 0)
    inner_height = max(height - 2 * border - top - bottom, 0)
    {cw, ch} = measure(child)

    content_row = align_y(opts[:valign] || :top, inner_row, inner_height, ch)
    content_col = align_x(opts[:align] || :left, inner_col, inner_width, cw)

    border_placements(glyphs, opts[:title], row, col, width, height) ++
      do_place(child, content_row, content_col, inner_width, inner_height)
  end

  defp place_overlay_layer(layer, layer_opts, row, col, width, height) do
    {natural_w, natural_h} = measure(layer)
    popup_w = non_neg(Keyword.get(layer_opts, :width, natural_w), natural_w)
    popup_h = non_neg(Keyword.get(layer_opts, :height, natural_h), natural_h)

    placement_opts =
      layer_opts
      |> Keyword.put(:container_width, width)
      |> Keyword.put(:container_height, height)

    {layer_row, layer_col} = resolve_placement({popup_w, popup_h}, placement_opts)
    layer_row = non_neg(layer_row, 0)
    layer_col = non_neg(layer_col, 0)

    avail_w = max(width - layer_col, 0)
    avail_h = max(height - layer_row, 0)
    layer_w = popup_w |> min(avail_w) |> max(0)
    layer_h = popup_h |> min(avail_h) |> max(0)

    origin_row = row + layer_row
    origin_col = col + layer_col
    # Fill the layer rect so empty box padding covers the base (opaque overlay).
    fill_rect(origin_row, origin_col, layer_w, layer_h) ++
      do_place(layer, origin_row, origin_col, layer_w, layer_h)
  end

  defp fill_rect(_row, _col, width, _height) when width <= 0, do: []
  defp fill_rect(_row, _col, _width, height) when height <= 0, do: []

  defp fill_rect(row, col, width, height) do
    for r <- 0..(height - 1), c <- 0..(width - 1) do
      {row + r, col + c, " ", []}
    end
  end

  defp place_clipped_styled(runs, row, col, width, height) do
    runs
    |> styled_lines()
    |> Enum.with_index()
    |> Enum.flat_map(fn {line, index} ->
      place_styled_line(line, row + index, col, width)
    end)
    |> Enum.filter(fn {placed_row, _col, _g, _s} -> placed_row < row + height end)
  end

  defp place_wrapped_styled(runs, row, col, width, height, mode) do
    runs
    |> styled_display_lines([wrap: mode], width)
    |> Enum.with_index()
    |> Enum.flat_map(fn {line, index} ->
      place_styled_line(line, row + index, col, width)
    end)
    |> Enum.filter(fn {placed_row, _col, _g, _s} -> placed_row < row + height end)
  end

  defp place_ellipsis_styled(runs, row, col, width, height) do
    marker_width = Width.string(@ellipsis)

    runs
    |> styled_lines()
    |> Enum.with_index()
    |> Enum.flat_map(fn {line, index} ->
      truncated = ellipsis_styled_line(line, width, marker_width)
      place_styled_line(truncated, row + index, col, width)
    end)
    |> Enum.filter(fn {placed_row, _col, _g, _s} -> placed_row < row + height end)
  end

  defp place_vstack(children, opts, row, col, width, height) do
    case children do
      [] ->
        []

      _ ->
        gap = gap(opts)
        align = opts[:align] || :left
        budget = max(height - gap * (length(children) - 1), 0)
        heights = flex_sizes(children, :vertical, budget)

        {placements, _y} =
          Enum.zip(children, heights)
          |> Enum.reduce({[], row}, fn {child, assigned_h}, {acc, y} ->
            {mw, _mh} = measure(child)
            x = align_x(align, col, width, mw)
            placed = do_place(child, y, x, width, assigned_h)
            {acc ++ placed, y + assigned_h + gap}
          end)

        placements
    end
  end

  defp place_hstack(children, opts, row, col, width, height) do
    case children do
      [] ->
        []

      _ ->
        gap = gap(opts)
        align = opts[:align] || :top
        budget = max(width - gap * (length(children) - 1), 0)
        widths = flex_sizes(children, :horizontal, budget)

        {placements, _x} =
          Enum.zip(children, widths)
          |> Enum.reduce({[], col}, fn {child, assigned_w}, {acc, x} ->
            {_mw, mh} = measure(child)
            y = align_y(align, row, height, mh)
            placed = do_place(child, y, x, assigned_w, height)
            {acc ++ placed, x + assigned_w + gap}
          end)

        placements
    end
  end

  defp flex_sizes(children, direction, budget) do
    bases =
      Enum.map(children, fn child ->
        measure(child) |> main_axis(direction)
      end)

    grows = Enum.map(children, &grow_of/1)

    mins =
      Enum.map(children, fn child ->
        min_main(view_opts(child), direction)
      end)

    maxs =
      Enum.map(children, fn child ->
        max_main(view_opts(child), direction)
      end)

    distribute(bases, grows, mins, maxs, budget)
  end

  defp distribute(bases, grows, mins, maxs, budget) do
    floors =
      Enum.zip(bases, mins)
      |> Enum.map(fn {base, min} -> max(base, min) end)

    sum_floors = Enum.sum(floors)

    if sum_floors > budget do
      # Mins (or natural sizes) do not fit: assign in order; later children may get 0.
      assign_in_order(floors, budget)
    else
      leftover = budget - sum_floors

      floors
      |> add_grow(grows, leftover)
      |> Enum.zip(maxs)
      |> Enum.map(fn {value, max} -> min(value, max) end)
    end
  end

  defp add_grow(bases, _grows, leftover) when leftover <= 0, do: bases

  defp add_grow(bases, grows, leftover) do
    total_grow = Enum.sum(grows)

    if total_grow <= 0 do
      bases
    else
      shares =
        Enum.map(grows, fn
          g when g > 0 -> trunc(leftover * g / total_grow)
          _ -> 0
        end)

      remainder = leftover - Enum.sum(shares)

      {shares, _} =
        Enum.map_reduce(Enum.zip(shares, grows), remainder, fn {share, grow}, rem ->
          if grow > 0 and rem > 0 do
            {share + 1, rem - 1}
          else
            {share, rem}
          end
        end)

      Enum.zip(bases, shares)
      |> Enum.map(fn {base, share} -> base + share end)
    end
  end

  defp assign_in_order(desireds, budget) do
    {assigns, _} =
      Enum.map_reduce(desireds, budget, fn want, rem ->
        take = min(max(want, 0), rem)
        {take, rem - take}
      end)

    assigns
  end

  defp grow_of(view) do
    opts = view_opts(view)

    case Keyword.get(opts, :grow, Keyword.get(opts, :flex, 0)) do
      grow when is_number(grow) and grow > 0 -> grow
      _ -> 0
    end
  end

  defp min_main(opts, :horizontal), do: non_neg(opts[:min_width], 0)
  defp min_main(opts, :vertical), do: non_neg(opts[:min_height], 0)

  defp max_main(opts, :horizontal), do: max_or_inf(opts[:max_width])
  defp max_main(opts, :vertical), do: max_or_inf(opts[:max_height])

  defp non_neg(value, _default) when is_integer(value) and value >= 0, do: value
  defp non_neg(_value, default), do: default

  defp max_or_inf(value) when is_integer(value) and value >= 0, do: value
  defp max_or_inf(_value), do: 1_000_000_000

  defp placement_origin({popup_w, popup_h}, anchor, placement) do
    a_row = anchor_field(anchor, :row, 0)
    a_col = anchor_field(anchor, :col, 0)
    a_w = anchor_field(anchor, :width, 0)
    a_h = anchor_field(anchor, :height, 0)

    case placement do
      :below -> {a_row + a_h, a_col}
      :above -> {a_row - popup_h, a_col}
      :start -> {a_row, a_col - popup_w}
      :end -> {a_row, a_col + a_w}
      :center -> {a_row + div(a_h - popup_h, 2), a_col + div(a_w - popup_w, 2)}
      _other -> {a_row + a_h, a_col}
    end
  end

  defp anchor_field(anchor, key, default) when is_map(anchor), do: Map.get(anchor, key, default)

  defp anchor_field(anchor, key, default) when is_list(anchor),
    do: Keyword.get(anchor, key, default)

  defp anchor_field(_anchor, _key, default), do: default

  defp clamp_origin(origin, container, size)
       when is_integer(container) and container >= 0 and is_integer(size) and size >= 0 do
    origin
    |> max(0)
    |> min(max(container - size, 0))
  end

  defp clamp_origin(origin, _container, _size), do: max(origin, 0)

  defp view_opts({:text, _string, opts}), do: opts
  defp view_opts({:vstack, _children, opts}), do: opts
  defp view_opts({:hstack, _children, opts}), do: opts
  defp view_opts({:box, _child, opts}), do: opts
  defp view_opts({:spacer, opts}), do: opts
  defp view_opts({:overlay, _base, _layers, opts}), do: opts
  defp view_opts({:focus, _id, child}), do: view_opts(child)

  defp normalize_layers(layers) do
    Enum.map(layers, fn
      {view, layer_opts} when is_tuple(view) and is_list(layer_opts) ->
        {view, layer_opts}

      view when is_tuple(view) ->
        {view, []}
    end)
  end

  defp paint_style(opts), do: Keyword.drop(opts, @layout_keys)

  defp normalize_spans(parts) do
    Enum.map(parts, fn
      {text, style} when is_binary(text) and is_list(style) ->
        {text, Keyword.drop(style, @layout_keys)}

      text when is_binary(text) ->
        {text, []}
    end)
  end

  defp text_runs(content, opts) when is_binary(content), do: [{content, paint_style(opts)}]

  defp text_runs(parts, opts) when is_list(parts) do
    outer = paint_style(opts)

    Enum.map(parts, fn
      {text, style} when is_binary(text) and is_list(style) ->
        {text, Keyword.merge(outer, Keyword.drop(style, @layout_keys))}

      text when is_binary(text) ->
        {text, outer}
    end)
  end

  defp expand_runs(runs) do
    Enum.flat_map(runs, fn {text, style} ->
      text
      |> String.graphemes()
      |> Enum.map(&{&1, style})
    end)
  end

  defp styled_lines(runs), do: runs |> expand_runs() |> split_styled_newlines()

  defp split_styled_newlines([]), do: [[]]

  defp split_styled_newlines(graphemes) do
    {lines, current} =
      Enum.reduce(graphemes, {[], []}, fn
        {"\n", _style}, {lines, current} -> {[Enum.reverse(current) | lines], []}
        pair, {lines, current} -> {lines, [pair | current]}
      end)

    Enum.reverse([Enum.reverse(current) | lines])
  end

  defp styled_display_lines(runs, opts, width) do
    wrap = Keyword.get(opts, :wrap, :clip)
    lines = styled_lines(runs)

    case {wrap, width} do
      {mode, w} when mode in [:word, :hard] and is_integer(w) ->
        Enum.flat_map(lines, &wrap_styled_line(&1, max(w, 0), mode))

      _ ->
        lines
    end
  end

  defp wrap_styled_line(_line, max_w, _mode) when max_w <= 0, do: []
  defp wrap_styled_line([], _max_w, _mode), do: [[]]

  defp wrap_styled_line(line, max_w, :hard), do: hard_wrap_styled(line, max_w)

  defp wrap_styled_line(line, max_w, :word) do
    line
    |> split_styled_words()
    |> word_wrap_styled(max_w, [], [])
  end

  defp split_styled_words(line) do
    {words, current} =
      Enum.reduce(line, {[], []}, fn
        {" ", _style}, {words, current} ->
          {[Enum.reverse(current) | words], []}

        pair, {words, current} ->
          {words, [pair | current]}
      end)

    Enum.reverse([Enum.reverse(current) | words])
  end

  defp word_wrap_styled([], _max_w, lines, []), do: Enum.reverse(lines)
  defp word_wrap_styled([], _max_w, lines, current), do: Enum.reverse([current | lines])

  defp word_wrap_styled([word | rest], max_w, lines, []) do
    if styled_line_width(word) <= max_w do
      word_wrap_styled(rest, max_w, lines, word)
    else
      {chunk, remain} = take_styled_width(word, max_w)

      if remain == [] do
        word_wrap_styled(rest, max_w, lines, chunk)
      else
        word_wrap_styled([remain | rest], max_w, [chunk | lines], [])
      end
    end
  end

  defp word_wrap_styled([word | rest], max_w, lines, current) do
    space = [{" ", styled_pair_style(current)}]
    candidate = current ++ space ++ word

    cond do
      styled_line_width(candidate) <= max_w ->
        word_wrap_styled(rest, max_w, lines, candidate)

      styled_line_width(word) <= max_w ->
        word_wrap_styled(rest, max_w, [current | lines], word)

      true ->
        {chunk, remain} = take_styled_width(word, max_w)

        if remain == [] do
          word_wrap_styled(rest, max_w, [current | lines], chunk)
        else
          word_wrap_styled([remain | rest], max_w, [chunk, current | lines], [])
        end
    end
  end

  defp styled_pair_style([{_g, style} | _]), do: style
  defp styled_pair_style([]), do: []

  defp hard_wrap_styled(line, max_w), do: do_hard_wrap_styled(line, max_w, [])

  defp do_hard_wrap_styled([], _max_w, []), do: [[]]
  defp do_hard_wrap_styled([], _max_w, acc), do: Enum.reverse(acc)

  defp do_hard_wrap_styled(graphemes, max_w, acc) do
    {chunk, rest} = take_styled_width(graphemes, max_w)

    if rest == [] do
      Enum.reverse([chunk | acc])
    else
      do_hard_wrap_styled(rest, max_w, [chunk | acc])
    end
  end

  defp take_styled_width(graphemes, max_w) when max_w <= 0, do: {[], graphemes}

  defp take_styled_width(graphemes, max_w) do
    take_styled_graphemes(graphemes, max_w, [], 0)
  end

  defp take_styled_graphemes([], _max_w, acc, _used), do: {Enum.reverse(acc), []}

  defp take_styled_graphemes([{grapheme, style} | rest], max_w, acc, used) do
    width = Width.grapheme(grapheme)

    cond do
      used + width <= max_w ->
        take_styled_graphemes(rest, max_w, [{grapheme, style} | acc], used + width)

      acc == [] ->
        {[{grapheme, style}], rest}

      true ->
        {Enum.reverse(acc), [{grapheme, style} | rest]}
    end
  end

  defp ellipsis_styled_line(_line, width, _marker_width) when width <= 0, do: []

  defp ellipsis_styled_line(line, width, marker_width) do
    if styled_line_width(line) <= width do
      line
    else
      keep = max(width - marker_width, 0)

      cond do
        keep == 0 and marker_width <= width ->
          [{@ellipsis, styled_pair_style(line)}]

        keep == 0 ->
          []

        true ->
          {chunk, _} = take_styled_width(line, keep)
          chunk ++ [{@ellipsis, styled_pair_style(chunk)}]
      end
    end
  end

  defp styled_line_width(line) do
    Enum.reduce(line, 0, fn {grapheme, _style}, total -> total + Width.grapheme(grapheme) end)
  end

  defp place_styled_line(line, row, col, width) do
    right = col + width

    line
    |> Enum.reduce({[], col}, fn {grapheme, style}, {acc, x} ->
      grapheme_width = Width.grapheme(grapheme)

      if x + grapheme_width > right do
        {acc, x}
      else
        {[{row, x, grapheme, style} | acc], x + grapheme_width}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp stack_size(children, direction, opts) do
    gap = gap(opts)
    sizes = Enum.map(children, &measure/1)

    case sizes do
      [] ->
        {0, 0}

      _ ->
        main =
          Enum.reduce(sizes, 0, fn size, acc -> acc + main_axis(size, direction) end) +
            gap * (length(sizes) - 1)

        cross =
          sizes
          |> Enum.map(&cross_axis(&1, direction))
          |> Enum.max()

        case direction do
          :vertical -> {cross, main}
          :horizontal -> {main, cross}
        end
    end
  end

  defp main_axis({_width, height}, :vertical), do: height
  defp main_axis({width, _height}, :horizontal), do: width
  defp cross_axis({width, _height}, :vertical), do: width
  defp cross_axis({_width, height}, :horizontal), do: height

  defp border_placements(nil, _title, _row, _col, _width, _height), do: []

  defp border_placements(_glyphs, _title, _row, _col, width, height) when width < 2 or height < 2,
    do: []

  defp border_placements(glyphs, title, row, col, width, height) do
    {top_left, top_right, bottom_left, bottom_right, horizontal, vertical} = glyphs
    last_row = row + height - 1
    last_col = col + width - 1

    corners =
      for {r, c, glyph} <- [
            {row, col, top_left},
            {row, last_col, top_right},
            {last_row, col, bottom_left},
            {last_row, last_col, bottom_right}
          ],
          do: {r, c, glyph, [fg: :border]}

    horizontals =
      for x <- inner_range(col + 1, last_col - 1),
          r <- [row, last_row],
          do: {r, x, horizontal, [fg: :border]}

    verticals =
      for y <- inner_range(row + 1, last_row - 1),
          c <- [col, last_col],
          do: {y, c, vertical, [fg: :border]}

    corners ++ horizontals ++ title_placements(title, row, col, width) ++ verticals
  end

  defp title_placements(title, row, col, width) when is_binary(title) and byte_size(title) > 0 do
    last_col = col + width - 1

    (" " <> title <> " ")
    |> String.graphemes()
    |> Enum.reduce({[], col + 2}, fn grapheme, {acc, x} ->
      grapheme_width = Width.grapheme(grapheme)

      if x + grapheme_width > last_col do
        {acc, x}
      else
        {[{row, x, grapheme, [fg: :border]} | acc], x + grapheme_width}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp title_placements(_title, _row, _col, _width), do: []

  defp title_min_width(title) when is_binary(title), do: Width.string(title) + 4
  defp title_min_width(_title), do: 0

  defp border_width(nil), do: 0
  defp border_width(_glyphs), do: 1

  defp inner_range(first, last) when first > last, do: []
  defp inner_range(first, last), do: first..last

  defp gap(opts), do: max(Keyword.get(opts, :gap, 0), 0)

  defp override({width, height}, opts) do
    {Keyword.get(opts, :width, width), Keyword.get(opts, :height, height)}
  end

  defp frame(opts) do
    {border_glyphs(opts), padding(Keyword.get(opts, :padding, 0))}
  end

  defp border_glyphs(opts) do
    case Keyword.get(opts, :border, true) do
      false -> nil
      true -> @borders.single
      style -> Map.get(@borders, style, @borders.single)
    end
  end

  defp padding(value) when is_integer(value) and value >= 0, do: {value, value, value, value}

  defp padding(opts) when is_list(opts) do
    {
      Keyword.get(opts, :top, 0),
      Keyword.get(opts, :right, 0),
      Keyword.get(opts, :bottom, 0),
      Keyword.get(opts, :left, 0)
    }
  end

  defp align_x(:center, x, available, content), do: x + div(max(available - content, 0), 2)
  defp align_x(:right, x, available, content), do: x + max(available - content, 0)
  defp align_x(_left, x, _available, _content), do: x

  defp align_y(:center, y, available, content), do: y + div(max(available - content, 0), 2)
  defp align_y(:bottom, y, available, content), do: y + max(available - content, 0)
  defp align_y(_top, y, _available, _content), do: y
end
