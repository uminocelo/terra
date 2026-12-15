defmodule Terra.Runtime do
  @moduledoc """
  The process that runs one Terra app.

  It owns the terminal (when live), the input reader, tick timers, running
  commands and the last rendered frame, and it feeds events through the app's
  `event_to_msg/2` and `update/2`.

  Everything that can escape to the user goes through one boundary: a callback that
  raises does not crash quietly inside the loop. The runtime restores the terminal,
  then exits with `{:callback_error, kind, reason, stacktrace}`. `Terra.run/1`
  re-raises that original error, so it is never swallowed.

  ## Restore on every path

  - `update/2` returns `{:quit, state}` or the reader sees `:interrupt`
  - the owner process dies (monitored)
  - `init/1`, `update/2` or `view/1` raises
  - the runtime is stopped or shut down

  Restore is delegated to `Terra.Terminal`, which is idempotent.

  ## Options

  | Option | Default | Meaning |
  | --- | --- | --- |
  | `:owner` | calling process | process notified on completion and monitored for death |
  | `:app` | `[]` | options passed to `init/1` |
  | `:terminal` | `true` | take the terminal (raw mode, alt screen). `false` is headless |
  | `:terminal_backend` | `Terra.Terminal.TTY` | terminal backend, injectable for tests |
  | `:screen` | `:alt` | `:alt` uses the alternate screen; `:inline` skips it so quit leaves scrollback |
  | `:kitty_keyboard` | `false` | when `true`, enable Kitty keyboard protocol on enter / disable on exit |
  | `:read` | value of `:terminal` | start the stdin reader |
  | `:input_backend` | `Terra.Input.TTY` | input backend, injectable for tests |
  | `:width`, `:height` | terminal size, else 80x24 | render size |
  | `:theme` | `Terra.Theme.default/0` | colors views read at render time |
  | `:capabilities` | detect when live; truecolor when headless | color depth + light/dark for themes |
  | `:events` | `[]` | events to apply right after `init/1` |
  | `:coalesce_ms` | `nil` (off) | when a positive integer, coalesce rapid
    renders into at most one paint per window; last state is always painted.
    Default off preserves one paint per update. |

  ## Resize

  When live, the runtime subscribes to `SIGWINCH` and pushes `{:resize, w, h}` to
  `update/2` whenever the size actually changed, then repaints from scratch so a
  shrink cannot leave old cells behind. `resize/1` re-queries the size and
  `resize/3` sets it explicitly; both push the same event.

  ## External messages

  Any process that holds the runtime pid can inject a message with `send/2`. The
  pid is a capability — do not hand it to untrusted code. Late sends after quit
  return `{:error, :noproc}` and never crash the caller.
  """

  use GenServer
  import Kernel, except: [send: 2]

  alias Terra.{Input, Renderer, Terminal}
  alias Terra.Runtime.SignalHandler
  alias Terra.Terminal.Capabilities

  @required_callbacks [init: 1, update: 2, view: 1]
  @call_timeout 5_000

  defstruct module: nil,
            app_state: nil,
            owner: nil,
            monitor: nil,
            entered?: false,
            terminal?: false,
            terminal_backend: nil,
            screen: :alt,
            kitty_keyboard?: false,
            input: nil,
            width: 80,
            height: 24,
            timers: [],
            commands: [],
            streams: %{},
            sequences: [],
            coalesce_ms: nil,
            coalesce_timer: nil,
            coalesce_dirty?: false,
            paint_count: 0,
            resize?: false,
            external?: false,
            theme: nil,
            capabilities: nil,
            prev_grid: nil,
            last_frame: ""

  @type t :: %__MODULE__{}

  @doc """
  Starts a runtime without linking it to the caller, so a callback crash cannot
  take the caller down before `Terra.run/1` can re-raise it.
  """
  @spec start(module, keyword) :: GenServer.on_start()
  def start(module, opts \\ []) do
    GenServer.start(__MODULE__, {module, opts})
  end

  @doc "Stops a runtime, restoring the terminal first when it held one."
  @spec stop(GenServer.server()) :: :ok
  def stop(pid), do: GenServer.stop(pid)

  @doc "Re-queries the terminal size and pushes `{:resize, w, h}`."
  @spec resize(GenServer.server()) :: :ok
  def resize(pid), do: GenServer.call(pid, :resize, @call_timeout)

  @doc "Sets the render size and pushes `{:resize, w, h}`."
  @spec resize(GenServer.server(), pos_integer, pos_integer) :: :ok
  def resize(pid, width, height), do: GenServer.call(pid, {:resize, width, height}, @call_timeout)

  @doc """
  Casts `msg` into a live runtime so it goes through `update/2` and re-renders.

  Same role as Bubble Tea's `Program.Send`: any BEAM process can push an app
  message without going through the input reader. The runtime pid is the
  capability that authorizes injection.

  Returns `{:error, :noproc}` when the runtime has already quit or the pid is
  dead. A race where the process exits between the alive check and the cast
  still yields `:ok` (the message is dropped), matching normal BEAM send
  behaviour — the caller is never crashed.
  """
  @spec send(pid, term) :: :ok | {:error, :noproc}
  def send(pid, msg) when is_pid(pid) do
    try do
      if Process.alive?(pid) do
        GenServer.cast(pid, {:app_msg, msg})
      else
        {:error, :noproc}
      end
    catch
      :exit, {:noproc, _} -> {:error, :noproc}
    end
  end

  @doc """
  Runs an app until it quits and returns `{:ok, final_state}`.

  Re-raises the original error after restoring the terminal when a callback blows
  up, and raises `ArgumentError` when the module is missing required callbacks.
  """
  @spec run(module, keyword) :: {:ok, term} | {:error, term} | no_return
  def run(module, opts \\ []) do
    opts = Keyword.put(opts, :owner, self())

    with :ok <- validate(module),
         {:ok, pid} <- start(module, opts) do
      await(pid)
    else
      {:error, {:missing_callbacks, missing}} ->
        raise ArgumentError, missing_message(module, missing)

      {:error, {:callback_error, kind, reason, stacktrace}} ->
        :erlang.raise(kind, reason, stacktrace)

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "Returns `:ok` or `{:error, {:missing_callbacks, [{fun, arity}]}}`."
  @spec validate(module) :: :ok | {:error, {:missing_callbacks, [{atom, arity}]}}
  def validate(module) do
    Code.ensure_loaded(module)

    missing =
      for {fun, arity} <- @required_callbacks,
          not function_exported?(module, fun, arity),
          do: {fun, arity}

    case missing do
      [] -> :ok
      missing -> {:error, {:missing_callbacks, missing}}
    end
  end

  @doc false
  def missing_message(module, missing) do
    list = Enum.map_join(missing, ", ", fn {fun, arity} -> "#{fun}/#{arity}" end)

    "Terra app #{inspect(module)} is missing required callbacks: #{list}. " <>
      "Define them, or `use Terra` and implement init/1, update/2 and view/1."
  end

  defp await(pid) do
    ref = Process.monitor(pid)

    receive do
      {:terra_runtime, ^pid, {:done, state}} ->
        # The result is sent before terminate/2 restores the terminal. Wait
        # for cleanup before the caller resumes writing to the same device.
        receive do
          {:DOWN, ^ref, :process, ^pid, reason} when reason in [:normal, :noproc] ->
            {:ok, state}

          {:DOWN, ^ref, :process, ^pid, reason} ->
            {:error, reason}
        end

      {:DOWN, ^ref, :process, ^pid, {:callback_error, kind, reason, stacktrace}} ->
        :erlang.raise(kind, reason, stacktrace)

      {:DOWN, ^ref, :process, ^pid, reason} ->
        {:error, reason}
    end
  end

  @impl true
  def init({module, opts}) do
    Process.flag(:trap_exit, true)
    Code.ensure_loaded(module)

    coalesce_ms =
      case Keyword.get(opts, :coalesce_ms) do
        ms when is_integer(ms) and ms > 0 -> ms
        _other -> nil
      end

    terminal? = Keyword.get(opts, :terminal, true)

    state = %__MODULE__{
      module: module,
      owner: Keyword.get(opts, :owner, self()),
      terminal?: terminal?,
      terminal_backend: Keyword.get(opts, :terminal_backend, Terminal.TTY),
      screen: screen_opt(opts),
      kitty_keyboard?: Keyword.get(opts, :kitty_keyboard, false) == true,
      theme: Keyword.get(opts, :theme),
      capabilities: capabilities_opt(opts, terminal?),
      width: Keyword.get(opts, :width, 80),
      height: Keyword.get(opts, :height, 24),
      coalesce_ms: coalesce_ms
    }

    state = %{state | monitor: monitor_owner(state.owner)}

    case enter(state) do
      {:ok, state} ->
        state = %{state | resize?: subscribe_resize(state)}

        case init_app(state, opts) do
          {:ok, state} ->
            state
            |> start_input(opts)
            |> start_events(opts)
            |> start_app()

          {:error, error} ->
            restore(state)
            {:stop, error}
        end

      {:error, error} ->
        {:stop, error}
    end
  end

  defp start_app(state) do
    case render(state) do
      {:ok, state} ->
        {:ok, state}

      {:error, error} ->
        restore(state)
        {:stop, error}
    end
  end

  @impl true
  def handle_call({:keys, events}, _from, state) do
    case deliver(state, events) do
      {:ok, state} -> {:reply, :ok, state}
      {:quit, state} -> finish_call(state, :ok)
      {:error, error, state} -> {:stop, error, :ok, state}
    end
  end

  def handle_call(:resize, _from, state) do
    {width, height} = Terminal.size()
    resize_and_reply(state, width, height)
  end

  def handle_call({:resize, width, height}, _from, state) do
    resize_and_reply(state, width, height)
  end

  def handle_call(:frame, _from, state), do: {:reply, state.last_frame, state}
  def handle_call(:state, _from, state), do: {:reply, state.app_state, state}
  def handle_call(:paint_count, _from, state), do: {:reply, state.paint_count, state}

  def handle_call(:external_begin, _from, %__MODULE__{external?: true} = state) do
    {:reply, {:error, :busy}, state}
  end

  def handle_call(:external_begin, _from, state) do
    {:reply, :ok, %{state | external?: true}}
  end

  @impl true
  def handle_cast({:event, event}, state), do: handle_delivery(state, [event])
  def handle_cast({:app_msg, msg}, state), do: continue_update(state, msg)

  @impl true
  def handle_info({:terra_input, :closed}, state), do: finish_stop(state)
  def handle_info({:terra_input, events}, state), do: handle_delivery(state, events)
  def handle_info({:terra_events, events}, state), do: handle_delivery(state, events)

  def handle_info(:terra_sigwinch, state) do
    {width, height} = Terminal.size()

    if {width, height} == {state.width, state.height} do
      {:noreply, state}
    else
      case push_resize(state, width, height) do
        {:ok, state} -> {:noreply, state}
        {:quit, state} -> finish_stop(state)
        {:error, error, state} -> {:stop, error, state}
      end
    end
  end

  def handle_info({:terra_tick, msg}, state), do: handle_tick(state, msg, nil)
  def handle_info({:terra_tick, msg, token}, state), do: handle_tick(state, msg, token)

  def handle_info(:terra_coalesce_paint, state) do
    state = %{state | coalesce_timer: nil}

    if state.coalesce_dirty? do
      case render(%{state | coalesce_dirty?: false}) do
        {:ok, state} -> {:noreply, state}
        {:error, error} -> {:stop, error, state}
      end
    else
      {:noreply, state}
    end
  end

  def handle_info({:terra_seq_done, token}, state) do
    {:noreply, complete_token(state, {:seq_done, token})}
  end

  def handle_info({:terra_command, pid, msg, result}, state) do
    state = %{state | commands: List.delete(state.commands, pid)}

    case continue_update(state, {msg, result}) do
      {:noreply, state} -> {:noreply, complete_token(state, {:cmd, pid})}
      other -> other
    end
  end

  # :busy means this caller never claimed the TTY — do not clear an in-flight session.
  def handle_info({:terra_external, pid, msg, {:error, :busy}}, state) do
    state = %{state | commands: List.delete(state.commands, pid)}

    case continue_update(state, {msg, {:error, :busy}}) do
      {:noreply, state} -> {:noreply, complete_token(state, {:cmd, pid})}
      other -> other
    end
  end

  def handle_info({:terra_external, pid, msg, result}, state) do
    state = %{
      state
      | commands: List.delete(state.commands, pid),
        external?: false,
        # Alt screen / modes were rebuilt; force a full repaint on the next paint.
        prev_grid: nil
    }

    case continue_update(state, {msg, result}) do
      {:noreply, state} -> {:noreply, complete_token(state, {:cmd, pid})}
      other -> other
    end
  end

  def handle_info({:terra_stream, pid, msg, {:error, reason}}, state) do
    {meta, state} = pop_stream_by_pid(state, pid)

    # Synthetic unknown-id kills use pid nil; sequenced unknown kills wait on {:ack, msg}.
    token =
      cond do
        meta -> {:stream, meta.id}
        is_nil(pid) -> {:ack, msg}
        true -> nil
      end

    case continue_update(state, {msg, {:error, reason}}) do
      {:noreply, state} -> {:noreply, maybe_complete(state, token)}
      other -> other
    end
  end

  def handle_info({:terra_stream, _pid, msg, {:chunk, data, id}}, state) do
    continue_update(state, {msg, {:chunk, data, id}})
  end

  def handle_info({:terra_stream, _pid, msg, {:line, data, id}}, state) do
    continue_update(state, {msg, {:line, data, id}})
  end

  def handle_info({:terra_stream, pid, msg, {:exit, status, id}}, state) do
    {meta, state} = pop_stream(state, id, pid)
    deliver_msg = if meta && meta.kill_msg, do: meta.kill_msg, else: msg
    exit_status = if meta && meta.kill_msg, do: :killed, else: status
    token = if meta, do: {:stream, meta.id}, else: {:stream, id}

    case continue_update(state, {deliver_msg, {:exit, exit_status, id}}) do
      {:noreply, state} -> {:noreply, complete_token(state, token)}
      other -> other
    end
  end

  def handle_info({:terra_stream_write, _pid, msg, result}, state) do
    case continue_update(state, {msg, result}) do
      {:noreply, state} -> {:noreply, complete_token(state, {:ack, msg})}
      other -> other
    end
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, %__MODULE__{monitor: ref} = state) do
    {:stop, :normal, state}
  end

  def handle_info({:DOWN, _ref, :process, _pid, _reason}, state), do: {:noreply, state}

  def handle_info({:EXIT, pid, _reason}, %__MODULE__{input: pid} = state) do
    {:noreply, %{state | input: nil}}
  end

  def handle_info({:EXIT, pid, reason}, state) do
    case pop_stream_by_pid(state, pid) do
      {nil, state} ->
        {:noreply, state}

      {%{msg: msg, kill_msg: kill_msg, id: id}, state} ->
        message =
          if kill_msg do
            {kill_msg, {:exit, :killed, id}}
          else
            {msg, {:error, reason}}
          end

        case continue_update(state, message) do
          {:noreply, state} -> {:noreply, complete_token(state, {:stream, id})}
          other -> other
        end
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state) do
    cancel_coalesce_timer(state)
    cancel_timers(state.timers)
    cancel_commands(state.commands)
    cancel_streams(state.streams)
    unsubscribe_resize(state)
    restore(state)
    :ok
  end

  defp handle_tick(state, msg, token) do
    case apply_update(state, msg) do
      {:ok, state} -> {:noreply, maybe_complete(state, token && {:tick, token})}
      {:quit, state} -> finish_stop(state)
      {:error, error, state} -> {:stop, error, state}
    end
  end

  defp continue_update(state, msg) do
    case apply_update(state, msg) do
      {:ok, state} -> {:noreply, state}
      {:quit, state} -> finish_stop(state)
      {:error, error, state} -> {:stop, error, state}
    end
  end

  defp maybe_complete(state, nil), do: state
  defp maybe_complete(state, token), do: complete_token(state, token)

  defp resize_and_reply(state, width, height) do
    case push_resize(state, width, height) do
      {:ok, state} -> {:reply, :ok, state}
      {:quit, state} -> finish_call(state, :ok)
      {:error, error, state} -> {:stop, error, :ok, state}
    end
  end

  defp push_resize(state, width, height) do
    state = %{state | width: width, height: height, prev_grid: nil}
    apply_update(state, {:resize, width, height})
  end

  defp subscribe_resize(%__MODULE__{terminal?: false}), do: false

  defp subscribe_resize(_state) do
    with :ok <- safe_signal(),
         :ok <- safe_add_handler() do
      true
    else
      _other -> false
    end
  end

  defp safe_signal do
    :os.set_signal(:sigwinch, :handle)
  rescue
    _error -> {:error, :unsupported}
  catch
    _kind, _reason -> {:error, :unsupported}
  end

  defp safe_add_handler do
    :gen_event.add_handler(:erl_signal_server, SignalHandler, self())
  rescue
    _error -> {:error, :unsupported}
  catch
    _kind, _reason -> {:error, :unsupported}
  end

  defp unsubscribe_resize(%__MODULE__{resize?: false}), do: :ok

  defp unsubscribe_resize(_state) do
    :gen_event.delete_handler(:erl_signal_server, SignalHandler, :remove)
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp handle_delivery(state, events) do
    case deliver(state, events) do
      {:ok, state} -> {:noreply, state}
      {:quit, state} -> finish_stop(state)
      {:error, error, state} -> {:stop, error, state}
    end
  end

  defp notify_done(state),
    do: Kernel.send(state.owner, {:terra_runtime, self(), {:done, state.app_state}})

  defp finish_call(state, reply) do
    notify_done(state)
    {:stop, :normal, reply, state}
  end

  defp finish_stop(state) do
    notify_done(state)
    {:stop, :normal, state}
  end

  defp monitor_owner(owner) when is_pid(owner) and owner != self(), do: Process.monitor(owner)
  defp monitor_owner(_owner), do: nil

  defp enter(%__MODULE__{terminal?: false} = state), do: {:ok, state}

  defp enter(state) do
    case Terminal.enter(
           backend: state.terminal_backend,
           owner: self(),
           screen: state.screen,
           kitty_keyboard: state.kitty_keyboard?
         ) do
      {:ok, info} ->
        {:ok, %{state | entered?: true, width: elem(info.size, 0), height: elem(info.size, 1)}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp restore(%__MODULE__{entered?: false}), do: :ok

  defp restore(state) do
    Terminal.exit()
    %{state | entered?: false}
  end

  defp init_app(state, opts) do
    app_opts = Keyword.get(opts, :app, [])

    case run_callback(fn -> state.module.init(app_opts) end) do
      {:ok, {app_state, commands}} when is_list(commands) ->
        {:ok, schedule(%{state | app_state: app_state}, commands)}

      {:ok, app_state} ->
        {:ok, %{state | app_state: app_state}}

      {:error, error} ->
        {:error, error}
    end
  end

  defp start_input(state, opts) do
    default_read? = state.terminal?

    if Keyword.get(opts, :read, default_read?) do
      backend = Keyword.get(opts, :input_backend, Input.TTY)
      %{state | input: start_reader(backend)}
    else
      state
    end
  end

  defp start_reader(backend) do
    case Input.start(owner: self(), backend: backend) do
      {:ok, pid} -> pid
      {:error, _reason} -> nil
    end
  end

  defp start_events(state, opts) do
    case Keyword.get(opts, :events, []) do
      [] -> state
      events -> Kernel.send(self(), {:terra_events, events})
    end

    state
  end

  defp deliver(state, events) do
    Enum.reduce_while(events, {:ok, state}, fn event, {:ok, state} ->
      case handle_event(state, event) do
        {:ok, state} -> {:cont, {:ok, state}}
        {:quit, state} -> {:halt, {:quit, state}}
        {:error, error, state} -> {:halt, {:error, error, state}}
      end
    end)
  end

  defp handle_event(state, event) do
    interrupt? = event == :interrupt

    case map_event(state, event) do
      {:ok, :ignore} ->
        stop_or_continue(interrupt?, state)

      {:ok, msg} ->
        case apply_update(state, msg) do
          {:ok, state} -> stop_or_continue(interrupt?, state)
          other -> other
        end

      {:error, error, state} ->
        {:error, error, state}
    end
  end

  defp stop_or_continue(true, state), do: {:quit, state}
  defp stop_or_continue(false, state), do: {:ok, state}

  defp map_event(state, event) do
    module = state.module

    fun =
      if function_exported?(module, :event_to_msg, 2) do
        fn -> module.event_to_msg(event, state.app_state) end
      else
        fn -> event end
      end

    case run_callback(fun) do
      {:ok, msg} -> {:ok, msg}
      {:error, error} -> {:error, error, state}
    end
  end

  defp apply_update(state, msg) do
    case run_callback(fn -> state.module.update(msg, state.app_state) end) do
      {:ok, {:quit, app_state}} ->
        render_quit(%{state | app_state: app_state})

      {:ok, {app_state, commands}} when is_list(commands) ->
        state = schedule(%{state | app_state: app_state}, commands)
        render_step(state)

      {:ok, app_state} ->
        render_step(%{state | app_state: app_state})

      {:error, error} ->
        {:error, error, state}
    end
  end

  defp render_step(state) do
    if coalesce_enabled?(state) do
      state =
        state
        |> Map.put(:coalesce_dirty?, true)
        |> ensure_coalesce_timer()

      {:ok, state}
    else
      case render(state) do
        {:ok, state} -> {:ok, state}
        {:error, error} -> {:error, error, state}
      end
    end
  end

  defp render_quit(state) do
    state = flush_coalesce(state)

    case render(state) do
      {:ok, state} -> {:quit, state}
      {:error, error} -> {:error, error, state}
    end
  end

  defp render(state) do
    case run_callback(fn -> state.module.view(state.app_state) end) do
      {:ok, view} -> {:ok, paint(state, view)}
      {:error, error} -> {:error, error}
    end
  end

  defp paint(%__MODULE__{external?: true} = state, _view), do: state

  defp paint(%__MODULE__{terminal?: false} = state, view) do
    grid = grid(state, view)

    %{
      state
      | prev_grid: grid,
        last_frame: Renderer.to_text(grid),
        paint_count: state.paint_count + 1
    }
  end

  defp paint(state, view) do
    grid = grid(state, view)

    case Renderer.patch(state.prev_grid, grid) do
      "" -> state
      bytes -> write(state, bytes)
    end

    %{state | prev_grid: grid, paint_count: state.paint_count + 1}
  end

  defp coalesce_enabled?(%__MODULE__{coalesce_ms: ms}), do: is_integer(ms) and ms > 0

  defp ensure_coalesce_timer(%__MODULE__{coalesce_timer: ref} = state) when is_reference(ref),
    do: state

  defp ensure_coalesce_timer(state) do
    ref = Process.send_after(self(), :terra_coalesce_paint, state.coalesce_ms)
    %{state | coalesce_timer: ref}
  end

  defp flush_coalesce(state) do
    state = cancel_coalesce_timer(state)
    %{state | coalesce_dirty?: false}
  end

  defp cancel_coalesce_timer(%__MODULE__{coalesce_timer: nil} = state), do: state

  defp cancel_coalesce_timer(state) do
    Process.cancel_timer(state.coalesce_timer)
    %{state | coalesce_timer: nil}
  end

  defp write(state, bytes) do
    case Terra.Terminal.write(bytes) do
      :ok -> state
      {:error, _reason} -> state
    end
  end

  defp capabilities_opt(opts, terminal?) do
    case Keyword.get(opts, :capabilities) do
      %Capabilities{} = caps ->
        caps

      _other ->
        if terminal?, do: Capabilities.detect(), else: Capabilities.full()
    end
  end

  defp screen_opt(opts) do
    case Keyword.get(opts, :screen, :alt) do
      :inline -> :inline
      "inline" -> :inline
      _other -> :alt
    end
  end

  defp grid(state, view) do
    Renderer.render(view,
      width: state.width,
      height: state.height,
      theme: state.theme,
      capabilities: state.capabilities
    )
  end

  defp schedule(state, commands) do
    Enum.reduce(commands, state, fn command, state -> schedule_one(state, command) end)
  end

  defp schedule_one(state, {:batch, cmds}) when is_list(cmds) do
    cmds
    |> flatten_command_lists()
    |> Enum.reduce(state, fn command, state -> schedule_one(state, command) end)
  end

  defp schedule_one(state, {:sequence, cmds}) when is_list(cmds) do
    start_sequence(state, flatten_sequence_cmds(cmds))
  end

  defp schedule_one(state, {:tick, ms, msg}) when is_integer(ms) and ms >= 0 do
    ref = Process.send_after(self(), {:terra_tick, msg}, ms)
    %{state | timers: [ref | state.timers]}
  end

  defp schedule_one(state, {:read_file, _path, _msg} = command) do
    %{state | commands: [Terra.Command.run(command, self()) | state.commands]}
  end

  defp schedule_one(state, {:port, _cmd, _msg} = command) do
    %{state | commands: [Terra.Command.run(command, self()) | state.commands]}
  end

  defp schedule_one(state, {:task, fun, _msg} = command) when is_function(fun, 0) do
    %{state | commands: [Terra.Command.run(command, self()) | state.commands]}
  end

  defp schedule_one(state, {:exec, cmd, msg})
       when is_binary(cmd) or (is_tuple(cmd) and tuple_size(cmd) == 2) do
    pid = Terra.Command.start_exec(cmd, msg, self(), state.input)
    %{state | commands: [pid | state.commands]}
  end

  defp schedule_one(state, {:suspend, msg}) do
    pid = Terra.Command.start_suspend(msg, self(), state.input)
    %{state | commands: [pid | state.commands]}
  end

  defp schedule_one(state, {:stream, cmd, msg}) when is_binary(cmd) do
    {state, _id} = start_stream(state, cmd, msg, [])
    state
  end

  defp schedule_one(state, {:stream, cmd, msg, opts}) when is_binary(cmd) and is_list(opts) do
    {state, _id} = start_stream(state, cmd, msg, opts)
    state
  end

  defp schedule_one(state, {:port_write, id, iodata, msg}) when is_reference(id) do
    case Map.fetch(state.streams, id) do
      {:ok, %{pid: pid}} ->
        Kernel.send(pid, {:terra_port_write, iodata, msg})
        state

      :error ->
        Kernel.send(self(), {:terra_stream_write, nil, msg, {:error, :unknown_id}})
        state
    end
  end

  defp schedule_one(state, {:port_kill, id, msg}) when is_reference(id) do
    case Map.fetch(state.streams, id) do
      {:ok, meta} ->
        Kernel.send(meta.pid, :terra_port_kill)
        %{state | streams: Map.put(state.streams, id, %{meta | kill_msg: msg})}

      :error ->
        Kernel.send(self(), {:terra_stream, nil, msg, {:error, :unknown_id}})
        state
    end
  end

  defp schedule_one(state, _other), do: state

  defp start_sequence(state, cmds, done \\ nil)
  defp start_sequence(state, [], nil), do: state

  defp start_sequence(state, [], done) do
    Kernel.send(self(), {:terra_seq_done, done})
    state
  end

  defp start_sequence(state, [command | rest], done) do
    case schedule_with_token(state, command) do
      {state, :noop} ->
        start_sequence(state, rest, done)

      {state, token} ->
        entry = %{token: token, remaining: rest, done: done}
        %{state | sequences: [entry | state.sequences]}
    end
  end

  defp schedule_with_token(state, {:batch, cmds}) when is_list(cmds) do
    cmds = flatten_command_lists(cmds)

    {state, tokens} =
      Enum.reduce(cmds, {state, []}, fn command, {state, tokens} ->
        case schedule_with_token(state, command) do
          {state, :noop} -> {state, tokens}
          {state, token} -> {state, [token | tokens]}
        end
      end)

    case tokens do
      [] -> {state, :noop}
      [token] -> {state, token}
      tokens -> {state, {:wait_all, MapSet.new(tokens)}}
    end
  end

  defp schedule_with_token(state, {:sequence, cmds}) when is_list(cmds) do
    done = make_ref()
    state = start_sequence(state, flatten_sequence_cmds(cmds), done)
    {state, {:seq_done, done}}
  end

  defp schedule_with_token(state, {:tick, ms, msg}) when is_integer(ms) and ms >= 0 do
    token = make_ref()
    ref = Process.send_after(self(), {:terra_tick, msg, token}, ms)
    state = %{state | timers: [ref | state.timers]}
    {state, {:tick, token}}
  end

  defp schedule_with_token(state, {:read_file, _path, _msg} = command) do
    pid = Terra.Command.run(command, self())
    {%{state | commands: [pid | state.commands]}, {:cmd, pid}}
  end

  defp schedule_with_token(state, {:port, _cmd, _msg} = command) do
    pid = Terra.Command.run(command, self())
    {%{state | commands: [pid | state.commands]}, {:cmd, pid}}
  end

  defp schedule_with_token(state, {:exec, cmd, msg})
       when is_binary(cmd) or (is_tuple(cmd) and tuple_size(cmd) == 2) do
    pid = Terra.Command.start_exec(cmd, msg, self(), state.input)
    state = %{state | commands: [pid | state.commands]}
    {state, {:cmd, pid}}
  end

  defp schedule_with_token(state, {:suspend, msg}) do
    pid = Terra.Command.start_suspend(msg, self(), state.input)
    state = %{state | commands: [pid | state.commands]}
    {state, {:cmd, pid}}
  end

  defp schedule_with_token(state, {:task, fun, _msg} = command) when is_function(fun, 0) do
    pid = Terra.Command.run(command, self())
    {%{state | commands: [pid | state.commands]}, {:cmd, pid}}
  end

  defp schedule_with_token(state, {:stream, cmd, msg}) when is_binary(cmd) do
    {state, id} = start_stream(state, cmd, msg, [])
    {state, {:stream, id}}
  end

  defp schedule_with_token(state, {:stream, cmd, msg, opts})
       when is_binary(cmd) and is_list(opts) do
    {state, id} = start_stream(state, cmd, msg, opts)
    {state, {:stream, id}}
  end

  defp schedule_with_token(state, {:port_write, id, iodata, msg}) when is_reference(id) do
    state = schedule_one(state, {:port_write, id, iodata, msg})
    {state, {:ack, msg}}
  end

  defp schedule_with_token(state, {:port_kill, id, msg}) when is_reference(id) do
    state = schedule_one(state, {:port_kill, id, msg})
    # Kill completion arrives as stream exit with the kill msg; track the stream id.
    case Map.fetch(state.streams, id) do
      {:ok, _} -> {state, {:stream, id}}
      :error -> {state, {:ack, msg}}
    end
  end

  defp schedule_with_token(state, _other), do: {state, :noop}

  defp flatten_sequence_cmds(cmds) do
    cmds
    |> flatten_command_lists()
    |> Enum.flat_map(fn
      {:sequence, nested} when is_list(nested) -> flatten_sequence_cmds(nested)
      other -> [other]
    end)
  end

  defp flatten_command_lists(cmds) when is_list(cmds) do
    Enum.flat_map(cmds, fn
      list when is_list(list) -> flatten_command_lists(list)
      other -> [other]
    end)
  end

  defp complete_token(state, token) do
    {to_start, sequences} =
      Enum.reduce(state.sequences, {[], []}, fn entry, {starts, keep} ->
        case reduce_token(entry.token, token) do
          :done -> {[{entry.remaining, entry.done} | starts], keep}
          {:cont, new_token} -> {starts, [%{entry | token: new_token} | keep]}
          :miss -> {starts, [entry | keep]}
        end
      end)

    state = %{state | sequences: Enum.reverse(sequences)}

    Enum.reduce(Enum.reverse(to_start), state, fn {remaining, done}, state ->
      start_sequence(state, remaining, done)
    end)
  end

  defp reduce_token(token, leaf) when token == leaf, do: :done

  defp reduce_token({:wait_all, pending}, leaf) do
    if MapSet.member?(pending, leaf) do
      pending = MapSet.delete(pending, leaf)

      if MapSet.size(pending) == 0 do
        :done
      else
        {:cont, {:wait_all, pending}}
      end
    else
      :miss
    end
  end

  defp reduce_token(_token, _leaf), do: :miss

  defp start_stream(state, cmd, msg, opts) do
    id = make_ref()
    pid = Terra.Command.start_stream(cmd, msg, opts, self(), id)
    entry = %{pid: pid, msg: msg, kill_msg: nil, id: id}
    {%{state | streams: Map.put(state.streams, id, entry)}, id}
  end

  defp pop_stream(state, id, pid) do
    case Map.pop(state.streams, id) do
      {nil, streams} ->
        {meta, streams} = pop_stream_entry_by_pid(streams, pid)
        {meta, %{state | streams: streams}}

      {meta, streams} ->
        {meta, %{state | streams: streams}}
    end
  end

  defp pop_stream_by_pid(state, pid) do
    {meta, streams} = pop_stream_entry_by_pid(state.streams, pid)
    {meta, %{state | streams: streams}}
  end

  defp pop_stream_entry_by_pid(streams, pid) do
    case Enum.find(streams, fn {_id, %{pid: p}} -> p == pid end) do
      {id, meta} -> {meta, Map.delete(streams, id)}
      nil -> {nil, streams}
    end
  end

  defp cancel_timers(timers), do: Enum.each(timers, &Process.cancel_timer/1)

  defp cancel_commands(pids), do: Enum.each(pids, &Process.exit(&1, :kill))

  defp cancel_streams(streams) do
    Enum.each(streams, fn {_id, %{pid: pid}} -> Process.exit(pid, :kill) end)
  end

  defp run_callback(fun) do
    {:ok, fun.()}
  catch
    kind, reason -> {:error, {:callback_error, kind, reason, __STACKTRACE__}}
  end
end
