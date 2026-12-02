defmodule Terra.Theme do
  @moduledoc """
  A small color map that views read at render time.

  A theme is a plain map with four keys:

  | Key | Meaning |
  | --- | --- |
  | `:fg` | default foreground (nil means the terminal default) |
  | `:bg` | default background (nil means the terminal default) |
  | `:accent` | highlight color, used by `fg: :accent` |
  | `:border` | box border color, used by `Terra.View`'s borders |

  Values are the same as anywhere else: a named color (`:red`, `:bright_cyan`), a
  `0..255` palette index, an `{r, g, b}` truecolor triple, an adaptive pair
  (`{:adaptive, light, dark}`), or `nil` for "leave it to the terminal".

  Primitives read the map by using a key as a style value:

      text("hi", fg: :accent)
      box(content, border: :double)     # borders use :border

  `resolve_style/2` turns those tokens into concrete colors, drops a style entry
  when the theme has `nil` for it, picks adaptive light/dark from capabilities,
  and downsamples to the terminal's color depth. That is why the default theme
  changes nothing:

      Terra.Theme.default()
      #=> %{fg: nil, bg: nil, accent: :cyan, border: nil}
  """

  alias Terra.Renderer.Style
  alias Terra.Terminal.Capabilities

  @default %{fg: nil, bg: nil, accent: :cyan, border: nil}
  @tokens [:fg, :bg, :accent, :border]

  @type color ::
          atom
          | 0..255
          | {0..255, 0..255, 0..255}
          | {:adaptive, term, term}
          | nil

  @type t :: %{
          fg: color,
          bg: color,
          accent: color,
          border: color
        }

  @doc "The theme used when none is configured. Every token resolves to nothing."
  @spec default() :: t
  def default, do: @default

  @doc """
  Builds an adaptive colour that picks `light` or `dark` from the terminal
  background (`COLORFGBG` / capabilities). Unknown backgrounds use `dark`.
  """
  @spec adaptive(term, term) :: {:adaptive, term, term}
  def adaptive(light, dark), do: {:adaptive, light, dark}

  @doc "Fills in any missing keys from the default theme. Accepts a map, keyword, or nil."
  @spec normalize(t | keyword | nil) :: t
  def normalize(nil), do: @default
  def normalize(theme) when is_map(theme), do: Map.merge(@default, theme)
  def normalize(theme) when is_list(theme), do: Map.merge(@default, Map.new(theme))

  @doc "Reads one theme key."
  @spec get(t | keyword | nil, atom) :: term
  def get(theme, key), do: normalize(theme) |> Map.get(key)

  @doc """
  Resolves theme tokens in a style keyword list.

  An entry whose value is `:fg`, `:bg`, `:accent` or `:border` is replaced by that
  theme color; when the theme value is `nil` the entry is dropped. Adaptive colours
  are resolved from `caps.background`, then `:fg` / `:bg` values are downsampled
  to `caps.color`. Everything else passes through untouched.

  The two-argument form uses `Capabilities.full/0` (truecolor, dark), so existing
  headless tests keep their RGB / named colours unchanged.
  """
  @spec resolve_style(keyword, t | keyword | nil) :: keyword
  @spec resolve_style(keyword, t | keyword | nil, Capabilities.t()) :: keyword
  def resolve_style(style, theme), do: resolve_style(style, theme, Capabilities.full())

  def resolve_style(style, theme, %Capabilities{} = caps) when is_list(style) do
    theme = normalize(theme)

    style
    |> Enum.flat_map(fn
      {_key, nil} ->
        []

      {key, value} when value in @tokens ->
        case Map.get(theme, value) do
          nil -> []
          resolved -> [{key, resolve_color(resolved, caps)}]
        end

      {key, value} when key in [:fg, :bg] ->
        [{key, resolve_color(value, caps)}]

      entry ->
        [entry]
    end)
    |> Style.downsample_style(caps)
  end

  defp resolve_color({:adaptive, light, _dark}, %Capabilities{background: :light}), do: light
  defp resolve_color({:adaptive, _light, dark}, %Capabilities{}), do: dark
  defp resolve_color(value, _caps), do: value
end
