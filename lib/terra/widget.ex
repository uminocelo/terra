defmodule Terra.Widget do
  @moduledoc """
  Stateless widgets built from parent-owned state.

  A widget is a function from your state to a `Terra.View`, plus pure helpers for
  the state transitions. Nothing here runs a loop, spawns a process, or owns state:
  each widget reads the values you pass in and returns values you store, so widgets
  compose with any `Terra.App` and stay testable without a terminal.

  Each widget also has an event helper that turns runtime events into documented
  values for the parent to handle, including OutMsg-style ones such as
  `{:chosen, index}` and `:cancel`.

  ## List

      Terra.Widget.list(["One", "Two"], selected: 1, height: 2)
      Terra.Widget.list_event(:down, index, count)

  `list_event/3-4` returns `{:move, index}`, `{:chosen, index}`, `:cancel`, or
  `:ignore`. The parent decides what to do with them, and owns the index.

  ## Progress and spinner

      Terra.Widget.progress(0.4)          # 0..1 by default
      Terra.Widget.progress(40, max: 100) # 0..100 with :max
      Terra.Widget.spinner(tick)          # advances on each tick

  ## Input

      Terra.Widget.input(value, cursor: cursor, focused: true)
      Terra.Widget.input_event(event, value, cursor)

  `input_event/3-4` returns `{:edit, value, cursor}` for a change, `{:submit, value}`
  on Enter (the documented message to hand to `update/2`), `:cancel` on Escape, or
  `:ignore`. `insert/3`, `backspace/2`, `delete/2` and `move_cursor/3` are available
  directly.

  ## Viewport

      Terra.Widget.viewport(log, offset: 0, height: 10, stick_bottom: true)
      Terra.Widget.viewport_event(:page_up, offset, height: 10, line_count: n)
      Terra.Widget.viewport_follow(log, %{offset: o, stick_bottom: true, height: 10})

  `viewport_event/3` returns `{:scroll, offset, stick_bottom}` or `:ignore` for
  `:up` / `:down` / `:page_up` / `:page_down` and mouse wheel. Manual scroll away
  from the bottom clears stick; returning to the bottom re-enables it.
  `viewport_follow/2` snaps to the max offset while stick is on after content grows.

  ## Textarea

      Terra.Widget.textarea(value, cursor: i, focused: true, max_height: 6)
      Terra.Widget.textarea_event(event, value, cursor)

  Multiline edit: paste, arrows, home/end, delete; `{:shift,:enter}` / `{:alt,:enter}`
  insert a newline; Enter submits.

  ## Password

      Terra.Widget.password(value, cursor: i, focused: true, placeholder: "API key")
      Terra.Widget.password_event(event, value, cursor)

  Same OutMsgs as `input_event/3`; each grapheme renders as `*`.

  ## Tabs

      Terra.Widget.tabs(["Chat", "Logs"], selected: 0)
      Terra.Widget.tabs([{:chat, "Chat"}, {:logs, "Logs"}], selected: 1)
      Terra.Widget.tabs_event(event, selected, count)

  `tabs_event/3` returns `{:select, index}` for left/right/tab (and Shift-Tab),
  `{:chosen, index}` for Enter, or `:ignore`. The parent owns the index.

  ## Status bar / footer

      Terra.Widget.status_bar(["ready", "q quit"])
      Terra.Widget.status_bar([{:left, ["moon-a"]}, {:right, ["? help"]}])
      Terra.Widget.footer(["hint"])

  One row. A plain list of binaries/views is joined with ` │ `. Pass
  `{:left, items}` / `{:right, items}` to push the right cluster with a spacer.
  `footer/2` is an alias of `status_bar/2`.

  ## Modal

      Terra.Widget.modal("Delete this?", kind: :confirm)
      Terra.Widget.modal("Name:", kind: :prompt, value: name, cursor: cursor)
      Terra.Widget.modal("Boom", kind: :error)
      Terra.Widget.modal_event(event, %{kind: :confirm})

  Parent-owned: render returns a bordered `View`; keep dialog state in the app.
  OutMsgs: confirm → `:confirm` | `:cancel`; prompt → `{:edit, value, cursor}` |
  `{:submit, value}` | `:cancel`; error → `:dismiss`. Wrap with `View.overlay/3`
  and layer `:row`/`:col` to center over the main UI.

  ## Help (from `Terra.Key` bindings)

      Terra.Widget.help_short(bindings)
      Terra.Widget.help_full(bindings)

  Short help is one status-bar-style row of `key help` pairs; full help is a
  two-column list. Both read the same binding list so footer and help page match.

  ## Table

      Terra.Widget.table(rows, columns: ["Name", "Role"], selected: 0)
      Terra.Widget.table_event(event, selected, row_count)

  `rows` are lists (cells by column index) or maps keyed by column id when
  `columns: [{:name, "Name"}, …]`. OutMsgs match `list_event/3`.

  ## Filterable list

      Terra.Widget.filterable_list(items, filter: q, selected: i, height: 8)
      Terra.Widget.filterable_list_event(event, state)

  Parent-owned `%{filter, cursor, selected, items}`. Filter is case-insensitive
  subsequence fuzzy match. OutMsgs: `{:filter, filter, cursor, selected}`,
  `{:move, selected}`, `{:chosen, index, item}`, `:cancel`, `:ignore`.

  ## Command palette

      Terra.Widget.command_palette(commands, filter: q, selected: i)
      Terra.Widget.command_palette_event(event, state)

  Commands are `{id, label}` or `%{id:, label:}`. Open with `Terra.Key` on
  `{:ctrl, :k}` / `{:char, ":"}`. Choose yields `{:run, id}`.
  """

  alias Terra.Key
  alias Terra.View
  alias Terra.Width

  @marker "› "
  @blank "  "
  @spinner_frames ["|", "/", "-", "\\"]
  @filled "█"
  @empty "░"
  @password_mask "*"
  @status_sep " │ "

  @doc """
  Renders a list, highlighting `:selected`.

  Options:

  - `:selected` — index of the highlighted row (default 0)
  - `:height` — visible rows; the window scrolls so the selection stays visible
  - `:focused` — when false the highlight is dimmer (default true)
  - `:marker` / `:blank` — prefixes for the selected and unselected rows
  """
  @spec list([term], keyword) :: View.t()
  def list(items, opts \\ []) do
    labels = Enum.map(items, &to_string/1)
    count = length(labels)
    selected = Keyword.get(opts, :selected, 0) || 0
    height = Keyword.get(opts, :height)
    focused = Keyword.get(opts, :focused, true)
    marker = Keyword.get(opts, :marker, @marker)
    blank = Keyword.get(opts, :blank, @blank)

    offset = window_offset(selected, count, height)

    labels
    |> Enum.with_index()
    |> Enum.drop(offset)
    |> maybe_take(height)
    |> Enum.map(fn {label, index} ->
      prefix = if index == selected, do: marker, else: blank
      View.text(prefix <> label, row_style(index == selected, focused))
    end)
    |> View.vstack()
  end

  @doc """
  Turns a list event into a documented value for the parent.

  Returns `{:move, index}` for up/down (and `k`/`j`), `{:chosen, index}` for Enter,
  `:cancel` for Escape, or `:ignore` for anything else.
  """
  @spec list_event(
          Terra.event(),
          non_neg_integer,
          non_neg_integer,
          keyword
        ) :: {:move, non_neg_integer} | {:chosen, non_neg_integer} | :cancel | :ignore
  def list_event(event, index, count, _opts \\ [])

  def list_event(event, index, count, _opts) when event in [:up, {:char, "k"}],
    do: {:move, move_index(index, count, :up)}

  def list_event(event, index, count, _opts) when event in [:down, {:char, "j"}],
    do: {:move, move_index(index, count, :down)}

  def list_event(:enter, index, _count, _opts), do: {:chosen, index}
  def list_event(:esc, _index, _count, _opts), do: :cancel
  def list_event(_event, _index, _count, _opts), do: :ignore

  @doc "Moves a list index, wrapping at both ends."
  @spec move_index(integer, non_neg_integer, :up | :down) :: non_neg_integer
  def move_index(_index, 0, _direction), do: 0

  def move_index(index, count, :down), do: rem(index + 1, count)
  def move_index(index, count, :up), do: rem(index - 1 + count, count)

  @doc """
  Renders a progress bar.

  `value` runs from `0` to `:max` (default `1`, so `0..1`). Pass `max: 100` for
  percentages. Values outside the range are clamped. The bar is `:width` cells
  wide (default 20).
  """
  @spec progress(number, keyword) :: View.t()
  def progress(value, opts \\ []) do
    max = Keyword.get(opts, :max, 1)
    width = Keyword.get(opts, :width, 20)
    style = Keyword.get(opts, :style, fg: :accent)
    filled_glyph = Keyword.get(opts, :filled, @filled)
    empty_glyph = Keyword.get(opts, :empty, @empty)

    filled = filled_cells(value, max, width)

    bar =
      String.duplicate(filled_glyph, filled) <>
        String.duplicate(empty_glyph, width - filled)

    View.text(bar, style)
  end

  @doc "Returns the percentage a progress value represents, for a label."
  @spec progress_percent(number, keyword) :: non_neg_integer
  def progress_percent(value, opts \\ []) do
    max = Keyword.get(opts, :max, 1)
    if max <= 0, do: 0, else: round(clamp_ratio(value / max) * 100)
  end

  @doc "Returns the spinner frame for a tick count."
  @spec spinner_frame(integer, keyword) :: binary
  def spinner_frame(tick, opts \\ []) do
    frames = Keyword.get(opts, :frames, @spinner_frames)
    Enum.at(frames, rem(abs(tick), length(frames)))
  end

  @doc "Renders the spinner frame for a tick count. Advance the tick on each tick."
  @spec spinner(integer, keyword) :: View.t()
  def spinner(tick, opts \\ []) do
    View.text(spinner_frame(tick, opts), Keyword.get(opts, :style, []))
  end

  @doc """
  Renders a single-line text input.

  Options:

  - `:cursor` — grapheme index of the cursor (default: end of the value)
  - `:focused` — draw the cursor cell (default true)
  - `:placeholder` — shown, dimmed, when the value is empty
  """
  @spec input(binary, keyword) :: View.t()
  def input(value, opts \\ []) when is_binary(value) do
    graphemes = String.graphemes(value)
    position = value |> cursor(opts) |> clamp(length(graphemes))
    focused = Keyword.get(opts, :focused, true)
    placeholder = Keyword.get(opts, :placeholder)

    cond do
      not focused ->
        View.text(value)

      value == "" and is_binary(placeholder) ->
        View.text(placeholder, dim: true)

      true ->
        {left, right} = Enum.split(graphemes, position)

        {cursor_cell, rest} =
          case right do
            [head | tail] -> {head, tail}
            [] -> {" ", []}
          end

        View.hstack([
          View.text(Enum.join(left)),
          View.text(cursor_cell, reverse: true),
          View.text(Enum.join(rest))
        ])
    end
  end

  @doc "Returns the cursor index an `input/2` call would use."
  @spec cursor(binary, keyword) :: non_neg_integer
  def cursor(value, opts \\ []) when is_binary(value) do
    case Keyword.get(opts, :cursor) do
      nil -> String.length(value)
      index -> index
    end
  end

  @doc """
  Handles one runtime event for a text input.

  Returns:

  - `{:edit, value, cursor}` when the value or cursor changed
  - `{:submit, value}` on Enter, the documented message the parent handles
  - `:cancel` on Escape
  - `:ignore` for everything else

  Also handles `:delete`, `:home`, `:end`, and `{:paste, text}` (newlines stripped).
  """
  @spec input_event(Terra.event(), binary, non_neg_integer, keyword) ::
          {:edit, binary, non_neg_integer} | {:submit, binary} | :cancel | :ignore
  def input_event(event, value, cursor, _opts \\ [])

  def input_event({:char, grapheme}, value, cursor, _opts) do
    {value, cursor} = insert(value, cursor, grapheme)
    {:edit, value, cursor}
  end

  def input_event({:paste, text}, value, cursor, _opts) when is_binary(text) do
    text = strip_newlines(text)
    {value, cursor} = insert(value, cursor, text)
    {:edit, value, cursor}
  end

  def input_event(:backspace, value, cursor, _opts) do
    {value, cursor} = backspace(value, cursor)
    {:edit, value, cursor}
  end

  def input_event(:delete, value, cursor, _opts) do
    {value, cursor} = delete(value, cursor)
    {:edit, value, cursor}
  end

  def input_event(:left, value, cursor, _opts),
    do: {:edit, value, move_cursor(value, cursor, :left)}

  def input_event(:right, value, cursor, _opts),
    do: {:edit, value, move_cursor(value, cursor, :right)}

  def input_event(:home, value, _cursor, _opts), do: {:edit, value, 0}
  def input_event(:end, value, _cursor, _opts), do: {:edit, value, String.length(value)}

  def input_event(:enter, value, _cursor, _opts), do: {:submit, value}
  def input_event(:esc, _value, _cursor, _opts), do: :cancel
  def input_event(_event, _value, _cursor, _opts), do: :ignore

  @doc "Inserts a grapheme (or paste string) at the cursor. Returns `{value, cursor}`."
  @spec insert(binary, non_neg_integer, binary) :: {binary, non_neg_integer}
  def insert(value, cursor, grapheme) when is_binary(value) and is_binary(grapheme) do
    graphemes = String.graphemes(value)
    cursor = clamp(cursor, length(graphemes))
    {left, right} = Enum.split(graphemes, cursor)
    {Enum.join(left ++ [grapheme] ++ right), cursor + String.length(grapheme)}
  end

  @doc "Deletes the grapheme before the cursor. Returns `{value, cursor}`."
  @spec backspace(binary, non_neg_integer) :: {binary, non_neg_integer}
  def backspace(value, cursor) when is_binary(value) do
    graphemes = String.graphemes(value)
    cursor = clamp(cursor, length(graphemes))

    if cursor == 0 do
      {value, 0}
    else
      {left, right} = Enum.split(graphemes, cursor)
      {Enum.join(List.delete_at(left, -1) ++ right), cursor - 1}
    end
  end

  @doc "Deletes the grapheme at the cursor. Returns `{value, cursor}`."
  @spec delete(binary, non_neg_integer) :: {binary, non_neg_integer}
  def delete(value, cursor) when is_binary(value) do
    graphemes = String.graphemes(value)
    cursor = clamp(cursor, length(graphemes))
    {left, right} = Enum.split(graphemes, cursor)

    case right do
      [] -> {value, cursor}
      [_ | rest] -> {Enum.join(left ++ rest), cursor}
    end
  end

  @doc "Moves the cursor one grapheme left or right, clamped to the value."
  @spec move_cursor(binary, non_neg_integer, :left | :right) :: non_neg_integer
  def move_cursor(value, cursor, direction) when is_binary(value) do
    size = String.length(value)

    case direction do
      :left -> clamp(cursor - 1, size)
      :right -> clamp(cursor + 1, size)
    end
  end

  @doc """
  Renders a scrollable window into `content`.

  `content` is a binary or a list of lines. Options:

  - `:offset` — first visible line (clamped)
  - `:height` — visible rows (default 10)
  - `:width` — when set, long lines hard-wrap before scrolling
  - `:stick_bottom` — when true, snap to the last page (default true)
  """
  @spec viewport(binary | [term], keyword) :: View.t()
  def viewport(content, opts \\ []) do
    height = Keyword.get(opts, :height, 10) |> max(0)
    width = Keyword.get(opts, :width)
    stick_bottom = Keyword.get(opts, :stick_bottom, true)
    offset = Keyword.get(opts, :offset, 0)

    lines = viewport_lines(content, width)
    max_off = viewport_max_offset(length(lines), height)
    offset = clamp(offset, max_off)
    offset = if stick_bottom, do: max_off, else: offset

    children =
      lines
      |> Enum.drop(offset)
      |> Enum.take(height)
      |> Enum.map(&View.text/1)

    stack_opts =
      [height: height]
      |> then(fn opts ->
        if is_integer(width), do: Keyword.put(opts, :width, width), else: opts
      end)

    View.vstack(children, stack_opts)
  end

  @doc """
  Turns a viewport scroll event into `{:scroll, offset, stick_bottom}` or `:ignore`.

  `meta` is a keyword list or map with `:height` (default 10) and either
  `:line_count` or `:content` (plus optional `:width` for wrapping). Scrolling
  away from the bottom sets `stick_bottom` to false; landing on the bottom sets
  it true.
  """
  @spec viewport_event(Terra.event(), non_neg_integer, keyword | map) ::
          {:scroll, non_neg_integer, boolean} | :ignore
  def viewport_event(event, offset, meta \\ [])

  def viewport_event(event, offset, meta) when event in [:up, :down, :page_up, :page_down] do
    height = meta_get(meta, :height, 10) |> max(0)
    line_count = viewport_meta_line_count(meta)
    max_off = viewport_max_offset(line_count, height)

    delta =
      case event do
        :up -> -1
        :down -> 1
        :page_up -> -max(height, 1)
        :page_down -> max(height, 1)
      end

    new_offset = clamp(offset + delta, max_off)
    {:scroll, new_offset, new_offset >= max_off}
  end

  def viewport_event({:mouse, :wheel, :up, _row, _col}, offset, meta) do
    viewport_event(:up, offset, meta)
  end

  def viewport_event({:mouse, :wheel, :down, _row, _col}, offset, meta) do
    viewport_event(:down, offset, meta)
  end

  def viewport_event(_event, _offset, _meta), do: :ignore

  @doc """
  Updates offset after content changes when stick-to-bottom is active.

  `prev` is a previous offset integer (treated as stick-on) or a meta map/keyword
  with `:offset`, `:stick_bottom`, `:height`, and optional `:width`.

  Returns `{offset, stick_bottom}`.
  """
  @spec viewport_follow(binary | [term], non_neg_integer | keyword | map) ::
          {non_neg_integer, boolean}
  def viewport_follow(content, prev)

  def viewport_follow(content, offset) when is_integer(offset) do
    viewport_follow(content, %{offset: offset, stick_bottom: true, height: 10})
  end

  def viewport_follow(content, meta) do
    height = meta_get(meta, :height, 10) |> max(0)
    width = meta_get(meta, :width, nil)
    stick_bottom = meta_get(meta, :stick_bottom, true)
    offset = meta_get(meta, :offset, 0)

    line_count = length(viewport_lines(content, width))
    max_off = viewport_max_offset(line_count, height)

    cond do
      stick_bottom ->
        {max_off, true}

      true ->
        offset = clamp(offset, max_off)
        {offset, offset >= max_off}
    end
  end

  @doc "Maximum scroll offset for `line_count` visible in `height` rows."
  @spec viewport_max_offset(non_neg_integer, non_neg_integer) :: non_neg_integer
  def viewport_max_offset(line_count, height) when height < 0,
    do: viewport_max_offset(line_count, 0)

  def viewport_max_offset(line_count, height), do: max(0, line_count - height)

  @doc """
  Renders a multiline text area.

  Options:

  - `:cursor` — grapheme index (default: end)
  - `:focused` — draw the cursor (default true)
  - `:placeholder` — shown dimmed when empty
  - `:max_height` — visible rows (default 6)
  - `:width` — soft-wrap width for display
  """
  @spec textarea(binary, keyword) :: View.t()
  def textarea(value, opts \\ []) when is_binary(value) do
    graphemes = String.graphemes(value)
    position = value |> cursor(opts) |> clamp(length(graphemes))
    focused = Keyword.get(opts, :focused, true)
    placeholder = Keyword.get(opts, :placeholder)
    max_height = Keyword.get(opts, :max_height, 6) |> max(1)
    width = Keyword.get(opts, :width)

    cond do
      not focused ->
        textarea_plain(value, max_height, width)

      value == "" and is_binary(placeholder) ->
        View.text(placeholder, dim: true)

      true ->
        textarea_with_cursor(value, position, max_height, width)
    end
  end

  @doc """
  Handles one runtime event for a textarea.

  Returns `{:edit, value, cursor}`, `{:submit, value}` on Enter, `:cancel` on
  Escape, or `:ignore`. `{:shift,:enter}` and `{:alt,:enter}` insert a newline;
  `{:paste, text}` inserts with `\r`/`\n` normalized to `\n`. Up/down move by
  hard line.
  """
  @spec textarea_event(Terra.event(), binary, non_neg_integer, keyword) ::
          {:edit, binary, non_neg_integer} | {:submit, binary} | :cancel | :ignore
  def textarea_event(event, value, cursor, _opts \\ [])

  def textarea_event({:char, grapheme}, value, cursor, _opts) do
    {value, cursor} = insert(value, cursor, grapheme)
    {:edit, value, cursor}
  end

  def textarea_event({:paste, text}, value, cursor, _opts) when is_binary(text) do
    text = normalize_multiline_paste(text)
    {value, cursor} = insert(value, cursor, text)
    {:edit, value, cursor}
  end

  def textarea_event(event, value, cursor, _opts)
      when event in [{:shift, :enter}, {:alt, :enter}] do
    {value, cursor} = insert(value, cursor, "\n")
    {:edit, value, cursor}
  end

  def textarea_event(:backspace, value, cursor, _opts) do
    {value, cursor} = backspace(value, cursor)
    {:edit, value, cursor}
  end

  def textarea_event(:delete, value, cursor, _opts) do
    {value, cursor} = delete(value, cursor)
    {:edit, value, cursor}
  end

  def textarea_event(:left, value, cursor, _opts),
    do: {:edit, value, move_cursor(value, cursor, :left)}

  def textarea_event(:right, value, cursor, _opts),
    do: {:edit, value, move_cursor(value, cursor, :right)}

  def textarea_event(:up, value, cursor, _opts),
    do: {:edit, value, move_cursor_line(value, cursor, :up)}

  def textarea_event(:down, value, cursor, _opts),
    do: {:edit, value, move_cursor_line(value, cursor, :down)}

  def textarea_event(:home, value, cursor, _opts),
    do: {:edit, value, line_start(value, cursor)}

  def textarea_event(:end, value, cursor, _opts),
    do: {:edit, value, line_end(value, cursor)}

  def textarea_event(:enter, value, _cursor, _opts), do: {:submit, value}
  def textarea_event(:esc, _value, _cursor, _opts), do: :cancel
  def textarea_event(_event, _value, _cursor, _opts), do: :ignore

  @doc """
  Renders a password field: each grapheme as `*`, real value unchanged in edits.
  """
  @spec password(binary, keyword) :: View.t()
  def password(value, opts \\ []) when is_binary(value) do
    mask = Keyword.get(opts, :mask, @password_mask)
    masked = value |> String.graphemes() |> Enum.map_join(fn _ -> mask end)
    input(masked, Keyword.put(opts, :cursor, cursor(value, opts)))
  end

  @doc "Same OutMsgs as `input_event/3-4` for a password field."
  @spec password_event(Terra.event(), binary, non_neg_integer, keyword) ::
          {:edit, binary, non_neg_integer} | {:submit, binary} | :cancel | :ignore
  def password_event(event, value, cursor, opts \\ []) do
    input_event(event, value, cursor, opts)
  end

  @doc """
  Renders a horizontal tab bar.

  `items` are binaries or `{id, label}` tuples (ids are ignored here; selection is
  by index). Options: `:selected` (default 0), `:width` (optional).
  """
  @spec tabs([binary | {term, binary}], keyword) :: View.t()
  def tabs(items, opts \\ []) when is_list(items) do
    selected = Keyword.get(opts, :selected, 0) || 0
    width = Keyword.get(opts, :width)

    children =
      items
      |> Enum.with_index()
      |> Enum.map(fn {item, index} ->
        label = tab_label(item)
        style = if index == selected, do: [reverse: true], else: []
        View.text(" #{label} ", style)
      end)

    stack_opts =
      [gap: 0]
      |> then(fn stack_opts ->
        if is_integer(width), do: Keyword.put(stack_opts, :width, width), else: stack_opts
      end)

    View.hstack(children, stack_opts)
  end

  @doc """
  Turns a tabs event into a documented value for the parent.

  Returns `{:select, index}` for `:left` / `:right` / `:tab` / `{:ctrl, :tab}`,
  `{:chosen, index}` for Enter, or `:ignore`.
  """
  @spec tabs_event(Terra.event(), non_neg_integer, non_neg_integer) ::
          {:select, non_neg_integer} | {:chosen, non_neg_integer} | :ignore
  def tabs_event(event, selected, count)

  def tabs_event(_event, _selected, 0), do: :ignore

  def tabs_event(event, selected, count) when event in [:right, :tab],
    do: {:select, rem(selected + 1, count)}

  def tabs_event(event, selected, count) when event in [:left, {:ctrl, :tab}],
    do: {:select, rem(selected - 1 + count, count)}

  def tabs_event(:enter, selected, _count), do: {:chosen, selected}
  def tabs_event(_event, _selected, _count), do: :ignore

  @doc """
  Renders a one-row status bar.

  A plain list of binaries or views is joined with ` │ `. Pass
  `[{:left, items}, {:right, items}]` to put a spacer between clusters so the
  right side stays trailing.
  """
  @spec status_bar([term], keyword) :: View.t()
  def status_bar(segments, opts \\ []) when is_list(segments) do
    children = status_children(segments)
    stack_opts = opts |> Keyword.take([:width, :height]) |> Keyword.put_new(:height, 1)
    View.hstack(children, stack_opts)
  end

  @doc "Alias for `status_bar/2`."
  @spec footer([term], keyword) :: View.t()
  def footer(segments, opts \\ []), do: status_bar(segments, opts)

  @doc """
  Renders a parent-owned modal dialog as a bordered view.

  Options:

  - `:kind` — `:confirm` (default), `:prompt`, or `:error`
  - `:title` — overrides the kind default
  - `:border` — border style (error defaults to `:thick`)
  - `:value` / `:cursor` — prompt field contents
  - `:padding` — box padding (default 1)

  Center it with `View.overlay/3` and layer `:row`/`:col`.
  """
  @spec modal(binary | View.t(), keyword) :: View.t()
  def modal(body, opts \\ [])

  def modal(body, opts) when is_binary(body) and is_list(opts) do
    kind = Keyword.get(opts, :kind, :confirm)
    title = Keyword.get(opts, :title, modal_title(kind))
    border = Keyword.get(opts, :border, modal_border(kind))
    padding = Keyword.get(opts, :padding, 1)

    content =
      case kind do
        :prompt ->
          value = Keyword.get(opts, :value, "")
          cursor = Keyword.get(opts, :cursor, String.length(value))

          View.vstack([
            View.text(body),
            input(value, cursor: cursor, focused: true)
          ])

        :confirm ->
          View.vstack([
            View.text(body),
            View.text("y/enter confirm · n/esc cancel", dim: true)
          ])

        :error ->
          View.vstack([
            View.text(body),
            View.text("enter/esc dismiss", dim: true)
          ])

        _other ->
          View.text(body)
      end

    View.box(content, title: title, border: border, padding: padding)
  end

  def modal(body, opts) when is_tuple(body) and is_list(opts) do
    kind = Keyword.get(opts, :kind, :confirm)
    title = Keyword.get(opts, :title, modal_title(kind))
    border = Keyword.get(opts, :border, modal_border(kind))
    padding = Keyword.get(opts, :padding, 1)
    View.box(body, title: title, border: border, padding: padding)
  end

  @doc """
  Turns a modal event into a documented value for the parent.

  `state` is a map with at least `:kind`. Confirm uses `:confirm` / `:cancel`;
  prompt delegates to `input_event/3` (`:value` and `:cursor` required); error
  returns `:dismiss` on Enter or Escape.
  """
  @spec modal_event(Terra.event(), map) ::
          :confirm
          | :cancel
          | :dismiss
          | {:edit, binary, non_neg_integer}
          | {:submit, binary}
          | :ignore
  def modal_event(event, state) when is_map(state) do
    case Map.get(state, :kind, :confirm) do
      :confirm -> confirm_event(event)
      :prompt -> prompt_event(event, state)
      :error -> error_event(event)
      _other -> :ignore
    end
  end

  @doc """
  Renders short help from a `Terra.Key` binding list as one status-bar row.
  """
  @spec help_short(Key.t(), keyword) :: View.t()
  def help_short(bindings, opts \\ []) when is_list(bindings) do
    segments =
      bindings
      |> Key.help_short()
      |> Enum.map(fn {keys, help} -> keys <> " " <> help end)

    status_bar(segments, opts)
  end

  @doc """
  Renders full help from a `Terra.Key` binding list as `key  description` rows.
  """
  @spec help_full(Key.t(), keyword) :: View.t()
  def help_full(bindings, opts \\ []) when is_list(bindings) do
    key_width =
      bindings
      |> Key.help_full()
      |> Enum.map(fn {keys, _} -> String.length(keys) end)
      |> Enum.max(fn -> 0 end)

    rows =
      Enum.map(Key.help_full(bindings), fn {keys, help} ->
        padded = String.pad_trailing(keys, key_width)
        View.text(padded <> "  " <> help)
      end)

    title = Keyword.get(opts, :title)

    case title do
      nil -> View.vstack(rows)
      title -> View.box(View.vstack(rows), title: title)
    end
  end

  @doc """
  Renders a table with a header row and a selectable body.

  Options:

  - `:columns` — list of binaries (labels) or `{id, label}` pairs (default: inferred
    from the first row when it is a list, otherwise `Map.keys` for maps)
  - `:selected` — highlighted body row (default 0)
  - `:height` — visible body rows (header is extra)
  - `:focused` — highlight style (default true)
  """
  @spec table([term], keyword) :: View.t()
  def table(rows, opts \\ []) when is_list(rows) do
    columns = table_columns(rows, Keyword.get(opts, :columns))
    selected = Keyword.get(opts, :selected, 0) || 0
    height = Keyword.get(opts, :height)
    focused = Keyword.get(opts, :focused, true)
    widths = table_widths(rows, columns)

    header =
      columns
      |> Enum.map(fn col ->
        String.pad_trailing(table_column_label(col), widths[table_column_id(col)])
      end)
      |> Enum.join(" ")
      |> then(&View.text(&1, bold: true))

    count = length(rows)
    offset = window_offset(selected, count, height)

    body =
      rows
      |> Enum.with_index()
      |> Enum.drop(offset)
      |> maybe_take(height)
      |> Enum.map(fn {row, index} ->
        line =
          columns
          |> Enum.map(fn col ->
            id = table_column_id(col)
            cell = table_cell(row, col) |> to_string() |> String.pad_trailing(widths[id])
            cell
          end)
          |> Enum.join(" ")

        View.text(line, row_style(index == selected, focused))
      end)

    View.vstack([header | body])
  end

  @doc """
  Turns a table event into a documented value for the parent.

  Same OutMsgs as `list_event/3`: `{:move, index}`, `{:chosen, index}`, `:cancel`,
  or `:ignore`.
  """
  @spec table_event(Terra.event(), non_neg_integer, non_neg_integer, keyword) ::
          {:move, non_neg_integer} | {:chosen, non_neg_integer} | :cancel | :ignore
  def table_event(event, index, count, opts \\ []), do: list_event(event, index, count, opts)

  @doc """
  Renders a filterable list: filter line plus matching rows.

  Options: `:filter`, `:selected`, `:height` (body rows), `:focused`,
  `:empty` (message when nothing matches, default `"No matches"`),
  `:prompt` (filter prefix, default `"> "`).
  """
  @spec filterable_list([term], keyword) :: View.t()
  def filterable_list(items, opts \\ []) when is_list(items) do
    filter = Keyword.get(opts, :filter, "") || ""
    selected = Keyword.get(opts, :selected, 0) || 0
    height = Keyword.get(opts, :height)
    focused = Keyword.get(opts, :focused, true)
    empty = Keyword.get(opts, :empty, "No matches")
    prompt = Keyword.get(opts, :prompt, "> ")

    matches = filter_items(items, filter)
    filter_row = View.text(prompt <> filter)

    body =
      case matches do
        [] ->
          [View.text(empty, dim: true)]

        matches ->
          labels = Enum.map(matches, &item_label/1)
          [list(labels, selected: selected, height: height, focused: focused)]
      end

    View.vstack([filter_row | body])
  end

  @doc """
  Turns a filterable-list event into a documented value for the parent.

  `state` needs `:filter`, `:cursor`, `:selected`, and `:items`. Returns:

  - `{:filter, filter, cursor, selected}` when the query changes (selection resets)
  - `{:move, selected}` when navigating matches
  - `{:chosen, index, item}` on Enter over a match
  - `:cancel` on Escape
  - `:ignore` otherwise
  """
  @spec filterable_list_event(Terra.event(), map) ::
          {:filter, binary, non_neg_integer, non_neg_integer}
          | {:move, non_neg_integer}
          | {:chosen, non_neg_integer, term}
          | :cancel
          | :ignore
  def filterable_list_event(event, state) when is_map(state) do
    filter = Map.get(state, :filter, "")
    cursor = Map.get(state, :cursor, String.length(filter))
    selected = Map.get(state, :selected, 0)
    items = Map.get(state, :items, [])
    matches = filter_items(items, filter)
    count = length(matches)

    case input_event(event, filter, cursor) do
      {:edit, new_filter, new_cursor} ->
        {:filter, new_filter, new_cursor, 0}

      {:submit, _value} ->
        filterable_choose(matches, selected)

      :cancel ->
        :cancel

      :ignore ->
        # Enter/Escape already handled above; j/k type into the filter.
        # Only arrow navigation reaches here as :move.
        case list_event(event, selected, count) do
          {:move, index} -> {:move, index}
          _other -> :ignore
        end
    end
  end

  @doc """
  Renders a command palette as a titled filterable list of commands.

  Commands are `{id, label}` or `%{id: id, label: label}`. Options match
  `filterable_list/2`, plus `:title` (default `"Commands"`).
  """
  @spec command_palette([term], keyword) :: View.t()
  def command_palette(commands, opts \\ []) when is_list(commands) do
    title = Keyword.get(opts, :title, "Commands")
    list_opts = Keyword.drop(opts, [:title])
    items = Enum.map(commands, &command_item/1)

    View.box(filterable_list(items, list_opts), title: title, border: :rounded)
  end

  @doc """
  Turns a command-palette event into a documented value for the parent.

  Same state shape as `filterable_list_event/2` (`:items` should be the command
  list). Choose becomes `{:run, id}` instead of `{:chosen, …}`.
  """
  @spec command_palette_event(Terra.event(), map) ::
          {:filter, binary, non_neg_integer, non_neg_integer}
          | {:move, non_neg_integer}
          | {:run, term}
          | :cancel
          | :ignore
  def command_palette_event(event, state) when is_map(state) do
    items = state |> Map.get(:items, []) |> Enum.map(&command_item/1)

    case filterable_list_event(event, Map.put(state, :items, items)) do
      {:chosen, _index, {id, _label}} -> {:run, id}
      {:chosen, _index, %{id: id}} -> {:run, id}
      other -> other
    end
  end

  defp row_style(true, true), do: [reverse: true]
  defp row_style(true, false), do: [underline: true]
  defp row_style(false, _focused), do: []

  defp window_offset(_selected, count, _height) when count == 0, do: 0
  defp window_offset(_selected, _count, nil), do: 0

  defp window_offset(selected, count, height) do
    selected
    |> max(0)
    |> min(count - 1)
    |> Kernel.-(height - 1)
    |> max(0)
    |> min(max(count - height, 0))
  end

  defp maybe_take(list, nil), do: list
  defp maybe_take(list, height), do: Enum.take(list, height)

  defp filled_cells(_value, max, _width) when max <= 0, do: 0

  defp filled_cells(value, max, width) do
    round(width * clamp_ratio(value / max))
  end

  defp clamp_ratio(ratio) when ratio < 0, do: 0.0
  defp clamp_ratio(ratio) when ratio > 1, do: 1.0
  defp clamp_ratio(ratio), do: ratio

  defp clamp(index, _length) when index < 0, do: 0
  defp clamp(index, length) when index > length, do: length
  defp clamp(index, _length), do: index

  defp meta_get(meta, key, default) when is_map(meta), do: Map.get(meta, key, default)
  defp meta_get(meta, key, default) when is_list(meta), do: Keyword.get(meta, key, default)

  defp viewport_meta_line_count(meta) do
    case meta_get(meta, :line_count, nil) do
      count when is_integer(count) and count >= 0 ->
        count

      _ ->
        case meta_get(meta, :content, nil) do
          nil -> 0
          content -> length(viewport_lines(content, meta_get(meta, :width, nil)))
        end
    end
  end

  defp viewport_lines(content, width) when is_binary(content) do
    content
    |> String.split("\n")
    |> Enum.flat_map(&maybe_hard_wrap(&1, width))
  end

  defp viewport_lines(lines, width) when is_list(lines) do
    lines
    |> Enum.map(&to_string/1)
    |> Enum.flat_map(&maybe_hard_wrap(&1, width))
  end

  defp maybe_hard_wrap(line, width) when is_integer(width) and width > 0 do
    hard_wrap_string(line, width)
  end

  defp maybe_hard_wrap(line, _width), do: [line]

  defp hard_wrap_string("", _max_w), do: [""]

  defp hard_wrap_string(line, max_w) do
    do_hard_wrap_string(line, max_w, [])
  end

  defp do_hard_wrap_string("", _max_w, []), do: [""]
  defp do_hard_wrap_string("", _max_w, acc), do: Enum.reverse(acc)

  defp do_hard_wrap_string(string, max_w, acc) do
    {chunk, rest} = take_width_string(string, max_w)

    if rest == "" do
      Enum.reverse([chunk | acc])
    else
      do_hard_wrap_string(rest, max_w, [chunk | acc])
    end
  end

  defp take_width_string(string, max_w) when max_w <= 0, do: {"", string}

  defp take_width_string(string, max_w) do
    take_width_graphemes(String.graphemes(string), max_w, [], 0)
  end

  defp take_width_graphemes([], _max_w, acc, _used), do: {Enum.join(Enum.reverse(acc)), ""}

  defp take_width_graphemes([grapheme | rest], max_w, acc, used) do
    width = Width.grapheme(grapheme)

    cond do
      used + width <= max_w ->
        take_width_graphemes(rest, max_w, [grapheme | acc], used + width)

      acc == [] ->
        {grapheme, Enum.join(rest)}

      true ->
        {Enum.join(Enum.reverse(acc)), Enum.join([grapheme | rest])}
    end
  end

  defp textarea_plain(value, max_height, width) do
    value
    |> textarea_visual_rows(width)
    |> Enum.take(max_height)
    |> Enum.map(fn row -> View.text(Enum.join(row)) end)
    |> View.vstack(height: max_height)
  end

  defp textarea_with_cursor(value, position, max_height, width) do
    rows = textarea_visual_rows(value, width)
    {row_index, col} = cursor_visual_pos(value, position, width)
    first = window_offset(row_index, length(rows), max_height)

    rows
    |> Enum.with_index()
    |> Enum.drop(first)
    |> Enum.take(max_height)
    |> Enum.map(fn {row, index} ->
      if index == row_index do
        textarea_cursor_row(row, col)
      else
        View.text(Enum.join(row))
      end
    end)
    |> View.vstack(height: max_height)
  end

  defp textarea_cursor_row(row, col) do
    {left, right} = Enum.split(row, col)

    {cursor_cell, rest} =
      case right do
        [head | tail] -> {head, tail}
        [] -> {" ", []}
      end

    View.hstack([
      View.text(Enum.join(left)),
      View.text(cursor_cell, reverse: true),
      View.text(Enum.join(rest))
    ])
  end

  defp textarea_visual_rows(value, width) do
    value
    |> String.split("\n")
    |> Enum.flat_map(fn line ->
      graphemes = String.graphemes(line)

      cond do
        is_integer(width) and width > 0 and graphemes != [] ->
          hard_wrap_graphemes(graphemes, width)

        true ->
          [graphemes]
      end
    end)
    |> case do
      [] -> [[]]
      rows -> rows
    end
  end

  defp hard_wrap_graphemes(graphemes, max_w) do
    do_hard_wrap_graphemes(graphemes, max_w, [], [])
  end

  defp do_hard_wrap_graphemes([], _max_w, [], rows), do: Enum.reverse(rows)

  defp do_hard_wrap_graphemes([], _max_w, current, rows),
    do: Enum.reverse([Enum.reverse(current) | rows])

  defp do_hard_wrap_graphemes([g | rest], max_w, current, rows) do
    used = current |> Enum.join() |> Width.string()
    width = Width.grapheme(g)

    cond do
      current == [] and width > max_w ->
        do_hard_wrap_graphemes(rest, max_w, [], [[g] | rows])

      used + width <= max_w ->
        do_hard_wrap_graphemes(rest, max_w, [g | current], rows)

      true ->
        do_hard_wrap_graphemes([g | rest], max_w, [], [Enum.reverse(current) | rows])
    end
  end

  defp cursor_visual_pos(value, position, width) do
    graphemes = String.graphemes(value)
    position = clamp(position, length(graphemes))
    before = Enum.take(graphemes, position)

    {row, col, _x} =
      Enum.reduce(before, {0, 0, 0}, fn
        "\n", {row, _col, _x} ->
          {row + 1, 0, 0}

        g, {row, col, x} ->
          w = Width.grapheme(g)

          if is_integer(width) and width > 0 and x > 0 and x + w > width do
            {row + 1, 1, w}
          else
            {row, col + 1, x + w}
          end
      end)

    {row, col}
  end

  defp move_cursor_line(value, cursor, direction) do
    graphemes = String.graphemes(value)
    cursor = clamp(cursor, length(graphemes))
    start = line_start(value, cursor)
    col = cursor - start

    case direction do
      :up when start == 0 ->
        cursor

      :up ->
        prev_end = start - 1
        prev_start = line_start(value, prev_end)
        min(prev_start + col, prev_end)

      :down ->
        endl = line_end(value, cursor)

        if endl >= length(graphemes) do
          cursor
        else
          next_start = endl + 1
          next_end = line_end(value, next_start)
          min(next_start + col, next_end)
        end
    end
  end

  defp line_start(value, cursor) do
    graphemes = String.graphemes(value)
    cursor = clamp(cursor, length(graphemes))

    graphemes
    |> Enum.take(cursor)
    |> Enum.reverse()
    |> Enum.find_index(&(&1 == "\n"))
    |> case do
      nil -> 0
      n -> cursor - n
    end
  end

  defp line_end(value, cursor) do
    graphemes = String.graphemes(value)
    cursor = clamp(cursor, length(graphemes))

    case graphemes |> Enum.drop(cursor) |> Enum.find_index(&(&1 == "\n")) do
      nil -> length(graphemes)
      n -> cursor + n
    end
  end

  defp strip_newlines(text) do
    text
    |> String.replace("\r\n", "")
    |> String.replace("\n", "")
    |> String.replace("\r", "")
  end

  defp normalize_multiline_paste(text) do
    text
    |> String.replace("\r\n", "\n")
    |> String.replace("\r", "\n")
  end

  defp tab_label({_id, label}), do: to_string(label)
  defp tab_label(label), do: to_string(label)

  defp status_children(segments) do
    if status_lr_clusters?(segments) do
      left =
        Enum.find_value(segments, fn
          {:left, v} -> v
          _ -> nil
        end) || []

      right =
        Enum.find_value(segments, fn
          {:right, v} -> v
          _ -> nil
        end) || []

      status_cluster(left) ++ [View.spacer()] ++ status_cluster(right)
    else
      segments
      |> Enum.map(&status_segment/1)
      |> Enum.intersperse(View.text(@status_sep))
    end
  end

  defp status_lr_clusters?(segments) when segments == [], do: false

  defp status_lr_clusters?(segments) do
    Enum.all?(segments, fn
      {:left, _} -> true
      {:right, _} -> true
      _other -> false
    end)
  end

  defp status_cluster(items) do
    items
    |> List.wrap()
    |> Enum.map(&status_segment/1)
    |> Enum.intersperse(View.text(@status_sep))
  end

  defp status_segment(text) when is_binary(text), do: View.text(text)
  defp status_segment(view) when is_tuple(view), do: view
  defp status_segment(other), do: View.text(to_string(other))

  defp modal_title(:confirm), do: "Confirm"
  defp modal_title(:prompt), do: "Prompt"
  defp modal_title(:error), do: "Error"
  defp modal_title(_kind), do: "Dialog"

  defp modal_border(:error), do: :thick
  defp modal_border(_kind), do: :single

  defp confirm_event(event) when event in [:enter, {:char, "y"}, {:char, "Y"}], do: :confirm
  defp confirm_event(event) when event in [:esc, {:char, "n"}, {:char, "N"}], do: :cancel
  defp confirm_event(_event), do: :ignore

  defp prompt_event(event, state) do
    value = Map.get(state, :value, "")
    cursor = Map.get(state, :cursor, String.length(value))
    input_event(event, value, cursor)
  end

  defp error_event(event) when event in [:enter, :esc], do: :dismiss
  defp error_event(_event), do: :ignore

  defp table_columns(_rows, columns) when is_list(columns) and columns != [] do
    columns
    |> Enum.with_index()
    |> Enum.map(fn
      {{id, label}, _index} -> {id, to_string(label)}
      {label, index} when is_binary(label) -> {index, label}
      {other, index} -> {index, to_string(other)}
    end)
  end

  defp table_columns([row | _], _columns) when is_list(row) do
    row
    |> Enum.with_index()
    |> Enum.map(fn {_cell, index} -> {index, "Col#{index + 1}"} end)
  end

  defp table_columns([row | _], _columns) when is_map(row) do
    Enum.map(Map.keys(row), fn key -> {key, to_string(key)} end)
  end

  defp table_columns([], _columns), do: []

  defp table_column_id({id, _label}), do: id
  defp table_column_label({_id, label}), do: to_string(label)

  defp table_cell(row, col) when is_list(row) do
    Enum.at(row, table_column_id(col), "")
  end

  defp table_cell(row, col) when is_map(row) do
    Map.get(row, table_column_id(col), "")
  end

  defp table_cell(row, _col), do: row

  defp table_widths(rows, columns) do
    Enum.reduce(columns, %{}, fn col, acc ->
      id = table_column_id(col)
      header_w = String.length(table_column_label(col))

      body_w =
        rows
        |> Enum.map(fn row -> String.length(to_string(table_cell(row, col))) end)
        |> Enum.max(fn -> 0 end)

      Map.put(acc, id, max(header_w, body_w))
    end)
  end

  defp filter_items(items, filter) when filter == "" or filter == nil, do: items

  defp filter_items(items, filter) when is_binary(filter) do
    query = String.downcase(filter)

    items
    |> Enum.map(fn item -> {item, fuzzy_score(item_label(item), query)} end)
    |> Enum.reject(fn {_item, score} -> score < 0 end)
    |> Enum.sort_by(fn {_item, score} -> score end)
    |> Enum.map(fn {item, _score} -> item end)
  end

  # Lower score is better. -1 means no match.
  defp fuzzy_score(label, query) do
    haystack = String.downcase(label)

    cond do
      query == "" ->
        0

      String.contains?(haystack, query) ->
        case :binary.match(haystack, query) do
          {pos, _} -> pos
          :nomatch -> -1
        end

      subsequence?(haystack, query) ->
        1000 + String.length(haystack)

      true ->
        -1
    end
  end

  defp subsequence?(haystack, query) do
    query
    |> String.graphemes()
    |> Enum.reduce_while(haystack, fn grapheme, rest ->
      case String.split(rest, grapheme, parts: 2) do
        [_before, after_part] -> {:cont, after_part}
        _miss -> {:halt, :nomatch}
      end
    end)
    |> then(&(&1 != :nomatch))
  end

  defp item_label({_id, label}), do: to_string(label)
  defp item_label(%{label: label}), do: to_string(label)
  defp item_label(%{id: id}), do: to_string(id)
  defp item_label(other), do: to_string(other)

  defp filterable_choose([], _selected), do: :ignore

  defp filterable_choose(matches, selected) do
    index = clamp(selected, length(matches) - 1)
    {:chosen, index, Enum.at(matches, index)}
  end

  defp command_item({id, label}), do: {id, to_string(label)}
  defp command_item(%{id: id, label: label}), do: {id, to_string(label)}
  defp command_item(%{id: id}), do: {id, to_string(id)}
  defp command_item(other), do: {other, to_string(other)}
end
