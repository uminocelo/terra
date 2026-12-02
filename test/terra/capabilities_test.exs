defmodule Terra.Terminal.CapabilitiesTest do
  use ExUnit.Case, async: true

  alias Terra.Renderer.Style
  alias Terra.Terminal.Capabilities
  alias Terra.Theme

  describe "detect/1" do
    test "COLORTERM truecolor wins" do
      caps = Capabilities.detect(%{"COLORTERM" => "truecolor", "TERM" => "xterm"})
      assert caps.color == :truecolor
    end

    test "24bit COLORTERM is truecolor" do
      assert Capabilities.detect(%{"COLORTERM" => "24bit"}).color == :truecolor
    end

    test "256color TERM falls back to ansi256" do
      assert Capabilities.detect(%{"TERM" => "xterm-256color"}).color == :ansi256
    end

    test "plain color TERM is 16-colour ansi" do
      assert Capabilities.detect(%{"TERM" => "xterm-color"}).color == :ansi
    end

    test "dumb TERM is mono" do
      assert Capabilities.detect(%{"TERM" => "dumb"}).color == :mono
    end

    test "known TERM_PROGRAM values are truecolor" do
      assert Capabilities.detect(%{"TERM_PROGRAM" => "iTerm.app", "TERM" => "xterm"}).color ==
               :truecolor
    end

    test "COLORFGBG picks dark and light backgrounds" do
      assert Capabilities.detect(%{"COLORFGBG" => "15;0"}).background == :dark
      assert Capabilities.detect(%{"COLORFGBG" => "0;15"}).background == :light
      assert Capabilities.detect(%{}).background == :unknown
    end
  end

  describe "Style.downsample/2" do
    test "truecolor keeps RGB and palette indexes" do
      assert Style.downsample({255, 128, 0}, :truecolor) == {255, 128, 0}
      assert Style.downsample(208, :truecolor) == 208
      assert Style.downsample(:red, :truecolor) == :red
    end

    test "ansi256 converts RGB into the cube / grey ramp" do
      assert Style.downsample({255, 255, 255}, :ansi256) == 231
      assert is_integer(Style.downsample({255, 128, 0}, :ansi256))
      assert Style.downsample({255, 128, 0}, :ansi256) in 16..231
    end

    test "ansi maps RGB and palette indexes to named colours" do
      assert Style.downsample(:cyan, :ansi) == :cyan
      assert Style.downsample(1, :ansi) == :red

      assert Style.downsample({255, 0, 0}, :ansi) in [
               :red,
               :bright_red,
               :yellow,
               :bright_yellow,
               :magenta,
               :bright_magenta
             ]
    end

    test "mono drops colour" do
      assert Style.downsample(:red, :mono) == nil
      assert Style.downsample({1, 2, 3}, :mono) == nil
    end

    test "to_ansi emits truecolor SGR for RGB triples" do
      assert Style.to_ansi(fg: {255, 128, 0}) == "\e[38;2;255;128;0m"
      assert Style.to_ansi(bg: {0, 0, 0}) == "\e[48;2;0;0;0m"
    end
  end

  describe "Theme adaptive colours" do
    test "adaptive/2 builds the tagged pair" do
      assert Theme.adaptive(:black, :white) == {:adaptive, :black, :white}
    end

    test "resolve_style picks light or dark from capabilities" do
      theme = %{accent: Theme.adaptive(:black, :white)}

      light = Capabilities.new(color: :truecolor, background: :light)
      dark = Capabilities.new(color: :truecolor, background: :dark)
      unknown = Capabilities.new(color: :truecolor, background: :unknown)

      assert Theme.resolve_style([fg: :accent], theme, light) == [fg: :black]
      assert Theme.resolve_style([fg: :accent], theme, dark) == [fg: :white]
      assert Theme.resolve_style([fg: :accent], theme, unknown) == [fg: :white]
    end

    test "resolve_style downsamples RGB when the terminal is ansi256" do
      caps = Capabilities.new(color: :ansi256, background: :dark)
      style = Theme.resolve_style([fg: {255, 128, 0}], %{}, caps)

      assert [{:fg, index}] = style
      assert index in 0..255
      refute match?({_, _, _}, index)
    end

    test "resolve_style drops colours on mono terminals" do
      caps = Capabilities.new(color: :mono, background: :dark)
      assert Theme.resolve_style([fg: :red, bold: true], %{}, caps) == [bold: true]
    end
  end
end
