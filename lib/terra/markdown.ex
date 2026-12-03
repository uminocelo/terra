defmodule Terra.Markdown do
  @moduledoc """
  Turns a small Markdown subset into a `Terra.View` tree.

  Zero-dependency and intentionally limited: enough for model replies in a chat
  TUI, not a full CommonMark implementation. Supported:

  - headings `#` … `######`
  - paragraphs with inline `**bold**`, `*italic*`, and `` `code` ``
  - unordered lists (`-` / `*`)
  - block quotes (`>`)
  - fenced code blocks (` ``` `) with optional syntax highlighting

  Links and images are rendered as their visible text.

  ## Syntax highlighting

  Fenced blocks for `elixir` / `ex` / `exs`, `json`, and `text` get distinct
  token styles via `Terra.Markdown.Highlight`. Unknown languages stay a plain
  green code block. Pass `lexer: fun/2` to `to_view/2` for a custom highlighter
  (`fun.(lang, code)` → `[{text, style}]`).

      Terra.Markdown.to_view("# Hi\\n\\nHello **world**")
      #=> vstack of styled text rows
  """

  alias Terra.Markdown.Highlight
  alias Terra.View

  @doc """
  Renders Markdown `source` as a vertical stack of view rows.

  Options:

  - `:gap` — vertical gap between blocks (default `0`)
  - `:lexer` — `(lang, code) -> [{binary, keyword}]` highlighter callback
  """
  @spec to_view(binary, keyword) :: View.t()
  def to_view(source, opts \\ []) when is_binary(source) do
    gap = Keyword.get(opts, :gap, 0)

    source
    |> parse_blocks()
    |> Enum.map(&block_to_view(&1, opts))
    |> View.vstack(gap: gap)
  end

  @doc "Parses `source` into a list of block maps for inspection/tests."
  @spec parse_blocks(binary) :: [map]
  def parse_blocks(source) when is_binary(source) do
    source
    |> String.replace("\r\n", "\n")
    |> String.split("\n")
    |> do_parse([])
    |> Enum.reverse()
  end

  defp do_parse([], acc), do: acc

  defp do_parse([line | rest], acc) do
    cond do
      String.trim(line) == "" ->
        do_parse(rest, acc)

      fence?(line) ->
        {code_lines, after_block} = take_until_fence(rest, [])
        lang = fence_lang(line)

        do_parse(after_block, [
          %{type: :code, lang: lang, text: Enum.join(code_lines, "\n")} | acc
        ])

      match = Regex.run(~r/^(\#{1,6})\s+(.*)$/, line) ->
        [_, hashes, text] = match
        do_parse(rest, [%{type: :heading, level: String.length(hashes), text: text} | acc])

      String.starts_with?(String.trim_leading(line), "> ") or String.trim(line) == ">" ->
        {quote_lines, after_block} = take_quote([line | rest], [])
        text = quote_lines |> Enum.map(&strip_quote/1) |> Enum.join("\n")
        do_parse(after_block, [%{type: :quote, text: text} | acc])

      list_item?(line) ->
        {items, after_block} = take_list([line | rest], [])
        do_parse(after_block, [%{type: :list, items: items} | acc])

      true ->
        {para_lines, after_block} = take_paragraph([line | rest], [])
        text = Enum.join(para_lines, " ")
        do_parse(after_block, [%{type: :paragraph, text: text} | acc])
    end
  end

  defp fence?(line), do: String.starts_with?(String.trim_leading(line), "```")

  defp fence_lang(line) do
    line
    |> String.trim()
    |> String.trim_leading("```")
    |> String.trim()
  end

  defp take_until_fence([], acc), do: {Enum.reverse(acc), []}

  defp take_until_fence([line | rest], acc) do
    if fence?(line) do
      {Enum.reverse(acc), rest}
    else
      take_until_fence(rest, [line | acc])
    end
  end

  defp take_quote([], acc), do: {Enum.reverse(acc), []}

  defp take_quote([line | rest], acc) do
    trimmed = String.trim_leading(line)

    if String.starts_with?(trimmed, ">") do
      take_quote(rest, [line | acc])
    else
      {Enum.reverse(acc), [line | rest]}
    end
  end

  defp strip_quote(line) do
    trimmed = String.trim_leading(line)

    cond do
      String.starts_with?(trimmed, "> ") -> String.replace_prefix(trimmed, "> ", "")
      trimmed == ">" -> ""
      true -> trimmed
    end
  end

  defp list_item?(line) do
    trimmed = String.trim_leading(line)
    String.match?(trimmed, ~r/^[-*]\s+/)
  end

  defp take_list([], acc), do: {Enum.reverse(acc), []}

  defp take_list([line | rest], acc) do
    if list_item?(line) do
      item =
        line
        |> String.trim_leading()
        |> String.replace(~r/^[-*]\s+/, "")

      take_list(rest, [item | acc])
    else
      {Enum.reverse(acc), [line | rest]}
    end
  end

  defp take_paragraph([], acc), do: {Enum.reverse(acc), []}

  defp take_paragraph([line | rest], acc) do
    cond do
      String.trim(line) == "" ->
        {Enum.reverse(acc), rest}

      fence?(line) or list_item?(line) or heading_line?(line) or quote_line?(line) ->
        {Enum.reverse(acc), [line | rest]}

      true ->
        take_paragraph(rest, [line | acc])
    end
  end

  defp heading_line?(line), do: String.match?(line, ~r/^\#{1,6}\s+/)
  defp quote_line?(line), do: String.starts_with?(String.trim_leading(line), ">")

  defp block_to_view(%{type: :heading, level: level, text: text}, _opts) do
    style =
      case level do
        1 -> [bold: true, fg: :accent]
        2 -> [bold: true]
        _ -> [underline: true]
      end

    View.text(text, style)
  end

  defp block_to_view(%{type: :paragraph, text: text}, _opts) do
    View.text(inline_spans(text), wrap: :word)
  end

  defp block_to_view(%{type: :list, items: items}, _opts) do
    items
    |> Enum.map(fn item ->
      View.text([{"• ", []}] ++ inline_spans(item), wrap: :word)
    end)
    |> View.vstack()
  end

  defp block_to_view(%{type: :quote, text: text}, _opts) do
    text
    |> String.split("\n")
    |> Enum.map(fn line ->
      View.text([{"│ ", [fg: :bright_black]}] ++ inline_spans(line), wrap: :word)
    end)
    |> View.vstack()
  end

  defp block_to_view(%{type: :code, lang: lang, text: text}, opts) do
    text
    |> then(&Highlight.tokens(lang, &1, opts))
    |> spans_to_lines()
    |> Enum.map(fn
      [] -> View.text("", fg: :green)
      line_spans -> View.text(line_spans)
    end)
    |> View.vstack()
    |> then(&View.box(&1, border: :rounded, padding: 0))
  end

  defp spans_to_lines(spans) do
    {lines, current} =
      Enum.reduce(spans, {[], []}, fn {text, style}, {lines, current} ->
        parts = String.split(text, "\n")

        case parts do
          [only] ->
            {lines, append_span(current, only, style)}

          [first | rest] ->
            completed = [append_span(current, first, style) | lines]
            {more, last} = split_tail_lines(rest, style)
            {more ++ completed, last}
        end
      end)

    Enum.reverse([current | lines])
  end

  defp split_tail_lines([], _style), do: {[], []}

  defp split_tail_lines(parts, style) do
    {last, middles} = List.pop_at(parts, -1)

    more =
      Enum.map(middles, fn part ->
        if part == "", do: [], else: [{part, style}]
      end)

    last_spans = if last == "", do: [], else: [{last, style}]
    {Enum.reverse(more), last_spans}
  end

  defp append_span(current, "", _style), do: current
  defp append_span(current, text, style), do: current ++ [{text, style}]

  defp inline_spans(text) when is_binary(text) do
    do_inline(text, [])
  end

  defp do_inline("", acc), do: Enum.reverse(acc)

  defp do_inline(text, acc) do
    cond do
      match = Regex.run(~r/^`([^`]+)`/, text) ->
        [full, code] = match
        rest = String.replace_prefix(text, full, "")
        do_inline(rest, [{code, [fg: :green]} | acc])

      match = Regex.run(~r/^\*\*([^*]+)\*\*/, text) ->
        [full, bold] = match
        rest = String.replace_prefix(text, full, "")
        do_inline(rest, [{bold, [bold: true]} | acc])

      match = Regex.run(~r/^\*([^*]+)\*/, text) ->
        [full, italic] = match
        rest = String.replace_prefix(text, full, "")
        do_inline(rest, [{italic, [italic: true]} | acc])

      match = Regex.run(~r/^\[([^\]]+)\]\([^)]+\)/, text) ->
        [full, label] = match
        rest = String.replace_prefix(text, full, "")
        do_inline(rest, [{label, [underline: true, fg: :cyan]} | acc])

      true ->
        {chunk, rest} = next_plain(text)
        do_inline(rest, [{chunk, []} | acc])
    end
  end

  defp next_plain(text) do
    case Regex.run(~r/^(.*?)(\*\*|\*|`|\[|$)/s, text) do
      [_, "", ""] ->
        {text, ""}

      [_, "", _marker] ->
        # Leading marker that did not match a span — emit one grapheme and continue.
        {g, rest} = String.next_grapheme(text) || {text, ""}
        {g, rest}

      [_, plain, _marker] when plain != "" ->
        {plain, String.replace_prefix(text, plain, "")}

      _other ->
        {text, ""}
    end
  end
end
