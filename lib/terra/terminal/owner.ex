defmodule Terra.Terminal.Owner do
  @moduledoc """
  Process that owns the terminal for the lifetime of an application.

  It enters raw mode, optional alternate screen, bracketed paste, SGR mouse
  tracking, and optional Kitty keyboard protocol on `enter/1`, and it restores
  on every path it can observe:

  - an explicit `exit/0`
  - the death of the process that started it (monitored)
  - a linked process death (exits are trapped)
  - its own termination through `terminate/2` (`:kill` excluded)

  Restore is idempotent: the escape sequence and the tty flags are only written
  while the terminal is actually held.

  ## Inline screen

  Pass `screen: :inline` to skip the alternate screen buffer so quit leaves
  scrollback visible. Default remains `screen: :alt`.

  ## External programs

  `leave_for_external/0` tears modes down and returns to cooked input without
  stopping the owner; `resume_after_external/0` re-enters. Used by
  `{:exec, …}` / `{:suspend, …}` so `$EDITOR` round-trips restore cleanly.
  A second leave while already external returns `{:error, :busy}`.
  """

  use GenServer

  alias Terra.Terminal.ANSI

  @name __MODULE__
  @timeout 5_000

  defstruct backend: Terra.Terminal.TTY,
            owner: nil,
            monitor: nil,
            entered?: false,
            external?: false,
            raw?: false,
            terminal?: false,
            isig?: false,
            encoding: nil,
            screen: :alt,
            kitty_keyboard?: false,
            size: {80, 24}

  @type info :: %{
          size: {pos_integer, pos_integer},
          raw?: boolean,
          terminal?: boolean,
          entered?: boolean,
          screen: :alt | :inline,
          kitty_keyboard?: boolean,
          external?: boolean,
          real_tty?: boolean
        }

  @spec start(keyword) :: GenServer.on_start()
  def start(opts \\ []) do
    opts = Keyword.put_new_lazy(opts, :owner, fn -> self() end)

    case whereis() do
      nil -> GenServer.start(__MODULE__, opts, name: @name)
      pid -> {:ok, pid}
    end
  end

  @spec whereis() :: pid | nil
  def whereis do
    case GenServer.whereis(@name) do
      pid when is_pid(pid) -> pid
      _other -> nil
    end
  end

  @doc "Starts the owner when needed, then takes the terminal."
  @spec enter(keyword) :: {:ok, info} | {:error, term}
  def enter(opts \\ []) do
    case ensure_started(opts) do
      {:ok, pid} -> call_or({:enter, opts}, pid, {:error, :not_running})
      {:error, reason} -> {:error, reason}
    end
  end

  defp ensure_started(opts) do
    case whereis() do
      nil -> start(opts)
      pid -> {:ok, pid}
    end
  end

  @doc "Restores the terminal and stops the owner. Safe to call twice."
  @spec exit() :: :ok
  def exit do
    case whereis() do
      nil -> :ok
      pid -> call_or(:exit, pid, :ok)
    end
  end

  @doc "Stops the owner, restoring the terminal first."
  @spec stop() :: :ok
  def stop do
    exit()
  end

  @doc """
  Leaves raw mode and terminal modes so an external program can use the TTY.

  Keeps the owner alive. Call `resume_after_external/0` when the program exits.
  Returns `{:error, :busy}` when already lent out.
  """
  @spec leave_for_external() :: :ok | {:error, term}
  def leave_for_external do
    case whereis() do
      nil -> {:error, :not_running}
      pid -> call_or(:leave_for_external, pid, {:error, :not_running})
    end
  end

  @doc "Re-enters raw mode and terminal modes after `leave_for_external/0`."
  @spec resume_after_external() :: :ok | {:error, term}
  def resume_after_external do
    case whereis() do
      nil -> {:error, :not_running}
      pid -> call_or(:resume_after_external, pid, {:error, :not_running})
    end
  end

  @spec write(iodata) :: :ok | {:error, term}
  def write(data) do
    case whereis() do
      nil -> Terra.Terminal.TTY.write(data)
      pid -> call_or({:write, data}, pid, :ok)
    end
  end

  @spec info() :: info | nil
  def info do
    case whereis() do
      nil -> nil
      pid -> call_or(:info, pid, nil)
    end
  end

  @spec size() :: {pos_integer, pos_integer} | nil
  def size do
    case info() do
      %{size: size} -> size
      _other -> nil
    end
  end

  defp call_or(message, pid, fallback) do
    GenServer.call(pid, message, @timeout)
  catch
    :exit, _reason -> fallback
  end

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)

    owner = Keyword.get(opts, :owner, self())
    backend = Keyword.get(opts, :backend, Terra.Terminal.TTY)
    monitor = if is_pid(owner) and owner != self(), do: Process.monitor(owner)

    {:ok, %__MODULE__{owner: owner, backend: backend, monitor: monitor}}
  end

  @impl true
  def handle_call({:enter, _opts}, _from, %__MODULE__{entered?: true} = state) do
    {:reply, {:ok, info(state)}, state}
  end

  def handle_call({:enter, opts}, _from, state) do
    state
    |> Map.put(:screen, screen_opt(opts))
    |> Map.put(:kitty_keyboard?, kitty_opt(opts))
    |> do_enter()
    |> case do
      {:ok, state} -> {:reply, {:ok, info(state)}, state}
      {:error, reason, state} -> {:reply, {:error, reason}, state}
    end
  end

  def handle_call(:exit, _from, state) do
    {:stop, :normal, :ok, do_restore(state)}
  end

  def handle_call(:leave_for_external, _from, state) do
    case do_leave_external(state) do
      {:ok, state} -> {:reply, :ok, state}
      {:error, reason, state} -> {:reply, {:error, reason}, state}
    end
  end

  def handle_call(:resume_after_external, _from, state) do
    case do_resume_external(state) do
      {:ok, state} -> {:reply, :ok, state}
      {:error, reason, state} -> {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:write, data}, _from, state) do
    {:reply, state.backend.write(data), state}
  end

  def handle_call(:info, _from, state) do
    {:reply, info(state), state}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, %__MODULE__{monitor: ref} = state) do
    {:stop, :normal, do_restore(state)}
  end

  def handle_info({:DOWN, _ref, :process, _pid, _reason}, state), do: {:noreply, state}

  # Ports are linked to the process that opened them and send an EXIT when they
  # close. The terminal backend uses a short-lived port for `stty`, so its normal
  # exit must not be mistaken for a linked process dying: that would restore the
  # terminal the moment we took it.
  def handle_info({:EXIT, port, _reason}, state) when is_port(port), do: {:noreply, state}

  def handle_info({:EXIT, _pid, _reason}, state) do
    {:stop, :normal, do_restore(state)}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state), do: do_restore(state)

  defp do_enter(state) do
    backend = state.backend
    terminal? = backend.terminal?()

    # A running shell (IEx) owns the terminal: OTP has no raw mode for it, and
    # in cooked mode every key would wait for Enter. Refuse instead.
    case terminal? && backend.enter_raw() do
      {:error, :already_started} -> {:error, :shell_running, state}
      result -> {:ok, do_enter(state, terminal?, result == :ok)}
    end
  end

  defp do_enter(state, terminal?, raw?) do
    backend = state.backend
    state = %{state | terminal?: terminal?, raw?: raw?, external?: false}

    state =
      if raw? do
        encoding = backend.encoding()
        backend.set_encoding(:latin1)

        %{state | encoding: encoding, isig?: backend.set_isig(:off) == :ok}
      else
        state
      end

    backend.write(enter_bytes(state))

    %{state | entered?: true, size: query_size(backend)}
  end

  defp do_leave_external(%__MODULE__{entered?: false} = state),
    do: {:error, :not_entered, state}

  defp do_leave_external(%__MODULE__{external?: true} = state),
    do: {:error, :busy, state}

  defp do_leave_external(state) do
    backend = state.backend

    safe(fn -> backend.write(leave_mode_bytes(state)) end)

    if state.isig?, do: safe(fn -> backend.set_isig(:on) end)

    if state.raw? do
      safe(fn -> backend.set_encoding(state.encoding || :unicode) end)
      safe(fn -> backend.leave_raw() end)
    end

    {:ok, %{state | external?: true, raw?: false, isig?: false}}
  end

  defp do_resume_external(%__MODULE__{entered?: false} = state),
    do: {:error, :not_entered, state}

  defp do_resume_external(%__MODULE__{external?: false} = state), do: {:ok, state}

  defp do_resume_external(state) do
    backend = state.backend
    terminal? = backend.terminal?()
    raw? = terminal? and backend.enter_raw() == :ok

    state = %{state | terminal?: terminal?, raw?: raw?}

    state =
      if raw? do
        encoding = backend.encoding()
        backend.set_encoding(:latin1)

        %{state | encoding: encoding, isig?: backend.set_isig(:off) == :ok}
      else
        %{state | encoding: nil, isig?: false}
      end

    backend.write(enter_bytes(state))

    {:ok, %{state | external?: false, size: query_size(backend)}}
  end

  defp do_restore(%__MODULE__{entered?: false} = state), do: state

  defp do_restore(%__MODULE__{external?: true} = state) do
    # Modes already torn down for an external program; finish cooked/ISIG only.
    backend = state.backend
    if state.isig?, do: safe(fn -> backend.set_isig(:on) end)

    if state.raw? do
      safe(fn -> backend.set_encoding(state.encoding || :unicode) end)
      safe(fn -> backend.leave_raw() end)
    end

    %{state | entered?: false, external?: false, raw?: false, isig?: false}
  end

  defp do_restore(state) do
    backend = state.backend

    # Restore is best effort: it runs from terminate/2 and during shutdown, so a
    # backend that is already gone must not turn cleanup into a crash.
    safe(fn -> backend.write(leave_mode_bytes(state)) end)

    if state.isig?, do: safe(fn -> backend.set_isig(:on) end)

    if state.raw? do
      safe(fn -> backend.set_encoding(state.encoding || :unicode) end)
      safe(fn -> backend.leave_raw() end)
    end

    %{state | entered?: false, external?: false, raw?: false, isig?: false}
  end

  defp enter_bytes(state) do
    alt = if state.screen == :alt, do: ANSI.alt_screen(true), else: ""
    kitty = if state.kitty_keyboard?, do: ANSI.kitty_keyboard(true), else: ""

    alt <>
      ANSI.cursor(:hide) <>
      ANSI.bracketed_paste(true) <>
      ANSI.mouse_tracking(true) <>
      kitty
  end

  defp leave_mode_bytes(state) do
    kitty = if state.kitty_keyboard?, do: ANSI.kitty_keyboard(false), else: ""
    alt = if state.screen == :alt, do: ANSI.alt_screen(false), else: ""

    # Tear down mouse/paste/kitty before leaving the alt screen so a truncated
    # restore cannot leave tracking enabled on the primary screen.
    ANSI.reset() <>
      ANSI.mouse_tracking(false) <>
      ANSI.bracketed_paste(false) <>
      kitty <>
      ANSI.cursor_shape(:default) <>
      ANSI.cursor(:show) <>
      alt
  end

  defp screen_opt(opts) do
    case Keyword.get(opts, :screen, :alt) do
      :inline -> :inline
      "inline" -> :inline
      _other -> :alt
    end
  end

  defp kitty_opt(opts), do: Keyword.get(opts, :kitty_keyboard, false) == true

  defp safe(fun) do
    fun.()
  rescue
    _error -> :error
  catch
    :exit, _reason -> :error
  end

  defp query_size(backend) do
    case backend.size() do
      {:ok, size} -> size
      _other -> {80, 24}
    end
  end

  defp info(state) do
    %{
      size: state.size,
      raw?: state.raw?,
      terminal?: state.terminal?,
      entered?: state.entered?,
      screen: state.screen,
      kitty_keyboard?: state.kitty_keyboard?,
      external?: state.external?,
      real_tty?: state.backend == Terra.Terminal.TTY and state.terminal?
    }
  end
end
