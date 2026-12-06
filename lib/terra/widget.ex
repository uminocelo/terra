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

  ## Popup / popover

      Terra.Widget.popup("Details", kind: :panel, title: "Info")
      Terra.Widget.popup(items, kind: :menu, cursor: n, title: "Actions")
      Terra.Widget.popup_event(event, %{kind: :menu, items: items, cursor: n})

  Anchored floating panel or menu. Compose with `View.overlay/3` using layer
  `:anchor` / `:placement` (see `View.resolve_placement/2`). Parent owns
  `open?` / cursor. OutMsgs: `:dismiss`, `{:cursor, n}`, `{:select, id}`,
  `:ignore`. Outside-click dismiss when `state.rect` is `{row,col,w,h}` and the
  event is `{:mouse, :click, button, row, col}` outside that rect. `:arrow`
  defaults to `:none` (no edge glyph in v1).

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

  ## Toast / badge / paginator / timer

      Terra.Widget.toast("moon joined", level: :info, timeout: 3_000)
      Terra.Widget.toast_tick(timeout: 3_000, id: :join)
      Terra.Widget.toast_event(:esc, %{})
      Terra.Widget.badge("claude", fg: :accent)
      Terra.Widget.paginator(2, total: 10, mode: :dots)
      Terra.Widget.timer(65_000, running: true)

  Toast is a compact view for `View.overlay/3`; the parent owns the queue and
  schedules `toast_tick/1` (`{:tick, ms, {:toast_dismiss, id}}`). `toast_event/2`
  returns `{:dismiss, id}` (id from the tick, or from state `:id` / `:default`
  on Escape/Enter).

  ## Tree / sparkline

      Terra.Widget.tree(nodes, expanded: expanded, selected: id)
      Terra.Widget.tree_event(event, %{nodes: nodes, expanded: expanded, selected: id})
      Terra.Widget.sparkline([1, 4, 2, 8], width: 12)

  Tree nodes are `%{id:, label:, children:}` or `{id, label, children}`. Parent
  owns the expanded `MapSet` and selected id. Sparkline maps numbers to a
  fixed-width bar row (`▁`…`█`); empty and single-point series are safe.

  ## Form controls

      Terra.Widget.checkbox(true, label: "Enable", focused: true)
      Terra.Widget.radio([{"a", "A"}, {"b", "B"}], selected: 0)
      Terra.Widget.select(options, selected: 1, open: false)
      Terra.Widget.form(%{fields: fields, values: values, errors: %{}, focus: :name})
      Terra.Widget.form_event(event, state)
      Terra.Widget.form_validate(fields, values)

  Checkbox / radio / select emit OutMsgs; `form_event/2` routes by focused field
  and validates on submit (`{:submit, values}` or `{:invalid, errors, focus}`).
  Inside a form, `:select` is an alias of `:radio` (inline options, no open/close);
  use standalone `select/2` for dropdown UX.

  ## File picker

      Terra.Widget.file_picker(entries, selected: 0, extensions: [".ex"])
      Terra.Widget.file_picker_event(event, state)

  Entries are `%{name:, type: :file | :dir}` or `{name, type}`. Parent owns cwd
  and the entry list (tests pass fixtures — no filesystem required).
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
  @spark_bars ~w(▁ ▂ ▃ ▄ ▅ ▆ ▇ █)
  @toast_levels [:info, :success, :warn, :error]
  @tree_expanded "▼ "
  @tree_collapsed "▶ "
  @tree_leaf "  "
  @check_on "[x]"
  @check_off "[ ]"
  @radio_on "(•)"
  @radio_off "( )"
  @dir_marker "/"
  @popup_empty "(empty)"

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
  Renders a bordered popup panel or menu for `View.overlay/3`.

  Options:

  - `:kind` — `:panel` (default) or `:menu`
  - `:title`, `:border` (default `:rounded`), `:padding` (default 1)
  - `:width` / `:height` — optional box size hints
  - `:items` — for `:menu`: `[{id, label}]` or `[label]` (plain labels use the
    label as id). When `:kind` is `:menu` and the first argument is a list, it
    is treated as items unless `:items` is set
  - `:cursor` — highlighted menu index (default 0)
  - `:hint` — optional dim footer line
  - `:arrow` — `:none` (default; no edge glyph in v1), or `:top` / `:bottom` /
    `:start` / `:end` (reserved)

  Empty menus render `"(empty)"`. Parent owns open/cursor state and places the
  view with overlay `:anchor` / `:placement`.
  """
  @spec popup(term, keyword) :: View.t()
  def popup(body, opts \\ [])

  def popup(body, opts) when is_list(opts) do
    kind = Keyword.get(opts, :kind, :panel)

    case kind do
      :menu -> popup_menu(body, opts)
      _panel -> popup_panel(body, opts)
    end
  end

  @doc """
  Turns a popup event into a documented value for the parent.

  `state` needs at least `:kind`. Menus also need `:items` and `:cursor`.
  Optional `:rect` `{row, col, width, height}` enables outside-click `:dismiss`
  for `{:mouse, :click, button, row, col}` events.

  - Panel: Escape or Enter → `:dismiss`
  - Menu: `:up` / `:down` (and `k` / `j`) → `{:cursor, n}` clamped, no wrap;
    Enter → `{:select, id}`; Escape → `:dismiss`
  - Either: outside click with `:rect` → `:dismiss`
  - Other → `:ignore`
  """
  @spec popup_event(Terra.event(), map) ::
          :dismiss
          | {:cursor, non_neg_integer}
          | {:select, term}
          | :ignore
  def popup_event(event, state) when is_map(state) do
    case popup_outside_click(event, state) do
      :dismiss ->
        :dismiss

      :continue ->
        case Map.get(state, :kind, :panel) do
          :menu -> popup_menu_event(event, state)
          :panel -> popup_panel_event(event)
          _other -> :ignore
        end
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

  @doc """
  Renders a toast notification suitable for `View.overlay/3`.

  Options:

  - `:level` — `:info` (default), `:success`, `:warn`, or `:error`
  - `:timeout` — milliseconds until auto-dismiss (default `3000`); documented for
    parents that schedule `toast_tick/1` — not used by render itself
  - `:id` — opaque id echoed by `toast_tick/1` (default `:default`)
  - `:title` — optional title above the message

  Parent owns the visible toast queue. Schedule dismiss with `toast_tick/1`, or
  handle `{:dismiss, id}` from `toast_event/2` on Escape/Enter.
  """
  @spec toast(binary, keyword) :: View.t()
  def toast(message, opts \\ []) when is_binary(message) and is_list(opts) do
    level = toast_level(Keyword.get(opts, :level, :info))
    title = Keyword.get(opts, :title, toast_title(level))
    style = toast_style(level)
    body = View.text(message, style)

    content =
      case title do
        nil -> body
        title -> View.vstack([View.text(to_string(title), Keyword.put(style, :bold, true)), body])
      end

    View.box(content, title: nil, border: :rounded, padding: 1)
  end

  @doc """
  Builds the tick command that dismisses a toast after `:timeout` ms.

  Returns `{:tick, timeout, {:toast_dismiss, id}}`. Non-integer or negative
  `:timeout` values fall back to `3000` so the command never carries `nil`.
  Include it in the command list when showing a toast; in `update/2`, remove
  that toast when the message arrives (or via `toast_event/2` → `{:dismiss, id}`).
  """
  @spec toast_tick(keyword) :: {:tick, non_neg_integer, {:toast_dismiss, term}}
  def toast_tick(opts \\ []) when is_list(opts) do
    timeout = toast_timeout(Keyword.get(opts, :timeout, 3_000))
    id = Keyword.get(opts, :id, :default)
    {:tick, timeout, {:toast_dismiss, id}}
  end

  @doc """
  Turns a toast dismiss event into `{:dismiss, id}` or `:ignore`.

  Accepts Escape, Enter, or `{:toast_dismiss, id}` (from `toast_tick/1`). For
  key dismiss, `id` comes from `state[:id]` / keyword `:id` (default `:default`).
  Tick dismiss preserves the id from the message.
  """
  @spec toast_event(term, map | keyword) :: {:dismiss, term} | :ignore
  def toast_event(event, state \\ %{})

  def toast_event(event, state) when event in [:esc, :enter],
    do: {:dismiss, toast_state_id(state)}

  def toast_event({:toast_dismiss, id}, _state), do: {:dismiss, id}
  def toast_event(_event, _state), do: :ignore

  @doc """
  Renders a compact badge / tag / pill label.

  Options: `:style` (keyword passed to `View.text/2`), or shorthand `:fg`, `:bg`,
  `:bold`, `:dim`. Default style is `fg: :accent`.
  """
  @spec badge(term, keyword) :: View.t()
  def badge(label, opts \\ []) do
    text = " #{label} "
    style = badge_style(opts)
    View.text(text, style)
  end

  @doc "Alias for `badge/2`."
  @spec tag(term, keyword) :: View.t()
  def tag(label, opts \\ []), do: badge(label, opts)

  @doc "Alias for `badge/2`."
  @spec pill(term, keyword) :: View.t()
  def pill(label, opts \\ []), do: badge(label, opts)

  @doc """
  Renders a page indicator.

  `current` is 0-based or 1-based depending on `:base` (default `1`). Options:

  - `:total` — page count (required; treated as at least 1)
  - `:mode` — `:fraction` (default, `"3/10"`) or `:dots` (`"• ○ ○"`)
  - `:base` — `1` (default) or `0` for the displayed current index
  """
  @spec paginator(integer, keyword) :: View.t()
  def paginator(current, opts \\ []) when is_integer(current) and is_list(opts) do
    total = max(1, Keyword.get(opts, :total, 1) || 1)
    mode = Keyword.get(opts, :mode, :fraction)
    base = Keyword.get(opts, :base, 1)
    index = paginator_index(current, total, base)

    label =
      case mode do
        :dots -> paginator_dots(index, total)
        _fraction -> "#{index + 1}/#{total}"
      end

    View.text(label)
  end

  @doc """
  Turns a paginator key into `{:page, index}` (0-based) or `:ignore`.

  Left / `h` / page-up go previous; right / `l` / page-down go next. Indices are
  clamped to `0..total-1`.
  """
  @spec paginator_event(Terra.event(), non_neg_integer, non_neg_integer) ::
          {:page, non_neg_integer} | :ignore
  def paginator_event(event, current, total)

  def paginator_event(_event, _current, total) when total <= 0, do: :ignore

  def paginator_event(event, current, _total)
      when event in [:left, :page_up, {:char, "h"}] do
    {:page, max(0, current - 1)}
  end

  def paginator_event(event, current, total)
      when event in [:right, :page_down, {:char, "l"}] do
    {:page, min(total - 1, current + 1)}
  end

  def paginator_event(_event, _current, _total), do: :ignore

  @doc """
  Renders a timer / stopwatch from parent-owned elapsed milliseconds.

  Pass the elapsed ms as the first argument, or put `:elapsed_ms` / `:started_at`
  plus optional `:now` in `opts` (epoch ms; default `System.system_time(:millisecond)`).

  Options: `:running` (default `true` — prefix `▶` / `⏸`), `:format` (`:mmss`
  default, or `:hms`).
  """
  @spec timer(non_neg_integer | keyword, keyword) :: View.t()
  def timer(ms_or_opts, opts \\ [])

  def timer(elapsed_ms, opts) when is_integer(elapsed_ms) and elapsed_ms >= 0 and is_list(opts) do
    running = Keyword.get(opts, :running, true)
    format = Keyword.get(opts, :format, :mmss)
    prefix = if running, do: "▶ ", else: "⏸ "
    View.text(prefix <> timer_format(elapsed_ms, format: format))
  end

  def timer(opts, []) when is_list(opts) do
    elapsed = timer_elapsed_ms(opts)
    timer(elapsed, Keyword.drop(opts, [:elapsed_ms, :started_at, :now]))
  end

  @doc "Alias for `timer/1-2`."
  @spec stopwatch(non_neg_integer | keyword, keyword) :: View.t()
  def stopwatch(ms_or_opts, opts \\ []), do: timer(ms_or_opts, opts)

  @doc "Formats elapsed milliseconds as `MM:SS` or `H:MM:SS`."
  @spec timer_format(non_neg_integer, keyword) :: binary
  def timer_format(elapsed_ms, opts \\ []) when is_integer(elapsed_ms) and elapsed_ms >= 0 do
    format = Keyword.get(opts, :format, :mmss)
    total_secs = div(elapsed_ms, 1000)
    hours = div(total_secs, 3600)
    mins = div(rem(total_secs, 3600), 60)
    secs = rem(total_secs, 60)

    case format do
      :hms ->
        "#{hours}:#{pad2(mins)}:#{pad2(secs)}"

      _mmss ->
        show_mins = hours * 60 + mins
        "#{pad2(show_mins)}:#{pad2(secs)}"
    end
  end

  @doc """
  Renders a tree of nested nodes with expand/collapse markers.

  Nodes are `%{id:, label:, children:}` maps or `{id, label, children}` /
  `{id, label}` tuples. Options:

  - `:expanded` — `MapSet` or list of expanded ids (default empty)
  - `:selected` — id of the highlighted row
  - `:focused` — highlight style (default true)
  - `:empty` — message when there are no nodes (default `"No items"`)
  - `:indent` — spaces per depth level (default 2)
  """
  @spec tree([term], keyword) :: View.t()
  def tree(nodes, opts \\ []) when is_list(nodes) and is_list(opts) do
    expanded = tree_expanded_set(Keyword.get(opts, :expanded, []))
    selected = Keyword.get(opts, :selected)
    focused = Keyword.get(opts, :focused, true)
    empty = Keyword.get(opts, :empty, "No items")
    indent = Keyword.get(opts, :indent, 2)

    case flatten_tree(nodes, expanded, 0, indent) do
      [] ->
        View.text(empty, dim: true)

      rows ->
        rows
        |> Enum.map(fn {id, label, depth, kind} ->
          marker =
            case kind do
              :expanded -> @tree_expanded
              :collapsed -> @tree_collapsed
              :leaf -> @tree_leaf
            end

          pad = String.duplicate(" ", depth)
          style = row_style(id == selected, focused)
          View.text(pad <> marker <> label, style)
        end)
        |> View.vstack()
    end
  end

  @doc """
  Turns a tree event into a documented value for the parent.

  `state` needs `:nodes`, `:expanded` (`MapSet` or list), and `:selected` (id).
  Returns:

  - `{:move, id}` for up/down (and `k`/`j`)
  - `{:toggle, id, expanded}` for left/right/space (and Enter on a branch)
  - `{:chosen, id}` for Enter on a leaf
  - `:ignore` otherwise

  Empty trees ignore navigation.
  """
  @spec tree_event(Terra.event(), map) ::
          {:move, term}
          | {:toggle, term, MapSet.t()}
          | {:chosen, term}
          | :ignore
  def tree_event(event, state) when is_map(state) do
    nodes = Map.get(state, :nodes, [])
    expanded = tree_expanded_set(Map.get(state, :expanded, []))
    selected = Map.get(state, :selected)
    rows = flatten_tree(nodes, expanded, 0, 0)
    ids = Enum.map(rows, fn {id, _label, _depth, _kind} -> id end)

    case ids do
      [] ->
        :ignore

      ids ->
        index = tree_selected_index(ids, selected)

        cond do
          event in [:up, {:char, "k"}] ->
            {:move, Enum.at(ids, move_index(index, length(ids), :up))}

          event in [:down, {:char, "j"}] ->
            {:move, Enum.at(ids, move_index(index, length(ids), :down))}

          event in [:left, :right, {:char, " "}] ->
            tree_toggle(rows, index, expanded)

          event == :enter ->
            tree_enter(rows, index, expanded)

          true ->
            :ignore
        end
    end
  end

  @doc """
  Renders a sparkline (or small bar chart) from a list of numbers.

  Options:

  - `:width` — number of bars (default: length of `values`; longer series are
    sampled, shorter series keep one bar per value)
  - `:min` / `:max` — scale bounds (default: data min/max; flat series use a
    mid-level bar)
  - `:height` — `1` (default) uses `▁▂▃▄▅▆▇█`; `>1` stacks `█` rows from the bottom
  - `:style` — passed to each `View.text/2` row
  """
  @spec sparkline([number], keyword) :: View.t()
  def sparkline(values, opts \\ []) when is_list(values) and is_list(opts) do
    height = max(1, Keyword.get(opts, :height, 1) || 1)
    style = Keyword.get(opts, :style, [])
    sampled = spark_sample(values, Keyword.get(opts, :width))

    case sampled do
      [] ->
        View.text("", style)

      sampled ->
        {lo, hi} = spark_bounds(sampled, opts)

        if height == 1 do
          View.text(spark_row(sampled, lo, hi), style)
        else
          sampled
          |> spark_columns(lo, hi, height)
          |> Enum.map(&View.text(&1, style))
          |> View.vstack()
        end
    end
  end

  @doc """
  Renders a checkbox with optional label.

  Options: `:label` (binary), `:focused` (default true). Checked draws `[x]`,
  unchecked `[ ]`.
  """
  @spec checkbox(boolean, keyword) :: View.t()
  def checkbox(checked?, opts \\ []) when is_boolean(checked?) and is_list(opts) do
    label = Keyword.get(opts, :label, "")
    focused = Keyword.get(opts, :focused, true)
    mark = if checked?, do: @check_on, else: @check_off
    text = if label in [nil, ""], do: mark, else: mark <> " " <> to_string(label)
    style = if focused, do: [reverse: true], else: []
    View.text(text, style)
  end

  @doc """
  Toggles a checkbox on Space or Enter. Returns `{:toggle, new_value}` or `:ignore`.
  """
  @spec checkbox_event(Terra.event(), boolean) :: {:toggle, boolean} | :ignore
  def checkbox_event(event, checked?)

  def checkbox_event(event, checked?) when event in [{:char, " "}, :enter],
    do: {:toggle, not checked?}

  def checkbox_event(_event, _checked?), do: :ignore

  @doc """
  Renders a radio group.

  `options` are binaries, `{id, label}`, or maps with `:label`. Options:
  `:selected` (index, default 0), `:focused` (default true), `:horizontal`
  (default false — vertical stack).
  """
  @spec radio([term], keyword) :: View.t()
  def radio(options, opts \\ []) when is_list(options) and is_list(opts) do
    selected = Keyword.get(opts, :selected, 0) || 0
    focused = Keyword.get(opts, :focused, true)
    horizontal? = Keyword.get(opts, :horizontal, false)

    children =
      options
      |> Enum.with_index()
      |> Enum.map(fn {option, index} ->
        mark = if index == selected, do: @radio_on, else: @radio_off
        label = item_label(option)
        style = row_style(index == selected and focused, focused)
        View.text(mark <> " " <> label, style)
      end)

    if horizontal?, do: View.hstack(children, gap: 1), else: View.vstack(children)
  end

  @doc """
  Moves or confirms a radio selection.

  Up/down (and `k`/`j`, left/right) return `{:select, index}`; Enter returns
  `{:chosen, index}`; anything else `:ignore`.
  """
  @spec radio_event(Terra.event(), non_neg_integer, non_neg_integer) ::
          {:select, non_neg_integer} | {:chosen, non_neg_integer} | :ignore
  def radio_event(event, selected, count)

  def radio_event(_event, _selected, 0), do: :ignore

  def radio_event(event, selected, count)
      when event in [:up, :left, {:char, "k"}, {:char, "h"}],
      do: {:select, move_index(selected, count, :up)}

  def radio_event(event, selected, count)
      when event in [:down, :right, {:char, "j"}, {:char, "l"}],
      do: {:select, move_index(selected, count, :down)}

  def radio_event(:enter, selected, _count), do: {:chosen, selected}
  def radio_event(_event, _selected, _count), do: :ignore

  @doc """
  Renders a select (dropdown-style) control.

  Options: `:selected` (index), `:open` (default false), `:focused` (default true),
  `:placeholder` (when options empty), `:height` (open list window).
  """
  @spec select([term], keyword) :: View.t()
  def select(options, opts \\ []) when is_list(options) and is_list(opts) do
    selected = Keyword.get(opts, :selected, 0) || 0
    open? = Keyword.get(opts, :open, false)
    focused = Keyword.get(opts, :focused, true)
    placeholder = Keyword.get(opts, :placeholder, "(none)")
    height = Keyword.get(opts, :height)

    current =
      case options do
        [] -> placeholder
        _ -> options |> Enum.at(clamp(selected, max(length(options) - 1, 0))) |> item_label()
      end

    head_style = if focused, do: [reverse: true], else: []
    arrow = if open?, do: " ▲", else: " ▼"
    head = View.text(current <> arrow, head_style)

    if open? and options != [] do
      View.vstack([
        head,
        list(Enum.map(options, &item_label/1),
          selected: selected,
          height: height,
          focused: focused
        )
      ])
    else
      head
    end
  end

  @doc """
  Turns a select event into a documented value for the parent.

  `state` needs `:options`, `:selected`, and `:open`. Returns:

  - `{:open, true | false}` when toggling the list (Enter/Space when closed, Esc when open)
  - `{:select, index}` when moving while open
  - `{:chosen, index, item}` when confirming while open
  - `:cancel` on Escape while closed
  - `:ignore` otherwise
  """
  @spec select_event(Terra.event(), map) ::
          {:open, boolean}
          | {:select, non_neg_integer}
          | {:chosen, non_neg_integer, term}
          | :cancel
          | :ignore
  def select_event(event, state) when is_map(state) do
    options = Map.get(state, :options, [])
    selected = Map.get(state, :selected, 0)
    open? = Map.get(state, :open, false)
    count = length(options)

    cond do
      open? and event in [:up, {:char, "k"}] and count > 0 ->
        {:select, move_index(selected, count, :up)}

      open? and event in [:down, {:char, "j"}] and count > 0 ->
        {:select, move_index(selected, count, :down)}

      open? and event == :enter and count > 0 ->
        index = clamp(selected, count - 1)
        {:chosen, index, Enum.at(options, index)}

      open? and event == :esc ->
        {:open, false}

      not open? and event in [:enter, {:char, " "}, :down] ->
        {:open, true}

      not open? and event == :esc ->
        :cancel

      true ->
        :ignore
    end
  end

  @doc """
  Renders a form from field definitions, values, errors, and focus.

  Pass a state map (or keyword) with:

  - `:fields` — list of `%{id:, label:, type:}` where `type` is `:checkbox`,
    `:radio`, `:select`, or `:input` (default). **`:select` is a radio alias**
    inside forms (inline options, arrows change the value). Use standalone
    `select/2` when you need open/close dropdown behaviour.
  - `:values` — `%{field_id => value}`
  - `:errors` — `%{field_id => message}`
  - `:focus` — id of the focused field

  Field opts: `:options` (radio/select), `:required` (boolean), `:validate`
  (1-arity fun returning `:ok` or `{:error, message}`).
  """
  @spec form(map | keyword, keyword) :: View.t()
  def form(state, opts \\ []) when is_list(opts) do
    state = form_state(state)
    fields = Map.get(state, :fields, [])
    values = Map.get(state, :values, %{})
    errors = Map.get(state, :errors, %{})
    focus = Map.get(state, :focus)

    rows =
      Enum.map(fields, fn field ->
        id = form_field_id(field)
        label = form_field_label(field)
        type = form_field_type(field)
        focused? = id == focus
        value = Map.get(values, id)
        error = Map.get(errors, id)

        control = form_render_control(type, field, value, focused?)
        error_row = if error, do: [View.text(to_string(error), fg: :red)], else: []

        View.vstack([View.text(label <> ":"), control] ++ error_row)
      end)

    case rows do
      [] -> View.text(Keyword.get(opts, :empty, "No fields"), dim: true)
      rows -> View.vstack(rows, gap: 1)
    end
  end

  @doc """
  Routes a form event by focused field and handles submit/validation.

  `state` matches `form/1` (`:fields`, `:values`, `:errors`, `:focus`). Returns:

  - `{:focus, id}` on Tab / Shift-Tab (and Ctrl-Tab)
  - `{:change, id, value}` when the focused control changes
  - `{:submit, values}` when Enter submits a valid form
  - `{:invalid, errors, focus}` when submit fails (focus is the first error id)
  - `:ignore` otherwise

  Validation always runs on submit; set field `:validate_on_change` to also
  re-check a field after `{:change, …}` (parent applies it).
  """
  @spec form_event(Terra.event(), map) ::
          {:focus, term}
          | {:change, term, term}
          | {:submit, map}
          | {:invalid, map, term}
          | :ignore
  def form_event(event, state) when is_map(state) do
    fields = Map.get(state, :fields, [])
    values = Map.get(state, :values, %{})
    focus = Map.get(state, :focus)
    ids = Enum.map(fields, &form_field_id/1)

    cond do
      fields == [] ->
        :ignore

      event in [:tab] ->
        {:focus, form_next_focus(ids, focus, :next)}

      event in [{:ctrl, :tab}, {:shift, :tab}] ->
        {:focus, form_next_focus(ids, focus, :prev)}

      event == :enter and form_submit_event?(fields, focus) ->
        form_submit(fields, values)

      true ->
        form_control_event(event, fields, values, focus)
    end
  end

  @doc """
  Validates `values` against `fields`.

  Returns `{:ok, values}` or `{:error, errors}` where `errors` maps field id to
  message. Required blank values yield `"required"`; `:validate` funs may return
  `:ok` or `{:error, message}`.
  """
  @spec form_validate([map | keyword], map) :: {:ok, map} | {:error, map}
  def form_validate(fields, values) when is_list(fields) and is_map(values) do
    errors =
      fields
      |> Enum.reduce(%{}, fn field, acc ->
        id = form_field_id(field)
        value = Map.get(values, id)

        case form_field_error(field, value) do
          nil -> acc
          message -> Map.put(acc, id, message)
        end
      end)

    if errors == %{}, do: {:ok, values}, else: {:error, errors}
  end

  @doc """
  Renders a file picker from a parent-owned entry list.

  Entries are `%{name:, type: :file | :dir}`, `{name, type}`, or binaries (files).
  Options:

  - `:selected` — highlighted index (default 0)
  - `:extensions` — list of extensions (e.g. `[".ex", ".exs"]`); dirs always show
  - `:cwd` — optional path label above the list
  - `:height` / `:focused` / `:empty` — same idea as `list/2`
  """
  @spec file_picker([term], keyword) :: View.t()
  def file_picker(entries, opts \\ []) when is_list(entries) and is_list(opts) do
    selected = Keyword.get(opts, :selected, 0) || 0
    height = Keyword.get(opts, :height)
    focused = Keyword.get(opts, :focused, true)
    empty = Keyword.get(opts, :empty, "Empty directory")
    cwd = Keyword.get(opts, :cwd)
    extensions = Keyword.get(opts, :extensions)

    visible = filter_file_entries(entries, extensions)

    body =
      case visible do
        [] ->
          View.text(empty, dim: true)

        visible ->
          labels = Enum.map(visible, &file_entry_label/1)
          list(labels, selected: selected, height: height, focused: focused)
      end

    case cwd do
      nil -> body
      cwd -> View.vstack([View.text(to_string(cwd), dim: true), body])
    end
  end

  @doc """
  Turns a file-picker event into a documented value for the parent.

  `state` needs `:entries`, `:selected`, and optional `:extensions`. Returns:

  - `{:move, index}` for up/down (and `k`/`j`)
  - `{:enter_dir, entry}` when Enter/right on a directory
  - `{:select, entry}` when Enter on a file
  - `:up_dir` on left / backspace / `-`
  - `:cancel` on Escape
  - `:ignore` otherwise

  Unit tests should pass fixture entry lists — this helper never touches the FS.
  """
  @spec file_picker_event(Terra.event(), map) ::
          {:move, non_neg_integer}
          | {:enter_dir, term}
          | {:select, term}
          | :up_dir
          | :cancel
          | :ignore
  def file_picker_event(event, state) when is_map(state) do
    entries = Map.get(state, :entries, [])
    selected = Map.get(state, :selected, 0)
    extensions = Map.get(state, :extensions)
    visible = filter_file_entries(entries, extensions)
    count = length(visible)

    cond do
      event in [:left, :backspace, {:char, "-"}] ->
        :up_dir

      event == :esc ->
        :cancel

      count == 0 ->
        :ignore

      event in [:up, {:char, "k"}] ->
        {:move, move_index(selected, count, :up)}

      event in [:down, {:char, "j"}] ->
        {:move, move_index(selected, count, :down)}

      event in [:enter, :right] ->
        index = clamp(selected, count - 1)
        entry = Enum.at(visible, index)

        case file_entry_type(entry) do
          :dir -> {:enter_dir, entry}
          :file -> {:select, entry}
        end

      true ->
        :ignore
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

  defp popup_panel(body, opts) when is_binary(body) do
    popup_box(View.text(body), opts)
  end

  defp popup_panel(body, opts) when is_tuple(body) do
    popup_box(body, opts)
  end

  defp popup_panel(_body, opts), do: popup_box(View.text(""), opts)

  defp popup_menu(body, opts) do
    items = popup_items(body, opts)
    cursor = Keyword.get(opts, :cursor, 0) || 0

    content =
      case items do
        [] ->
          View.text(@popup_empty, dim: true)

        _items ->
          list(Enum.map(items, fn {_id, label} -> label end),
            selected: clamp(cursor, max(length(items) - 1, 0)),
            focused: true
          )
      end

    popup_box(content, opts)
  end

  defp popup_box(content, opts) do
    title = Keyword.get(opts, :title)
    border = Keyword.get(opts, :border, :rounded)
    padding = Keyword.get(opts, :padding, 1)
    hint = Keyword.get(opts, :hint)
    # :arrow reserved; default :none skips edge glyphs in v1.
    _arrow = Keyword.get(opts, :arrow, :none)

    inner =
      case hint do
        nil -> content
        hint when is_binary(hint) -> View.vstack([content, View.text(hint, dim: true)])
        hint -> View.vstack([content, hint])
      end

    box_opts =
      [border: border, padding: padding]
      |> maybe_put(:title, title)
      |> maybe_put(:width, Keyword.get(opts, :width))
      |> maybe_put(:height, Keyword.get(opts, :height))

    View.box(inner, box_opts)
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

  defp popup_items(body, opts) do
    raw =
      cond do
        Keyword.has_key?(opts, :items) -> Keyword.get(opts, :items) || []
        is_list(body) -> body
        true -> []
      end

    Enum.map(raw, &popup_item/1)
  end

  defp popup_item({id, label}), do: {id, to_string(label)}
  defp popup_item(%{id: id, label: label}), do: {id, to_string(label)}
  defp popup_item(%{id: id}), do: {id, to_string(id)}
  defp popup_item(label) when is_binary(label), do: {label, label}
  defp popup_item(other), do: {other, to_string(other)}

  defp popup_panel_event(event) when event in [:esc, :enter], do: :dismiss
  defp popup_panel_event(_event), do: :ignore

  defp popup_menu_event(event, state) do
    items = Enum.map(Map.get(state, :items, []), &popup_item/1)
    cursor = Map.get(state, :cursor, 0) || 0
    count = length(items)

    cond do
      event in [:up, {:char, "k"}] and count > 0 ->
        {:cursor, clamp(cursor - 1, count - 1)}

      event in [:down, {:char, "j"}] and count > 0 ->
        {:cursor, clamp(cursor + 1, count - 1)}

      event == :enter and count > 0 ->
        index = clamp(cursor, count - 1)
        {id, _label} = Enum.at(items, index)
        {:select, id}

      event == :esc ->
        :dismiss

      true ->
        :ignore
    end
  end

  defp popup_outside_click({:mouse, :click, _button, row, col}, %{rect: {r, c, w, h}})
       when is_integer(row) and is_integer(col) and is_integer(r) and is_integer(c) and
              is_integer(w) and is_integer(h) do
    if row < r or row >= r + h or col < c or col >= c + w do
      :dismiss
    else
      :continue
    end
  end

  defp popup_outside_click(_event, _state), do: :continue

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

  defp toast_level(level) when level in @toast_levels, do: level
  defp toast_level(_level), do: :info

  defp toast_title(:info), do: "Info"
  defp toast_title(:success), do: "OK"
  defp toast_title(:warn), do: "Warn"
  defp toast_title(:error), do: "Error"

  defp toast_style(:info), do: [fg: :accent]
  defp toast_style(:success), do: [fg: :green]
  defp toast_style(:warn), do: [fg: :yellow]
  defp toast_style(:error), do: [fg: :red]

  defp toast_timeout(n) when is_integer(n) and n >= 0, do: n
  defp toast_timeout(_other), do: 3_000

  defp toast_state_id(state) when is_map(state), do: Map.get(state, :id, :default)
  defp toast_state_id(state) when is_list(state), do: Keyword.get(state, :id, :default)
  defp toast_state_id(_other), do: :default

  defp badge_style(opts) do
    case Keyword.get(opts, :style) do
      style when is_list(style) ->
        style

      _nil ->
        opts
        |> Keyword.take([:fg, :bg, :bold, :dim, :italic, :underline, :reverse])
        |> case do
          [] -> [fg: :accent]
          style -> style
        end
    end
  end

  defp paginator_index(current, total, base) do
    zero =
      cond do
        base == 0 -> current
        true -> current - 1
      end

    zero |> max(0) |> min(total - 1)
  end

  defp paginator_dots(index, total) do
    0..(total - 1)
    |> Enum.map(fn i -> if i == index, do: "●", else: "○" end)
    |> Enum.join(" ")
  end

  defp timer_elapsed_ms(opts) do
    cond do
      Keyword.has_key?(opts, :elapsed_ms) ->
        max(0, Keyword.get(opts, :elapsed_ms, 0))

      Keyword.has_key?(opts, :started_at) ->
        started = Keyword.get(opts, :started_at, 0)
        now = Keyword.get(opts, :now, System.system_time(:millisecond))
        max(0, now - started)

      true ->
        0
    end
  end

  defp pad2(n) when n < 10, do: "0#{n}"
  defp pad2(n), do: Integer.to_string(n)

  defp tree_expanded_set(%MapSet{} = set), do: set
  defp tree_expanded_set(list) when is_list(list), do: MapSet.new(list)
  defp tree_expanded_set(other), do: MapSet.new(List.wrap(other))

  defp flatten_tree(nodes, expanded, depth, indent) do
    Enum.flat_map(nodes, fn node ->
      id = tree_node_id(node)
      label = tree_node_label(node)
      children = tree_node_children(node)

      case children do
        children when is_list(children) and children != [] ->
          if MapSet.member?(expanded, id) do
            [
              {id, label, depth * indent, :expanded}
              | flatten_tree(children, expanded, depth + 1, indent)
            ]
          else
            [{id, label, depth * indent, :collapsed}]
          end

        _leaf ->
          [{id, label, depth * indent, :leaf}]
      end
    end)
  end

  defp tree_node_id(%{id: id}), do: id
  defp tree_node_id({id, _label}), do: id
  defp tree_node_id({id, _label, _children}), do: id
  defp tree_node_id(other), do: other

  defp tree_node_label(%{label: label}), do: to_string(label)
  defp tree_node_label({_id, label}), do: to_string(label)
  defp tree_node_label({_id, label, _children}), do: to_string(label)
  defp tree_node_label(other), do: to_string(other)

  defp tree_node_children(%{children: children}) when is_list(children), do: children
  defp tree_node_children({_id, _label, children}) when is_list(children), do: children
  defp tree_node_children(_other), do: []

  defp tree_selected_index(ids, selected) do
    case Enum.find_index(ids, &(&1 == selected)) do
      nil -> 0
      index -> index
    end
  end

  defp tree_toggle(rows, index, expanded) do
    case Enum.at(rows, index) do
      {id, _label, _depth, kind} when kind in [:expanded, :collapsed] ->
        new_expanded =
          if MapSet.member?(expanded, id) do
            MapSet.delete(expanded, id)
          else
            MapSet.put(expanded, id)
          end

        {:toggle, id, new_expanded}

      _leaf ->
        :ignore
    end
  end

  defp tree_enter(rows, index, expanded) do
    case Enum.at(rows, index) do
      {id, _label, _depth, :leaf} ->
        {:chosen, id}

      {_id, _label, _depth, kind} when kind in [:expanded, :collapsed] ->
        tree_toggle(rows, index, expanded)

      _miss ->
        :ignore
    end
  end

  defp spark_sample(values, nil), do: values

  defp spark_sample(_values, width) when is_integer(width) and width <= 0, do: []

  defp spark_sample(values, width) when is_integer(width) do
    count = length(values)

    cond do
      count == 0 ->
        []

      width == 1 ->
        [List.last(values)]

      count <= width ->
        values

      true ->
        Enum.map(0..(width - 1), fn i ->
          idx = div(i * (count - 1), width - 1)
          Enum.at(values, idx)
        end)
    end
  end

  defp spark_bounds(values, opts) do
    data_min = Enum.min(values)
    data_max = Enum.max(values)
    lo = Keyword.get(opts, :min, data_min)
    hi = Keyword.get(opts, :max, data_max)

    cond do
      hi > lo -> {lo * 1.0, hi * 1.0}
      true -> {lo * 1.0, lo * 1.0}
    end
  end

  defp spark_row(values, lo, hi) do
    bars = @spark_bars
    last = length(bars) - 1

    values
    |> Enum.map(fn value ->
      level =
        if hi == lo do
          div(last, 2)
        else
          ratio = (value - lo) / (hi - lo)
          round(clamp_ratio(ratio) * last)
        end

      Enum.at(bars, level)
    end)
    |> Enum.join()
  end

  defp spark_columns(values, lo, hi, height) do
    cols =
      Enum.map(values, fn value ->
        filled =
          if hi == lo do
            div(height, 2)
          else
            ratio = (value - lo) / (hi - lo)
            round(clamp_ratio(ratio) * height)
          end

        Enum.map(1..height, fn row ->
          # row 1 is the top
          from_bottom = height - row + 1
          if from_bottom <= filled, do: @filled, else: " "
        end)
      end)

    Enum.map(0..(height - 1), fn row ->
      cols |> Enum.map(&Enum.at(&1, row)) |> Enum.join()
    end)
  end

  defp form_state(state) when is_map(state) do
    %{
      fields: Map.get(state, :fields, []),
      values: Map.get(state, :values, %{}),
      errors: Map.get(state, :errors, %{}),
      focus: Map.get(state, :focus)
    }
  end

  defp form_state(state) when is_list(state) do
    form_state(%{
      fields: Keyword.get(state, :fields, []),
      values: Keyword.get(state, :values, %{}),
      errors: Keyword.get(state, :errors, %{}),
      focus: Keyword.get(state, :focus)
    })
  end

  defp form_field_id(%{id: id}), do: id
  defp form_field_id(field) when is_list(field), do: Keyword.fetch!(field, :id)
  defp form_field_id(other), do: other

  defp form_field_label(%{label: label}), do: to_string(label)
  defp form_field_label(field) when is_list(field), do: to_string(Keyword.get(field, :label, ""))
  defp form_field_label(%{id: id}), do: to_string(id)
  defp form_field_label(other), do: to_string(other)

  defp form_field_type(%{type: type}), do: type
  defp form_field_type(field) when is_list(field), do: Keyword.get(field, :type, :input)
  defp form_field_type(_), do: :input

  defp form_field_options(%{options: options}) when is_list(options), do: options
  defp form_field_options(field) when is_list(field), do: Keyword.get(field, :options, [])
  defp form_field_options(_), do: []

  defp form_render_control(:checkbox, _field, value, focused?) do
    checkbox(value == true, focused: focused?)
  end

  defp form_render_control(:radio, field, value, focused?) do
    options = form_field_options(field)
    selected = form_option_index(options, value)
    radio(options, selected: selected, focused: focused?)
  end

  # Form `:select` is a documented radio alias (no open/close state).
  defp form_render_control(:select, field, value, focused?) do
    form_render_control(:radio, field, value, focused?)
  end

  defp form_render_control(_input, _field, value, focused?) do
    input(value_to_string(value),
      focused: focused?,
      cursor: String.length(value_to_string(value))
    )
  end

  defp value_to_string(nil), do: ""
  defp value_to_string(value) when is_binary(value), do: value
  defp value_to_string(value), do: to_string(value)

  defp form_option_index(options, value) do
    case Enum.find_index(options, &form_option_match?(&1, value)) do
      nil -> 0
      index -> index
    end
  end

  defp form_option_match?({id, _label}, value), do: id == value
  defp form_option_match?(%{id: id}, value), do: id == value
  defp form_option_match?(other, value), do: other == value

  defp form_option_value({id, _label}), do: id
  defp form_option_value(%{id: id}), do: id
  defp form_option_value(other), do: other

  defp form_next_focus([], _focus, _dir), do: nil

  defp form_next_focus(ids, focus, dir) do
    count = length(ids)

    index =
      case Enum.find_index(ids, &(&1 == focus)) do
        nil -> 0
        i -> i
      end

    next =
      case dir do
        :next -> rem(index + 1, count)
        :prev -> rem(index - 1 + count, count)
      end

    Enum.at(ids, next)
  end

  # Enter submits unless the focused field is a text input (then it would conflict).
  # For input fields, parent can still call form_validate/2 or send a custom submit.
  defp form_submit_event?(fields, focus) do
    case Enum.find(fields, &(form_field_id(&1) == focus)) do
      nil -> true
      field -> form_field_type(field) != :input
    end
  end

  defp form_submit(fields, values) do
    case form_validate(fields, values) do
      {:ok, values} ->
        {:submit, values}

      {:error, errors} ->
        focus =
          fields
          |> Enum.map(&form_field_id/1)
          |> Enum.find(&Map.has_key?(errors, &1))

        {:invalid, errors, focus}
    end
  end

  defp form_control_event(event, fields, values, focus) do
    field = Enum.find(fields, &(form_field_id(&1) == focus))

    case field do
      nil ->
        :ignore

      field ->
        id = form_field_id(field)
        value = Map.get(values, id)

        case form_field_type(field) do
          :checkbox ->
            case checkbox_event(event, value == true) do
              {:toggle, new_value} -> {:change, id, new_value}
              :ignore -> :ignore
            end

          type when type in [:radio, :select] ->
            options = form_field_options(field)
            selected = form_option_index(options, value)

            case radio_event(event, selected, length(options)) do
              {:select, index} -> {:change, id, form_option_value(Enum.at(options, index))}
              {:chosen, index} -> {:change, id, form_option_value(Enum.at(options, index))}
              :ignore -> :ignore
            end

          :input ->
            cursor = String.length(value_to_string(value))

            case input_event(event, value_to_string(value), cursor) do
              {:edit, new_value, _cursor} -> {:change, id, new_value}
              {:submit, _value} -> form_submit(fields, values)
              :cancel -> :ignore
              :ignore -> :ignore
            end

          _other ->
            :ignore
        end
    end
  end

  defp form_field_error(field, value) do
    required? =
      case field do
        %{required: req} -> req
        field when is_list(field) -> Keyword.get(field, :required, false)
        _ -> false
      end

    blank? = value in [nil, "", false]

    cond do
      required? and blank? ->
        "required"

      true ->
        validate =
          case field do
            %{validate: fun} when is_function(fun, 1) -> fun
            field when is_list(field) -> Keyword.get(field, :validate)
            _ -> nil
          end

        case validate do
          fun when is_function(fun, 1) ->
            case fun.(value) do
              :ok -> nil
              {:error, message} -> to_string(message)
              _other -> nil
            end

          _nil ->
            nil
        end
    end
  end

  defp filter_file_entries(entries, nil), do: Enum.map(entries, &normalize_file_entry/1)
  defp filter_file_entries(entries, []), do: Enum.map(entries, &normalize_file_entry/1)

  defp filter_file_entries(entries, extensions) when is_list(extensions) do
    allowed =
      extensions
      |> Enum.map(&String.downcase/1)
      |> MapSet.new()

    entries
    |> Enum.map(&normalize_file_entry/1)
    |> Enum.filter(fn entry ->
      case file_entry_type(entry) do
        :dir -> true
        :file -> MapSet.member?(allowed, Path.extname(String.downcase(file_entry_name(entry))))
      end
    end)
  end

  defp normalize_file_entry(%{name: name, type: type} = entry)
       when type in [:file, :dir] and is_binary(name),
       do: entry

  defp normalize_file_entry(%{name: name} = entry) when is_binary(name),
    do: Map.put(entry, :type, :file)

  defp normalize_file_entry({name, type}) when type in [:file, :dir] and is_binary(name),
    do: %{name: name, type: type}

  defp normalize_file_entry(name) when is_binary(name), do: %{name: name, type: :file}

  defp normalize_file_entry(other), do: %{name: to_string(other), type: :file}

  defp file_entry_name(%{name: name}), do: name
  defp file_entry_name({name, _type}), do: name
  defp file_entry_name(name) when is_binary(name), do: name
  defp file_entry_name(other), do: to_string(other)

  defp file_entry_type(%{type: type}) when type in [:file, :dir], do: type
  defp file_entry_type({_name, type}) when type in [:file, :dir], do: type
  defp file_entry_type(_), do: :file

  defp file_entry_label(entry) do
    name = file_entry_name(entry)

    case file_entry_type(entry) do
      :dir -> name <> @dir_marker
      :file -> name
    end
  end
end
