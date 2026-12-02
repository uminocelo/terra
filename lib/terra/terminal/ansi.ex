defmodule Terra.Terminal.ANSI do
  @moduledoc """
  ANSI escape sequences Terra emits.

  Pure data, no IO. `Terra.Terminal` turns these into writes; the terminal owner
  uses them for the restore sequence.
  """

  @doc "Enters (`true`) or leaves (`false`) the alternate screen buffer."
  @spec alt_screen(boolean) :: binary
  def alt_screen(true), do: "\e[?1049h"
  def alt_screen(false), do: "\e[?1049l"

  @doc "Hides or shows the cursor."
  @spec cursor(:hide | :show) :: binary
  def cursor(:hide), do: "\e[?25l"
  def cursor(:show), do: "\e[?25h"

  @doc "Resets all character attributes."
  @spec reset() :: binary
  def reset, do: "\e[0m"

  @doc "Clears the screen."
  @spec clear() :: binary
  def clear, do: "\e[2J"

  @doc "Moves the cursor to the home position."
  @spec home() :: binary
  def home, do: "\e[H"

  @doc "Moves the cursor to `row`/`col`, both 1-based."
  @spec move(pos_integer, pos_integer) :: binary
  def move(row, col), do: "\e[#{row};#{col}H"

  @doc "Enables (`true`) or disables (`false`) bracketed paste mode."
  @spec bracketed_paste(boolean) :: binary
  def bracketed_paste(true), do: "\e[?2004h"
  def bracketed_paste(false), do: "\e[?2004l"

  @doc """
  Enables (`true`) or disables (`false`) SGR mouse tracking.

  Enable sends basic reporting then SGR (`1000h` + `1006h`); disable reverses
  that order (`1006l` + `1000l`).
  """
  @spec mouse_tracking(boolean) :: binary
  def mouse_tracking(true), do: "\e[?1000h\e[?1006h"
  def mouse_tracking(false), do: "\e[?1006l\e[?1000l"

  @doc """
  OSC 52 sequence that asks the terminal to set the clipboard to `text`.

  The payload is base64-encoded. Many terminals require the sequence to reach
  them over a trusted channel; headless tests assert the bytes via a capture
  backend.
  """
  @spec clipboard_copy(binary) :: binary
  def clipboard_copy(text) when is_binary(text) do
    "\e]52;c;" <> Base.encode64(text) <> "\a"
  end
end
