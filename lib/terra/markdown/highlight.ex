defmodule Terra.Markdown.Highlight do
  @moduledoc """
  Zero-dependency token styles for Markdown fenced code blocks.

  Built-in languages: `elixir`, `json`, and `text` (plain). Unknown languages
  fall back to a single green plain style. Pass a `:lexer` callback
  `(lang, code) -> [{binary, keyword}]` to `Terra.Markdown.to_view/2` to plug in
  another highlighter without adding Hex deps.
  """

  @elixir_keywords ~w(
    def defp defmodule defstruct defexception defprotocol defimpl defmacro
    defmacrop defdelegate defguard defguardp defoverridable
    do end after else rescue catch raise throw try receive
    case cond if unless with for fn when quote unquote unquote_splicing
    import require alias use super
    true false nil
  )

  @doc """
  Tokenizes `code` for `lang` into `{text, style}` spans (may include newlines).

  When `opts` includes `lexer: fun/2`, that function is called instead of the
  built-ins. Returning a binary is treated as a single plain span.
  """
  @spec tokens(binary, binary, keyword) :: [{binary, keyword}]
  def tokens(lang, code, opts \\ []) when is_binary(lang) and is_binary(code) do
    case Keyword.get(opts, :lexer) do
      fun when is_function(fun, 2) ->
        normalize_spans(fun.(lang, code))

      _other ->
        builtin(normalize_lang(lang), code)
    end
  end

  defp normalize_lang(lang), do: lang |> String.trim() |> String.downcase()

  defp normalize_spans(spans) when is_list(spans) do
    Enum.map(spans, fn
      {text, style} when is_binary(text) and is_list(style) -> {text, style}
      text when is_binary(text) -> {text, plain_style()}
    end)
  end

  defp normalize_spans(text) when is_binary(text), do: [{text, plain_style()}]
  defp normalize_spans(_other), do: [{"", plain_style()}]

  defp builtin("elixir", code), do: lex_elixir(code, [])
  defp builtin("ex", code), do: lex_elixir(code, [])
  defp builtin("exs", code), do: lex_elixir(code, [])
  defp builtin("json", code), do: lex_json(code, [])
  defp builtin("text", code), do: [{code, plain_style()}]
  defp builtin("", code), do: [{code, plain_style()}]
  defp builtin(_unknown, code), do: [{code, plain_style()}]

  defp plain_style, do: [fg: :green]

  defp lex_elixir("", acc), do: Enum.reverse(acc)

  defp lex_elixir(<<"#", rest::binary>>, acc) do
    {comment, rest} = take_until_newline(<<"#", rest::binary>>)
    lex_elixir(rest, [{comment, [fg: :bright_black]} | acc])
  end

  defp lex_elixir(<<"\"\"\"", rest::binary>>, acc) do
    {body, rest} = take_until(rest, "\"\"\"")
    lex_elixir(rest, [{"\"\"\"" <> body, [fg: :yellow]} | acc])
  end

  defp lex_elixir(<<"'''", rest::binary>>, acc) do
    {body, rest} = take_until(rest, "'''")
    lex_elixir(rest, [{"'''" <> body, [fg: :yellow]} | acc])
  end

  defp lex_elixir(<<"\"", rest::binary>>, acc) do
    {body, rest} = take_string(rest, ?")
    lex_elixir(rest, [{"\"" <> body, [fg: :yellow]} | acc])
  end

  defp lex_elixir(<<"'", rest::binary>>, acc) do
    {body, rest} = take_string(rest, ?')
    lex_elixir(rest, [{"'" <> body, [fg: :yellow]} | acc])
  end

  defp lex_elixir(<<":", rest::binary>> = full, acc) do
    case take_atom(rest) do
      {atom, rest} when atom != "" ->
        lex_elixir(rest, [{":" <> atom, [fg: :magenta]} | acc])

      _other ->
        {chunk, rest} = next_plain(full)
        lex_elixir(rest, [{chunk, plain_style()} | acc])
    end
  end

  defp lex_elixir(<<byte, _::binary>> = full, acc) when byte in ?0..?9 do
    {number, rest} = take_while(full, &number_char?/1)
    lex_elixir(rest, [{number, [fg: :cyan]} | acc])
  end

  defp lex_elixir(<<byte, _::binary>> = full, acc)
       when byte in ?a..?z or byte in ?A..?Z or byte == ?_ do
    {ident, rest} = take_while(full, &ident_char?/1)

    style =
      if ident in @elixir_keywords do
        [fg: :blue, bold: true]
      else
        plain_style()
      end

    lex_elixir(rest, [{ident, style} | acc])
  end

  defp lex_elixir(full, acc) do
    {chunk, rest} = next_plain(full)
    lex_elixir(rest, [{chunk, plain_style()} | acc])
  end

  defp lex_json("", acc), do: Enum.reverse(acc)

  defp lex_json(<<"\"", rest::binary>>, acc) do
    {body, rest} = take_string(rest, ?")
    string = "\"" <> body

    case String.trim_leading(rest) do
      <<":", _::binary>> ->
        lex_json(rest, [{string, [fg: :cyan]} | acc])

      _other ->
        lex_json(rest, [{string, [fg: :yellow]} | acc])
    end
  end

  defp lex_json(<<byte, _::binary>> = full, acc) when byte in ?0..?9 or byte == ?- do
    {number, rest} = take_while(full, &json_number_char?/1)
    lex_json(rest, [{number, [fg: :cyan]} | acc])
  end

  defp lex_json(<<"true", rest::binary>>, acc),
    do: lex_json(rest, [{"true", [fg: :magenta]} | acc])

  defp lex_json(<<"false", rest::binary>>, acc),
    do: lex_json(rest, [{"false", [fg: :magenta]} | acc])

  defp lex_json(<<"null", rest::binary>>, acc),
    do: lex_json(rest, [{"null", [fg: :magenta]} | acc])

  defp lex_json(full, acc) do
    {chunk, rest} = next_plain(full)
    lex_json(rest, [{chunk, plain_style()} | acc])
  end

  defp take_until_newline(bin) do
    case :binary.split(bin, "\n", [:global]) do
      [line] -> {line, ""}
      [line | rest] -> {line, "\n" <> Enum.join(rest, "\n")}
    end
  end

  defp take_until(bin, marker) do
    case :binary.split(bin, marker) do
      [body, rest] -> {body <> marker, rest}
      [body] -> {body, ""}
    end
  end

  defp take_string(bin, quote) do
    do_take_string(bin, quote, "")
  end

  defp do_take_string("", _quote, acc), do: {acc, ""}

  defp do_take_string(<<?\\, byte, rest::binary>>, quote, acc) when byte != nil do
    do_take_string(rest, quote, acc <> <<?\\, byte>>)
  end

  defp do_take_string(<<byte, rest::binary>>, quote, acc) when byte == quote do
    {acc <> <<quote>>, rest}
  end

  defp do_take_string(<<byte, rest::binary>>, quote, acc) do
    do_take_string(rest, quote, acc <> <<byte>>)
  end

  defp take_atom(bin) do
    case bin do
      <<"\"", rest::binary>> ->
        {body, rest} = take_string(rest, ?")
        {"\"" <> body, rest}

      _other ->
        take_while(bin, &atom_char?/1)
    end
  end

  defp take_while(bin, pred) do
    size =
      bin
      |> String.to_charlist()
      |> Enum.reduce_while(0, fn char, n ->
        if pred.(char), do: {:cont, n + byte_size(<<char::utf8>>)}, else: {:halt, n}
      end)

    {binary_part(bin, 0, size), binary_part(bin, size, byte_size(bin) - size)}
  end

  defp next_plain(<<>>), do: {"", ""}

  defp next_plain(<<"#", _::binary>> = bin),
    do: {binary_part(bin, 0, 1), binary_part(bin, 1, byte_size(bin) - 1)}

  defp next_plain(bin) do
    case String.next_grapheme(bin) do
      {g, rest} -> {g, rest}
      nil -> {bin, ""}
    end
  end

  defp ident_char?(c) when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in [?_, ??, ?!],
    do: true

  defp ident_char?(_), do: false

  defp atom_char?(c) when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in [?_, ?@], do: true
  defp atom_char?(_), do: false

  defp number_char?(c) when c in ?0..?9 or c in [?_, ?., ?x, ?X, ?b, ?B, ?o, ?O], do: true
  defp number_char?(_), do: false

  defp json_number_char?(c) when c in ?0..?9 or c in [?-, ?+, ?., ?e, ?E], do: true
  defp json_number_char?(_), do: false
end
