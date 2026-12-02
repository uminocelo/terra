defmodule Terra.Terminal.Capabilities do
  @moduledoc """
  Detects what the terminal can do so themes and styles can fall back cleanly.

  Detection is env-based (no DA1 round-trip): `COLORTERM`, `TERM`,
  `TERM_PROGRAM`, and `COLORFGBG`. Pass a map to `detect/1` in tests.

  ## Color depth

  | Depth | Meaning |
  | --- | --- |
  | `:truecolor` | 24-bit RGB (`38;2` / `48;2`) |
  | `:ansi256` | 256-colour palette (`38;5` / `48;5`) |
  | `:ansi` | 16 named colours |
  | `:mono` | no colour (styles drop `:fg` / `:bg`) |

  ## Background

  `:dark`, `:light`, or `:unknown`. Used by `Terra.Theme` adaptive colours
  (`{:adaptive, light, dark}`). Unknown backgrounds pick the dark variant.
  """

  @type color_depth :: :truecolor | :ansi256 | :ansi | :mono
  @type background :: :dark | :light | :unknown

  @type t :: %__MODULE__{
          color: color_depth(),
          background: background()
        }

  @enforce_keys [:color, :background]
  defstruct [:color, :background]

  @truecolor_programs ~w(iTerm.app WezTerm ghostty Apple_Terminal Alacritty vscode)

  @doc "Truecolor + dark background — the headless / test default."
  @spec full() :: t
  def full, do: %__MODULE__{color: :truecolor, background: :dark}

  @doc "Detects capabilities from the process environment (or an injected map)."
  @spec detect(map | [{binary, binary}]) :: t
  def detect(env \\ System.get_env())

  def detect(env) when is_list(env), do: detect(Map.new(env))

  def detect(env) when is_map(env) do
    %__MODULE__{
      color: detect_color(env),
      background: detect_background(env)
    }
  end

  @doc "Builds a capabilities struct. Unknown keys are ignored."
  @spec new(keyword | map) :: t
  def new(attrs) when is_list(attrs), do: new(Map.new(attrs))

  def new(attrs) when is_map(attrs) do
    %__MODULE__{
      color: Map.get(attrs, :color, :truecolor),
      background: Map.get(attrs, :background, :dark)
    }
  end

  defp detect_color(env) do
    colorterm = downcase(env_get(env, "COLORTERM"))
    term = env_get(env, "TERM")
    program = env_get(env, "TERM_PROGRAM")

    cond do
      term == "dumb" ->
        :mono

      colorterm in ["truecolor", "24bit"] ->
        :truecolor

      String.contains?(term, "truecolor") ->
        :truecolor

      program in @truecolor_programs ->
        :truecolor

      String.contains?(term, "256color") or String.contains?(term, "256colour") ->
        :ansi256

      String.contains?(term, "color") or String.contains?(term, "colour") ->
        :ansi

      true ->
        :ansi
    end
  end

  defp detect_background(env) do
    case env_get(env, "COLORFGBG") do
      "" ->
        :unknown

      value ->
        value
        |> String.split([";", ":"], trim: true)
        |> List.last()
        |> parse_bg()
    end
  end

  defp parse_bg(nil), do: :unknown

  defp parse_bg(segment) do
    case Integer.parse(String.trim(segment)) do
      {bg, _} when bg in 0..7 -> :dark
      {bg, _} when bg in 8..15 -> :light
      _other -> :unknown
    end
  end

  defp env_get(env, key) do
    case Map.get(env, key) do
      value when is_binary(value) -> value
      _other -> ""
    end
  end

  defp downcase(""), do: ""
  defp downcase(value), do: String.downcase(value)
end
