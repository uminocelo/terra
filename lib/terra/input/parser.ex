defmodule Terra.Input.Parser do
  @moduledoc """
  Turns raw terminal bytes into the runtime event union.

  Pure and stateless: `parse/2` consumes as much of the buffer as it can and
  returns the leftover bytes so a caller can prepend them to the next read. That
  leftover is the whole point: an arrow sequence, a multi-byte grapheme, an
  open bracketed-paste block, or a partial SGR mouse report split across two
  reads must not emit a false event, so a partial trailing sequence is kept,
  not guessed at.

  ## Events

      :up | :down | :left | :right | :home | :end | :page_up | :page_down
      | :delete | :enter | :tab | :backspace | :esc | :interrupt
      | {:char, grapheme} | {:ctrl, atom} | {:paste, text}
      | {:shift, :enter | :tab | nav_key} | {:alt, :enter | nav_key}
      | {:shift, {:char, grapheme}} | {:alt, {:char, grapheme}}
      | {:mouse, :click, button, row, col}
      | {:mouse, :wheel, direction, row, col}

  `nav_key` is `:up | :down | :left | :right | :home | :end | :page_up | :page_down`.
  Mouse `button` is `:left | :middle | :right`; wheel `direction` is `:up | :down`.
  `row` and `col` are 0-based cell coordinates (CSI reports 1-based; the parser
  subtracts 1 and clamps at 0).

  Shift-Tab is `{:shift, :tab}` (`CSI Z`, or Kitty/xterm encodings). Bracketed
  paste (`ESC [ 200 ~` … `ESC [ 201 ~`) emits one `{:paste, text}` for the whole
  body; incomplete paste is held until the end marker, and `flush: true` drops
  it instead of emitting the body as chars.

  Documented CSI keys: Home (`H` / `1~` / `7~`), End (`F` / `4~` / `8~`),
  Page Up (`5~`), Page Down (`6~`), Delete (`3~`). Shift+Enter is Kitty
  `ESC [ 13 ; 2 u` or xterm-style `ESC [ 27 ; 2 ; 13 ~`; Alt+Enter is Kitty
  `ESC [ 13 ; 3 u`, `ESC [ 27 ; 3 ; 13 ~`, or ESC+CR. Alt/Shift arrows and
  nav keys use `CSI 1 ; mod A` (and tilde forms with `; mod`). Alt+digit and
  other printable keys use ESC+byte, Kitty CSI-u, or `27;mod;code~`.

  ## Kitty keyboard protocol

  When the terminal has Kitty progressive enhancement enabled (`kitty_keyboard:
  true` on enter), unmodified keys may also arrive as CSI-u (`ESC [ code u`),
  e.g. `ESC [ 97 u` → `{:char, "a"}`, `ESC [ 13 u` → `:enter`. Ctrl-modified
  letters use modifier `5` (`ESC [ 97 ; 5 u` → `{:ctrl, :a}`). Legacy CSI paths
  keep working when Kitty is off; the parser accepts CSI-u either way.

  SGR mouse (`ESC [ < btn ; col ; row M` press / `m` release): click and wheel
  emit on press only; release is consumed and dropped. Button codes 0/1/2 are
  left/middle/right; 64/65 are wheel up/down (modifier bits masked out).

  Bytes that never form a documented event (an unknown CSI, an unsupported
  modifier combo, a byte that cannot start a UTF-8 grapheme) are dropped.
  A lone `ESC` is ambiguous: it might be the start of a CSI sequence, so the
  caller should hold it and re-parse with `flush: true` after a short timeout to
  get `:esc`.
  """

  import Bitwise, only: [&&&: 2]

  @esc 0x1B
  @csi_final_min 0x40
  @csi_final_max 0x7E
  @space 0x20
  @delete 0x7F
  @utf8_lead 0x80
  @paste_end "\e[201~"

  @type nav_key :: :up | :down | :left | :right | :home | :end | :page_up | :page_down
  @type mouse_button :: :left | :middle | :right

  @type event ::
          :up
          | :down
          | :left
          | :right
          | :home
          | :end
          | :page_up
          | :page_down
          | :delete
          | :enter
          | :tab
          | :backspace
          | :esc
          | :interrupt
          | {:char, String.t()}
          | {:ctrl, atom}
          | {:paste, String.t()}
          | {:shift, :enter | :tab | nav_key}
          | {:alt, :enter | nav_key}
          | {:shift, {:char, String.t()}}
          | {:alt, {:char, String.t()}}
          | {:mouse, :click, mouse_button, non_neg_integer, non_neg_integer}
          | {:mouse, :wheel, :up | :down, non_neg_integer, non_neg_integer}

  @doc """
  Parses every complete event in `buffer`.

  Returns `{events, rest}` where `rest` is the unparsed tail. With `flush: true`
  an incomplete tail is given up on instead of kept: a lone `ESC` becomes `:esc`,
  an open bracketed paste is dropped (not split into chars), and a truncated
  sequence is dropped.
  """
  @spec parse(binary, keyword) :: {[event], binary}
  def parse(buffer, opts \\ []) when is_binary(buffer) do
    do_parse(buffer, [], Keyword.get(opts, :flush, false))
  end

  defp do_parse(<<>>, events, _flush?), do: {Enum.reverse(events), ""}

  defp do_parse(<<@esc, rest::binary>> = buffer, events, flush?) do
    case parse_escape(rest, flush?) do
      {:event, event, tail} -> do_parse(tail, [event | events], flush?)
      {:unknown, tail} -> do_parse(tail, events, flush?)
      :incomplete -> {Enum.reverse(events), buffer}
    end
  end

  defp do_parse(<<0x0D, rest::binary>>, events, flush?),
    do: do_parse(rest, [:enter | events], flush?)

  defp do_parse(<<0x0A, rest::binary>>, events, flush?),
    do: do_parse(rest, [:enter | events], flush?)

  defp do_parse(<<0x09, rest::binary>>, events, flush?),
    do: do_parse(rest, [:tab | events], flush?)

  defp do_parse(<<0x08, rest::binary>>, events, flush?),
    do: do_parse(rest, [:backspace | events], flush?)

  defp do_parse(<<@delete, rest::binary>>, events, flush?),
    do: do_parse(rest, [:backspace | events], flush?)

  defp do_parse(<<0x03, rest::binary>>, events, flush?),
    do: do_parse(rest, [:interrupt | events], flush?)

  defp do_parse(<<byte, rest::binary>>, events, flush?) when byte >= 0x01 and byte <= 0x1A do
    do_parse(rest, [{:ctrl, ctrl_name(byte)} | events], flush?)
  end

  defp do_parse(<<0x00, rest::binary>>, events, flush?),
    do: do_parse(rest, [{:ctrl, :space} | events], flush?)

  defp do_parse(<<0x1C, rest::binary>>, events, flush?),
    do: do_parse(rest, [{:ctrl, :backslash} | events], flush?)

  defp do_parse(<<0x1D, rest::binary>>, events, flush?),
    do: do_parse(rest, [{:ctrl, :bracket_right} | events], flush?)

  defp do_parse(<<0x1E, rest::binary>>, events, flush?),
    do: do_parse(rest, [{:ctrl, :caret} | events], flush?)

  defp do_parse(<<0x1F, rest::binary>>, events, flush?),
    do: do_parse(rest, [{:ctrl, :underscore} | events], flush?)

  defp do_parse(<<byte, rest::binary>>, events, flush?) when byte >= @space and byte <= @delete do
    case extend(<<byte>>, rest, flush?) do
      {:ok, grapheme, tail} -> do_parse(tail, [{:char, grapheme} | events], flush?)
      :incomplete -> {Enum.reverse(events), <<byte>> <> rest}
    end
  end

  defp do_parse(<<byte, _::binary>> = buffer, events, flush?) when byte >= @utf8_lead do
    case decode_grapheme(buffer, flush?) do
      {:ok, grapheme, tail} -> do_parse(tail, [{:char, grapheme} | events], flush?)
      :incomplete -> {Enum.reverse(events), buffer}
      :invalid -> do_parse(binary_part(buffer, 1, byte_size(buffer) - 1), events, flush?)
    end
  end

  defp do_parse(<<_byte, rest::binary>>, events, flush?), do: do_parse(rest, events, flush?)

  defp parse_escape(<<>>, false), do: :incomplete
  defp parse_escape(<<>>, true), do: {:event, :esc, ""}
  defp parse_escape(<<"[", rest::binary>>, flush?), do: parse_csi(rest, flush?)
  defp parse_escape(<<"O", rest::binary>>, flush?), do: parse_ss3(rest, flush?)
  defp parse_escape(<<0x0D, rest::binary>>, _flush?), do: {:event, {:alt, :enter}, rest}

  defp parse_escape(<<byte, rest::binary>>, _flush?) when byte >= @space and byte <= ?~ do
    {:event, {:alt, {:char, <<byte>>}}, rest}
  end

  defp parse_escape(<<_other, rest::binary>>, _flush?), do: {:unknown, rest}

  defp parse_csi(rest, flush?), do: scan_csi(rest, <<>>, flush?)

  defp scan_csi(<<byte, tail::binary>>, params, flush?)
       when byte >= 0x20 and byte <= 0x3F do
    scan_csi(tail, <<params::binary, byte>>, flush?)
  end

  defp scan_csi(<<final, tail::binary>>, params, flush?)
       when final >= @csi_final_min and final <= @csi_final_max do
    case {params, final} do
      {"200", ?~} ->
        parse_paste(tail, flush?)

      _other ->
        case csi_event(params, final) do
          :unknown -> {:unknown, tail}
          event -> {:event, event, tail}
        end
    end
  end

  defp scan_csi(<<_byte, tail::binary>>, _params, _flush?), do: {:unknown, tail}
  defp scan_csi(<<>>, _params, false), do: :incomplete
  defp scan_csi(<<>>, _params, true), do: {:unknown, ""}

  # Body is raw text (may include CR/LF). Held until the end marker; flush drops
  # the open paste instead of emitting the body as individual char events.
  defp parse_paste(body, flush?) do
    case :binary.split(body, @paste_end) do
      [text, rest] ->
        {:event, {:paste, text}, rest}

      [_incomplete] when flush? ->
        {:unknown, ""}

      [_incomplete] ->
        :incomplete
    end
  end

  defp csi_event("", ?A), do: :up
  defp csi_event("", ?B), do: :down
  defp csi_event("", ?C), do: :right
  defp csi_event("", ?D), do: :left
  defp csi_event("", ?H), do: :home
  defp csi_event("", ?F), do: :end
  defp csi_event("", ?Z), do: {:shift, :tab}

  defp csi_event(<<"<", mouse::binary>>, final) when final in [?M, ?m],
    do: decode_sgr_mouse(mouse, final == ?M)

  defp csi_event(params, ?u), do: decode_csi_u(params)
  defp csi_event(params, ?~), do: decode_csi_tilde(params)

  defp csi_event(params, final) when final in [?A, ?B, ?C, ?D, ?H, ?F] do
    decode_csi_letter(params, final)
  end

  defp csi_event(_params, _final), do: :unknown

  defp decode_sgr_mouse(_params, false), do: :unknown

  defp decode_sgr_mouse(params, true) do
    case String.split(params, ";") do
      [btn_s, col_s, row_s] ->
        with {btn, ""} <- Integer.parse(btn_s),
             {col, ""} <- Integer.parse(col_s),
             {row, ""} <- Integer.parse(row_s) do
          mouse_press(btn, col, row)
        else
          _other -> :unknown
        end

      _other ->
        :unknown
    end
  end

  defp mouse_press(btn, col, row) do
    # Drop motion reports (bit 5) so 1002/1003-style moves never become clicks.
    if (btn &&& 0b00100000) != 0 do
      :unknown
    else
      row0 = max(row - 1, 0)
      col0 = max(col - 1, 0)
      # Clear shift/meta/ctrl modifier bits; keep button + wheel bit.
      base = btn &&& 0b11000011

      case base do
        0 -> {:mouse, :click, :left, row0, col0}
        1 -> {:mouse, :click, :middle, row0, col0}
        2 -> {:mouse, :click, :right, row0, col0}
        64 -> {:mouse, :wheel, :up, row0, col0}
        65 -> {:mouse, :wheel, :down, row0, col0}
        _other -> :unknown
      end
    end
  end

  defp decode_csi_u(params) do
    case String.split(params, ";") do
      [code_s] ->
        case Integer.parse(code_s) do
          {code, ""} -> decode_coded_key(code, :none)
          _other -> :unknown
        end

      [code_s, mod_s] ->
        with {code, ""} <- Integer.parse(code_s),
             {mod, ""} <- Integer.parse(mod_s) do
          decode_coded_key(code, modifier_kind(mod))
        else
          _other -> :unknown
        end

      [code_s, mod_s | _rest] ->
        # Kitty may append event-type fields; use code + modifiers only.
        with {code, ""} <- Integer.parse(code_s),
             {mod, ""} <- Integer.parse(mod_s) do
          decode_coded_key(code, modifier_kind(mod))
        else
          _other -> :unknown
        end

      _other ->
        :unknown
    end
  end

  defp decode_csi_tilde(params) do
    case String.split(params, ";") do
      [n] ->
        plain_tilde_key(n) || :unknown

      ["27", mod_s, code_s] ->
        with {mod, ""} <- Integer.parse(mod_s),
             {code, ""} <- Integer.parse(code_s) do
          decode_coded_key(code, modifier_kind(mod))
        else
          _other -> :unknown
        end

      [n, mod_s] ->
        with key when is_atom(key) <- plain_tilde_key(n),
             true <- key in [:home, :end, :page_up, :page_down],
             {mod, ""} <- Integer.parse(mod_s),
             kind when kind in [:shift, :alt] <- modifier_kind(mod) do
          {kind, key}
        else
          _other -> :unknown
        end

      _other ->
        :unknown
    end
  end

  defp plain_tilde_key("1"), do: :home
  defp plain_tilde_key("7"), do: :home
  defp plain_tilde_key("4"), do: :end
  defp plain_tilde_key("8"), do: :end
  defp plain_tilde_key("5"), do: :page_up
  defp plain_tilde_key("6"), do: :page_down
  defp plain_tilde_key("3"), do: :delete
  defp plain_tilde_key(_other), do: nil

  defp decode_csi_letter(params, final) do
    key = letter_key(final)

    case parse_cursor_mod(params) do
      kind when kind in [:shift, :alt] and key != nil -> {kind, key}
      _other -> :unknown
    end
  end

  defp letter_key(?A), do: :up
  defp letter_key(?B), do: :down
  defp letter_key(?C), do: :right
  defp letter_key(?D), do: :left
  defp letter_key(?H), do: :home
  defp letter_key(?F), do: :end
  defp letter_key(_other), do: nil

  # Cursor / home / end letter form: "1;2" (shift), "1;3" (alt).
  defp parse_cursor_mod(params) do
    case String.split(params, ";") do
      ["1", mod_s] ->
        case Integer.parse(mod_s) do
          {mod, ""} -> modifier_kind(mod)
          _other -> :unknown
        end

      _other ->
        :unknown
    end
  end

  # Kitty / xterm: modifier value is 1 + bitfield (2=Shift, 3=Alt, 5=Ctrl, …).
  defp modifier_kind(2), do: :shift
  defp modifier_kind(3), do: :alt
  defp modifier_kind(5), do: :ctrl
  defp modifier_kind(_other), do: :unknown

  defp decode_coded_key(13, :none), do: :enter
  defp decode_coded_key(9, :none), do: :tab
  defp decode_coded_key(27, :none), do: :esc
  defp decode_coded_key(127, :none), do: :backspace
  defp decode_coded_key(8, :none), do: :backspace

  defp decode_coded_key(code, :none) when code >= @space and code <= ?~ do
    {:char, <<code::utf8>>}
  end

  defp decode_coded_key(13, :shift), do: {:shift, :enter}
  defp decode_coded_key(13, :alt), do: {:alt, :enter}
  defp decode_coded_key(9, :shift), do: {:shift, :tab}

  defp decode_coded_key(code, :shift) when code >= @space and code <= ?~ do
    {:shift, {:char, <<code::utf8>>}}
  end

  defp decode_coded_key(code, :alt) when code >= @space and code <= ?~ do
    {:alt, {:char, <<code::utf8>>}}
  end

  defp decode_coded_key(code, :ctrl) when code >= ?a and code <= ?z do
    {:ctrl, String.to_atom(<<code>>)}
  end

  defp decode_coded_key(code, :ctrl) when code >= ?A and code <= ?Z do
    {:ctrl, String.to_atom(<<code + 32>>)}
  end

  defp decode_coded_key(_code, _kind), do: :unknown

  defp parse_ss3(<<>>, false), do: :incomplete
  defp parse_ss3(<<>>, true), do: {:unknown, ""}

  defp parse_ss3(<<final, tail::binary>>, _flush?) do
    case final do
      ?A -> {:event, :up, tail}
      ?B -> {:event, :down, tail}
      ?C -> {:event, :right, tail}
      ?D -> {:event, :left, tail}
      ?H -> {:event, :home, tail}
      ?F -> {:event, :end, tail}
      _other -> {:unknown, tail}
    end
  end

  defp ctrl_name(byte), do: String.to_atom(<<?a + byte - 1>>)

  defp decode_grapheme(buffer, flush?) do
    case :unicode.characters_to_binary(buffer, :utf8, :utf8) do
      valid when is_binary(valid) -> first_grapheme(valid, buffer, flush?)
      {:incomplete, valid, _rest} -> first_grapheme(valid, buffer, flush?)
      {:error, _valid, _rest} -> :invalid
    end
  end

  defp first_grapheme("", _buffer, true), do: :invalid
  defp first_grapheme("", _buffer, false), do: :incomplete

  defp first_grapheme(valid, buffer, flush?) do
    {grapheme, rest_valid} = String.next_grapheme(valid)
    consumed = byte_size(valid) - byte_size(rest_valid)
    rest = binary_part(buffer, consumed, byte_size(buffer) - consumed)
    extend(grapheme, rest, flush?)
  end

  defp extend(grapheme, "", _flush?), do: {:ok, grapheme, ""}

  defp extend(grapheme, <<byte, _::binary>> = rest, flush?) when byte >= @utf8_lead do
    case decode_codepoint(rest) do
      {:ok, codepoint, tail} ->
        if combining?(codepoint) do
          extend(grapheme <> <<codepoint::utf8>>, tail, flush?)
        else
          {:ok, grapheme, rest}
        end

      :incomplete ->
        if flush?, do: {:ok, grapheme, rest}, else: :incomplete

      :invalid ->
        {:ok, grapheme, rest}
    end
  end

  defp extend(grapheme, rest, _flush?), do: {:ok, grapheme, rest}

  defp decode_codepoint(<<byte, _::binary>> = binary) do
    case utf8_length(byte) do
      :invalid ->
        :invalid

      length ->
        if byte_size(binary) < length do
          :incomplete
        else
          candidate = binary_part(binary, 0, length)
          tail = binary_part(binary, length, byte_size(binary) - length)

          case candidate do
            <<codepoint::utf8>> -> {:ok, codepoint, tail}
            _other -> :invalid
          end
        end
    end
  end

  defp utf8_length(byte) when byte in 0xC2..0xDF, do: 2
  defp utf8_length(byte) when byte in 0xE0..0xEF, do: 3
  defp utf8_length(byte) when byte in 0xF0..0xF4, do: 4
  defp utf8_length(_byte), do: :invalid

  defp combining?(codepoint) do
    codepoint in 0x0300..0x036F or
      codepoint in 0x1AB0..0x1AFF or
      codepoint in 0x1DC0..0x1DFF or
      codepoint in 0x20D0..0x20FF or
      codepoint in 0xFE00..0xFE0F or
      codepoint in 0xFE20..0xFE2F or
      codepoint in [0x200C, 0x200D]
  end
end
