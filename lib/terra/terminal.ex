defmodule Terra.Terminal do
  @moduledoc """
  Owns the terminal while an app runs and gives it back on every exit path.

  ## The restore contract

  `enter/1` puts the terminal in raw mode, switches to the alternate screen
  (unless `screen: :inline`), hides the cursor, and enables bracketed paste and
  SGR mouse tracking. Optional `kitty_keyboard: true` pushes the Kitty keyboard
  protocol. From that point on, the terminal child process (`Terra.Terminal.Owner`)
  watches for every way out it can observe:

  - `exit/0` (also available as `restore/0`)
  - `:quit` or `:interrupt` handled by the runtime
  - a raised callback, by the runtime restoring and re-raising
  - the death of the process that called `enter/1` (monitored)
  - a linked process death or the owner terminating (both restore)

  Restoring means: reset attributes, show the cursor, reset cursor shape, leave
  the alternate screen (when used), disable Kitty / bracketed paste / mouse
  tracking, re-enable the tty `ISIG` flag, restore the previous device encoding,
  and return to cooked input mode. It is idempotent, so an extra `exit/0` after
  a crash is harmless.

  What cannot be observed: `:kill`, a VM crash, or `SIGINT` delivered from
  outside the terminal. Ctrl+C is handled as a byte (`{:interrupt}`) instead,
  which is why `enter/1` disables `ISIG`: raw mode as set up by OTP leaves it
  on, and with it on the tty swallows Ctrl+C without telling anyone.

  ## Inline mode

  Pass `screen: :inline` to skip the alternate screen so quit leaves prior
  scrollback visible (one-shot CLIs). Default remains `screen: :alt`.

  ## External programs / suspend

  `leave_for_external/0` and `resume_after_external/0` temporarily give the TTY
  back for `$EDITOR` or a shell suspend without stopping the owner. See
  `{:exec, …}` / `{:suspend, …}` on `Terra.Command`.

  ## Size

  Size comes from `:io.columns/1` and `:io.rows/1` on `:standard_error`, which
  is a real tty even when stdout is redirected. Fallbacks, in order:
  `COLUMNS`/`LINES`, then 80x24. See `Terra.Terminal.TTY.size_from_env/0`.

  ## Testing

  Pass a `:backend` implementing `Terra.Terminal.Backend` to exercise the flow
  without a TTY:

      Terra.Terminal.enter(backend: MyCaptureBackend)
  """

  alias Terra.Terminal.{ANSI, Capabilities, Owner, TTY}

  @type info :: Owner.info()

  @doc """
  Starts the terminal owner process.

  The calling process becomes the owner and is monitored, so its death restores
  the terminal. Options: `:backend` (default `Terra.Terminal.TTY`) and `:owner`.
  """
  @spec start(keyword) :: GenServer.on_start()
  def start(opts \\ []), do: Owner.start(opts)

  @doc """
  Takes the terminal: raw mode, alternate screen (unless inline), hidden cursor,
  bracketed paste, SGR mouse tracking, and optional Kitty keyboard protocol.

  Options:

  - `:backend` — `Terra.Terminal.Backend` implementation
  - `:owner` — process monitored for death (default: caller)
  - `:screen` — `:alt` (default) or `:inline` (no alt-screen buffer)
  - `:kitty_keyboard` — when `true`, push Kitty keyboard protocol on enter

  Returns `{:ok, info}` where `info.raw?` reports whether raw input mode was
  actually available, and `info.size` the terminal size in `{columns, rows}`.
  Calling `enter/1` twice returns the same info without doing anything twice.
  """
  @spec enter(keyword) :: {:ok, info} | {:error, term}
  def enter(opts \\ []), do: Owner.enter(opts)

  @doc "Restores the terminal and stops the owner. Safe to call when nothing is running."
  @spec exit() :: :ok
  def exit, do: Owner.exit()

  @doc "Alias for `exit/0`, for call sites that read better as a restore."
  @spec restore() :: :ok
  def restore, do: Owner.exit()

  @doc "Stops the owner, restoring the terminal first."
  @spec stop() :: :ok
  def stop, do: Owner.stop()

  @doc """
  Temporarily restores cooked mode so an external program can use the TTY.

  Returns `{:error, :busy}` when the TTY is already lent out. See
  `Terra.Terminal.Owner.leave_for_external/0`.
  """
  @spec leave_for_external() :: :ok | {:error, term}
  def leave_for_external, do: Owner.leave_for_external()

  @doc "Re-enters Terra's terminal modes after `leave_for_external/0`."
  @spec resume_after_external() :: :ok | {:error, term}
  def resume_after_external, do: Owner.resume_after_external()

  @doc "Returns terminal ownership info, or nil when no owner is running."
  @spec info() :: info | nil
  def info, do: Owner.info()

  @doc "Returns true when raw input mode is active."
  @spec raw?() :: boolean
  def raw?, do: match?(%{raw?: true}, info())

  @doc "Returns true when the terminal is currently held."
  @spec entered?() :: boolean
  def entered?, do: match?(%{entered?: true}, info())

  @doc """
  Writes raw bytes to the terminal.

  Prefer one call per frame: every call is a message to the owner process.
  """
  @spec write(iodata) :: :ok | {:error, term}
  def write(data), do: Owner.write(data)

  @doc "Returns the terminal size as `{columns, rows}`."
  @spec size() :: {pos_integer, pos_integer}
  def size do
    case Owner.size() do
      nil -> fallback_size()
      size -> size
    end
  end

  @doc "Returns the terminal width in columns."
  @spec columns() :: pos_integer
  def columns, do: size() |> elem(0)

  @doc "Returns the terminal height in rows."
  @spec rows() :: pos_integer
  def rows, do: size() |> elem(1)

  @doc "Enters (`true`) or leaves (`false`) the alternate screen."
  @spec alt_screen(boolean) :: :ok | {:error, term}
  def alt_screen(flag) when is_boolean(flag), do: write(ANSI.alt_screen(flag))

  @doc "Hides or shows the cursor."
  @spec cursor(:hide | :show) :: :ok | {:error, term}
  def cursor(flag) when flag in [:hide, :show], do: write(ANSI.cursor(flag))

  @doc "Hides the cursor."
  @spec hide_cursor() :: :ok | {:error, term}
  def hide_cursor, do: cursor(:hide)

  @doc "Shows the cursor."
  @spec show_cursor() :: :ok | {:error, term}
  def show_cursor, do: cursor(:show)

  @doc """
  Sets the cursor shape (`:block`, `:underline`, `:bar`, or `:default`).

  Best-effort DECSCUSR; unsupported terminals ignore the sequence.
  """
  @spec cursor_shape(:block | :underline | :bar | :default) :: :ok | {:error, term}
  def cursor_shape(shape) when shape in [:block, :underline, :bar, :default] do
    write(ANSI.cursor_shape(shape))
  end

  @doc """
  Sets the terminal window title via OSC 2.

  Best-effort; unsupported terminals ignore the sequence. BEL and ESC bytes in
  `title` are stripped so the sequence cannot be broken.
  """
  @spec window_title(binary) :: :ok | {:error, term}
  def window_title(title) when is_binary(title), do: write(ANSI.window_title(title))

  @doc "Resets all character attributes."
  @spec reset() :: :ok | {:error, term}
  def reset, do: write(ANSI.reset())

  @doc "Clears the screen. The renderer pairs this with `home/0` for a full redraw."
  @spec clear() :: :ok | {:error, term}
  def clear, do: write(ANSI.clear())

  @doc "Moves the cursor to the home position."
  @spec home() :: :ok | {:error, term}
  def home, do: write(ANSI.home())

  @doc "Moves the cursor to `row`/`col`, both 1-based."
  @spec move(pos_integer, pos_integer) :: :ok | {:error, term}
  def move(row, col), do: write(ANSI.move(row, col))

  @doc "Enables (`true`) or disables (`false`) bracketed paste mode."
  @spec bracketed_paste(boolean) :: :ok | {:error, term}
  def bracketed_paste(flag) when is_boolean(flag), do: write(ANSI.bracketed_paste(flag))

  @doc "Enables (`true`) or disables (`false`) SGR mouse tracking."
  @spec mouse_tracking(boolean) :: :ok | {:error, term}
  def mouse_tracking(flag) when is_boolean(flag), do: write(ANSI.mouse_tracking(flag))

  @doc "Enables (`true`) or disables (`false`) the Kitty keyboard protocol."
  @spec kitty_keyboard(boolean) :: :ok | {:error, term}
  def kitty_keyboard(flag) when is_boolean(flag), do: write(ANSI.kitty_keyboard(flag))

  @doc """
  Copies `text` to the terminal clipboard via OSC 52.

  Writes through the terminal owner, so a capture backend can assert the
  sequence in tests. Returns `{:error, reason}` when the write fails.
  """
  @spec copy(binary) :: :ok | {:error, term}
  def copy(text) when is_binary(text), do: write(ANSI.clipboard_copy(text))

  @doc """
  Detects terminal capabilities from the environment.

  See `Terra.Terminal.Capabilities`. Pass an env map in tests.
  """
  @spec capabilities() :: Capabilities.t()
  @spec capabilities(map | [{binary, binary}]) :: Capabilities.t()
  def capabilities(env \\ System.get_env()), do: Capabilities.detect(env)

  defp fallback_size do
    TTY.size() |> elem(1)
  end
end
