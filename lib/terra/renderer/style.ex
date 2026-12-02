defmodule Terra.Renderer.Style do
  @moduledoc """
  Turns a style keyword list into ANSI SGR codes.

  Pure data, no IO. Styles are normalized to a fixed order (foreground, background,
  then attributes) so the same style always produces the same bytes, which is what
  makes renderer snapshots stable.

  Supported keys:

  - `:fg` / `:bg` with a named colour (`:black` .. `:white`, `:bright_*`), an
    integer `0..255` for the 256-colour palette, or an `{r, g, b}` triple
    (`0..255` each) for truecolor
  - `:bold`, `:dim`, `:italic`, `:underline`, `:reverse`

  Unknown keys and invalid values are ignored rather than raising, so a bad style
  cannot take down a frame.

  ## Downsampling

  `downsample/2` reduces a colour value to what a
  `Terra.Terminal.Capabilities` color depth can emit. Named colours always
  survive; RGB and palette indexes fall back through truecolor → 256 → 16 →
  dropped (`nil` for `:mono`).
  """

  alias Terra.Terminal.Capabilities

  @named %{
    black: 30,
    red: 31,
    green: 32,
    yellow: 33,
    blue: 34,
    magenta: 35,
    cyan: 36,
    white: 37,
    bright_black: 90,
    bright_red: 91,
    bright_green: 92,
    bright_yellow: 93,
    bright_blue: 94,
    bright_magenta: 95,
    bright_cyan: 96,
    bright_white: 97
  }

  @named_rgb %{
    black: {0, 0, 0},
    red: {205, 49, 49},
    green: {13, 188, 121},
    yellow: {229, 229, 16},
    blue: {36, 114, 200},
    magenta: {188, 63, 188},
    cyan: {17, 168, 205},
    white: {229, 229, 229},
    bright_black: {102, 102, 102},
    bright_red: {241, 76, 76},
    bright_green: {35, 209, 139},
    bright_yellow: {245, 245, 67},
    bright_blue: {59, 142, 234},
    bright_magenta: {214, 112, 214},
    bright_cyan: {41, 184, 219},
    bright_white: {255, 255, 255}
  }

  @attributes %{bold: 1, dim: 2, italic: 3, underline: 4, reverse: 7}

  @doc """
  Returns the SGR sequence for a style, or an empty binary when there is nothing to
  set.
  """
  @spec to_ansi(keyword) :: binary
  def to_ansi(style) when is_list(style) do
    codes =
      Enum.flat_map([foreground(style), background(style), attributes(style)], & &1)

    case codes do
      [] -> ""
      codes -> "\e[" <> Enum.join(codes, ";") <> "m"
    end
  end

  @doc "Returns a normalized, comparable key for a style."
  @spec normalize(keyword) :: binary
  def normalize(style) when is_list(style), do: to_ansi(style)

  @doc """
  Reduces a colour value to what `depth` (or a capabilities struct) can display.

  Returns `nil` when the colour should be dropped (mono terminal, or invalid).
  """
  @spec downsample(term, Capabilities.t() | Capabilities.color_depth()) :: term | nil
  def downsample(value, %Capabilities{color: depth}), do: downsample(value, depth)
  def downsample(nil, _depth), do: nil

  def downsample(value, :truecolor) do
    cond do
      named?(value) -> value
      rgb?(value) -> value
      ansi256?(value) -> value
      true -> nil
    end
  end

  def downsample(value, :ansi256) do
    cond do
      named?(value) -> value
      ansi256?(value) -> value
      rgb?(value) -> rgb_to_ansi256(value)
      true -> nil
    end
  end

  def downsample(value, :ansi) do
    cond do
      named?(value) -> value
      ansi256?(value) -> ansi256_to_named(value)
      rgb?(value) -> rgb_to_named(value)
      true -> nil
    end
  end

  def downsample(_value, :mono), do: nil
  def downsample(_value, _depth), do: nil

  @doc "Downsamples `:fg` / `:bg` entries in a style for the given capabilities."
  @spec downsample_style(keyword, Capabilities.t() | Capabilities.color_depth()) :: keyword
  def downsample_style(style, caps) when is_list(style) do
    Enum.flat_map(style, fn
      {key, value} when key in [:fg, :bg] ->
        case downsample(value, caps) do
          nil -> []
          reduced -> [{key, reduced}]
        end

      entry ->
        [entry]
    end)
  end

  defp foreground(style), do: colour(:fg, Keyword.get(style, :fg), 0)
  defp background(style), do: colour(:bg, Keyword.get(style, :bg), 10)

  defp colour(_key, nil, _offset), do: []

  defp colour(_key, {r, g, b}, offset)
       when is_integer(r) and r in 0..255 and is_integer(g) and g in 0..255 and
              is_integer(b) and b in 0..255 do
    ["#{38 + offset};2;#{r};#{g};#{b}"]
  end

  defp colour(:fg, value, _offset) when is_integer(value) and value in 0..255,
    do: ["38;5;#{value}"]

  defp colour(:bg, value, _offset) when is_integer(value) and value in 0..255,
    do: ["48;5;#{value}"]

  defp colour(_key, value, offset) when is_atom(value) do
    case Map.get(@named, value) do
      nil -> []
      code -> [Integer.to_string(code + offset)]
    end
  end

  defp colour(_key, _value, _offset), do: []

  defp attributes(style) do
    @attributes
    |> Enum.filter(fn {key, _code} -> Keyword.get(style, key) == true end)
    |> Enum.map(fn {_key, code} -> Integer.to_string(code) end)
  end

  defp named?(value) when is_atom(value), do: Map.has_key?(@named, value)
  defp named?(_value), do: false

  defp ansi256?(value) when is_integer(value) and value in 0..255, do: true
  defp ansi256?(_value), do: false

  defp rgb?({r, g, b})
       when is_integer(r) and r in 0..255 and is_integer(g) and g in 0..255 and
              is_integer(b) and b in 0..255,
       do: true

  defp rgb?(_value), do: false

  defp rgb_to_ansi256({r, g, b}) do
    if r == g and g == b do
      cond do
        r < 8 -> 16
        r > 248 -> 231
        true -> 232 + round((r - 8) / 247 * 24)
      end
    else
      16 + 36 * cube(r) + 6 * cube(g) + cube(b)
    end
  end

  defp cube(channel), do: round(channel / 255 * 5)

  defp ansi256_to_named(index) when index in 0..15 do
    Enum.at(
      [
        :black,
        :red,
        :green,
        :yellow,
        :blue,
        :magenta,
        :cyan,
        :white,
        :bright_black,
        :bright_red,
        :bright_green,
        :bright_yellow,
        :bright_blue,
        :bright_magenta,
        :bright_cyan,
        :bright_white
      ],
      index
    )
  end

  defp ansi256_to_named(index) when index in 16..231 do
    i = index - 16
    r = div(i, 36) * 51
    g = div(rem(i, 36), 6) * 51
    b = rem(i, 6) * 51
    rgb_to_named({r, g, b})
  end

  defp ansi256_to_named(index) when index in 232..255 do
    level = 8 + (index - 232) * 10
    rgb_to_named({level, level, level})
  end

  defp rgb_to_named({r, g, b}) do
    @named_rgb
    |> Enum.min_by(fn {_name, {nr, ng, nb}} ->
      (r - nr) * (r - nr) + (g - ng) * (g - ng) + (b - nb) * (b - nb)
    end)
    |> elem(0)
  end
end
