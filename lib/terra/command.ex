defmodule Terra.Command do
  @moduledoc """
  Commands are data returned from `init/1` and `update/2`, executed by the
  runtime off the view path.

  ## Shapes

    * `{:tick, ms, msg}`: after `ms` milliseconds, `update/2` receives `msg`.
    * `{:read_file, path, msg}`: `update/2` receives `{msg, result}` where
      `result` is the `File.read/1` tuple.
    * `{:port, cmd, msg}`: runs `cmd` through the shell. When the command
      finishes, `update/2` receives `{msg, {:ok, {lines, status}}}`, where
      `lines` is the collected output split on newlines and `status` the exit
      status. When the port cannot start, is closed, or crashes, `update/2`
      receives `{msg, {:error, reason}}` instead.
    * `{:stream, cmd, msg}` / `{:stream, cmd, msg, opts}`: runs `cmd` and
      delivers `{msg, {:chunk, data, id}}` (default) or `{msg, {:line, data, id}}`
      when `line: true`, then `{msg, {:exit, status, id}}`. Start failures arrive
      as `{msg, {:error, reason}}` with no id. Empty chunks are skipped.
    * `{:port_write, id, iodata, msg}`: writes to a live stream's stdin; delivers
      `{msg, :ok}` or `{msg, {:error, reason}}` (`:unknown_id`, write failures).
    * `{:port_kill, id, msg}`: stops a live stream; delivers
      `{msg, {:exit, :killed, id}}` or `{msg, {:error, :unknown_id}}`.
    * `{:batch, cmds}`: starts every child command without waiting. Nested lists
      are flattened; nested `{:batch, …}` / `{:sequence, …}` recurse.
    * `{:sequence, cmds}`: starts the next child after the previous one completes
      (one-shot result, stream exit/error, or write/kill ack). Nested lists and
      nested sequences flatten; a nested batch waits for all of its children.
    * `{:task, fun, msg}`: runs a 0-arity function off the view path; delivers
      `{msg, {:ok, value}}` or `{msg, {:error, reason}}` (raise / throw / exit).
    * `{:exec, cmd, msg}`: temporarily leaves the TUI, runs an external program
      on the inherited TTY (`Port` with `:nouse_stdio`, same approach as
      `Terra.Terminal.TTY`), then restores. `cmd` is a shell string or
      `{executable, [arg]}`. Delivers `{msg, {:ok, {lines, status}}}` or
      `{msg, {:error, reason}}`. `lines` is usually `[]` — stdout is not
      captured because the child owns the TTY (editors need that). Status is
      what matters. Use `editor/2` to build a `$VISUAL`/`$EDITOR` command.
      Overlapping exec/suspend while the TTY is already lent out delivers
      `{msg, {:error, :busy}}`.
    * `{:suspend, msg}`: leaves the TUI and, on Unix with a real TTY, stops the
      OS process with `SIGTSTP` until `SIGCONT`; then restores and delivers
      `{msg, :ok}` or `{msg, {:error, reason}}` (`:suspend_failed` when the
      signal path fails on a claimed real TTY). Headless / capture backends
      round-trip leave+resume without signaling and deliver `:ok`.

  ## Ctrl+Z / suspend

  Terra disables tty `ISIG` while it owns the terminal, so Ctrl+Z arrives as
  `{:ctrl, :z}` rather than suspending the process. Map that event to
  `{:suspend, msg}` (or `{:exec, …}`) when you want a shell suspend / editor
  round-trip. True job-control suspend is Unix-only.

  A non-zero exit status is not an error: the command ran and produced output,
  and the app decides what that output means (a failing `mix test` run is still
  parseable). `{:error, reason}` means there is no usable output.

  `view/1` is never invoked to run a command; results arrive in `update/2` like
  any other message, and the terminal restore contract is unchanged.
  """

  @type stream_id :: reference()

  @type exec_cmd :: binary | {binary, [binary]}

  @type t ::
          {:tick, non_neg_integer, term}
          | {:read_file, Path.t(), term}
          | {:port, binary, term}
          | {:stream, binary, term}
          | {:stream, binary, term, keyword}
          | {:port_write, stream_id, iodata, term}
          | {:port_kill, stream_id, term}
          | {:batch, [t]}
          | {:sequence, [t]}
          | {:task, (-> term), term}
          | {:exec, exec_cmd, term}
          | {:suspend, term}

  @doc false
  @spec run(t(), pid) :: pid
  def run({:read_file, path, msg}, runtime) when is_binary(path) do
    spawn_link(fn -> send(runtime, {:terra_command, self(), msg, File.read(path)}) end)
  end

  def run({:port, cmd, msg}, runtime) when is_binary(cmd) do
    spawn_link(fn -> send(runtime, {:terra_command, self(), msg, run_port(cmd)}) end)
  end

  def run({:task, fun, msg}, runtime) when is_function(fun, 0) do
    spawn_link(fn ->
      result =
        try do
          {:ok, fun.()}
        rescue
          error -> {:error, error}
        catch
          :throw, value -> {:error, {:throw, value}}
          :exit, reason -> {:error, {:exit, reason}}
        end

      send(runtime, {:terra_command, self(), msg, result})
    end)
  end

  @doc """
  Builds `{:exec, shell, msg}` that opens `path` in `$VISUAL` or `$EDITOR`.

  Falls back to `vi` when neither env var is set. The editor string is passed
  through `/bin/sh -c` so values like `code --wait` work.
  """
  @spec editor(Path.t(), term) :: {:exec, binary, term}
  def editor(path, msg) when is_binary(path) do
    editor = System.get_env("VISUAL") || System.get_env("EDITOR") || "vi"
    {:exec, "#{editor} #{shell_quote(path)}", msg}
  end

  @doc false
  @spec start_stream(binary, term, keyword, pid, stream_id) :: pid
  def start_stream(cmd, msg, opts, runtime, id)
      when is_binary(cmd) and is_list(opts) and is_pid(runtime) and is_reference(id) do
    line? = Keyword.get(opts, :line, false)

    spawn_link(fn ->
      stream_main(cmd, msg, line?, runtime, id)
    end)
  end

  @doc false
  @spec start_exec(exec_cmd, term, pid, pid | nil) :: pid
  def start_exec(cmd, msg, runtime, input)
      when is_pid(runtime) and (is_nil(input) or is_pid(input)) do
    spawn_link(fn ->
      result = run_external(runtime, input, fn -> run_exec(cmd) end)
      send(runtime, {:terra_external, self(), msg, result})
    end)
  end

  @doc false
  @spec start_suspend(term, pid, pid | nil) :: pid
  def start_suspend(msg, runtime, input)
      when is_pid(runtime) and (is_nil(input) or is_pid(input)) do
    spawn_link(fn ->
      result = run_external(runtime, input, fn -> do_suspend() end)
      send(runtime, {:terra_external, self(), msg, result})
    end)
  end

  defp run_external(runtime, input, fun) do
    if input, do: Terra.Input.pause(input)

    try do
      case GenServer.call(runtime, :external_begin) do
        :ok ->
          case Terra.Terminal.leave_for_external() do
            :ok ->
              try do
                fun.()
              after
                _ = Terra.Terminal.resume_after_external()
              end

            {:error, reason} ->
              {:error, reason}
          end

        {:error, :busy} ->
          {:error, :busy}
      end
    after
      if input, do: Terra.Input.resume(input)
    end
  end

  # Runs on the inherited TTY so interactive editors work. Stdout is not
  # captured (`:nouse_stdio`); the result lines list is therefore usually empty.
  defp run_exec(cmd) when is_binary(cmd) do
    case System.find_executable("sh") do
      nil -> {:error, :no_shell}
      sh -> run_tty_port(sh, ["-c", cmd])
    end
  end

  defp run_exec({exe, args}) when is_binary(exe) and is_list(args) do
    run_tty_port(exe, args)
  end

  defp run_tty_port(exe, args) do
    port =
      Port.open({:spawn_executable, exe}, [
        :binary,
        :exit_status,
        :nouse_stdio,
        args: args
      ])

    receive do
      {^port, {:exit_status, status}} ->
        close_exec_port(port)
        {:ok, {[], status}}
    end
  rescue
    error in ErlangError -> {:error, error.original}
    error -> {:error, error}
  end

  defp close_exec_port(port) do
    if Port.info(port) != nil, do: Port.close(port)
    :ok
  rescue
    _error -> :ok
  end

  defp do_suspend do
    case Terra.Terminal.info() do
      %{real_tty?: true} ->
        if unix_signal_suspend() do
          :ok
        else
          {:error, :suspend_failed}
        end

      _other ->
        # Capture / headless: leave+resume already exercised the restore path.
        :ok
    end
  rescue
    error -> {:error, error}
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  # Best-effort Unix job-control suspend. Only called when owning a real TTY.
  defp unix_signal_suspend do
    case :os.type() do
      {:unix, _} ->
        os_pid = System.pid()

        case System.cmd("kill", ["-TSTP", os_pid], stderr_to_stdout: true) do
          {_out, 0} ->
            Process.sleep(10)
            true

          _other ->
            false
        end

      _other ->
        false
    end
  rescue
    _error -> false
  end

  defp shell_quote(path) do
    "'" <> String.replace(path, "'", "'\"'\"'") <> "'"
  end

  defp run_port(cmd) do
    port =
      Port.open({:spawn_executable, "/bin/sh"}, [
        :binary,
        :stream,
        :exit_status,
        :stderr_to_stdout,
        args: ["-c", cmd]
      ])

    collect(port, :erlang.monitor(:port, port), [])
  rescue
    error in ErlangError -> {:error, error.original}
  end

  defp collect(port, monitor, chunks) do
    receive do
      {^port, {:data, data}} ->
        collect(port, monitor, [data | chunks])

      {^port, {:exit_status, status}} ->
        :erlang.demonitor(monitor, [:flush])
        {:ok, {to_lines(chunks), status}}

      {:DOWN, ^monitor, :port, ^port, reason} ->
        {:error, reason}
    end
  end

  defp to_lines(chunks) do
    chunks
    |> Enum.reverse()
    |> IO.iodata_to_binary()
    |> String.split("\n", trim: true)
  end

  defp stream_main(cmd, msg, line?, runtime, id) do
    case open_stream_port(cmd) do
      {:ok, port} ->
        monitor = :erlang.monitor(:port, port)
        stream_loop(port, monitor, runtime, id, msg, line?, "")

      {:error, reason} ->
        send(runtime, {:terra_stream, self(), msg, {:error, reason}})
    end
  end

  defp open_stream_port(cmd) do
    port =
      Port.open({:spawn_executable, "/bin/sh"}, [
        :binary,
        :stream,
        :exit_status,
        :stderr_to_stdout,
        args: ["-c", cmd]
      ])

    {:ok, port}
  rescue
    error in ErlangError -> {:error, error.original}
  end

  defp stream_loop(port, monitor, runtime, id, msg, line?, buffer) do
    receive do
      {^port, {:data, data}} when is_binary(data) ->
        buffer = emit_data(data, buffer, line?, runtime, id, msg)
        stream_loop(port, monitor, runtime, id, msg, line?, buffer)

      {^port, {:exit_status, status}} ->
        :erlang.demonitor(monitor, [:flush])
        flush_line_buffer(buffer, line?, runtime, id, msg)
        send(runtime, {:terra_stream, self(), msg, {:exit, status, id}})

      {:DOWN, ^monitor, :port, ^port, reason} ->
        flush_line_buffer(buffer, line?, runtime, id, msg)
        send(runtime, {:terra_stream, self(), msg, {:error, reason}})

      {:terra_port_write, iodata, reply_msg} ->
        result =
          try do
            true = Port.command(port, iodata)
            :ok
          rescue
            error in ErlangError -> {:error, error.original}
          catch
            :error, reason -> {:error, reason}
          end

        send(runtime, {:terra_stream_write, self(), reply_msg, result})
        stream_loop(port, monitor, runtime, id, msg, line?, buffer)

      :terra_port_kill ->
        :erlang.demonitor(monitor, [:flush])
        close_port(port)
        drain_port(port)
        flush_line_buffer(buffer, line?, runtime, id, msg)
        send(runtime, {:terra_stream, self(), msg, {:exit, :killed, id}})
    end
  end

  defp emit_data(data, buffer, false, runtime, id, msg) do
    if data != "" do
      send(runtime, {:terra_stream, self(), msg, {:chunk, data, id}})
    end

    buffer
  end

  defp emit_data(data, buffer, true, runtime, id, msg) do
    emit_lines(buffer <> data, runtime, id, msg)
  end

  defp emit_lines(buffer, runtime, id, msg) do
    case String.split(buffer, "\n", parts: 2) do
      [line, rest] ->
        send(runtime, {:terra_stream, self(), msg, {:line, line, id}})
        emit_lines(rest, runtime, id, msg)

      [rest] ->
        rest
    end
  end

  defp flush_line_buffer("", _line?, _runtime, _id, _msg), do: :ok

  defp flush_line_buffer(buffer, true, runtime, id, msg) do
    send(runtime, {:terra_stream, self(), msg, {:line, buffer, id}})
  end

  defp flush_line_buffer(_buffer, false, _runtime, _id, _msg), do: :ok

  defp close_port(port) do
    Port.close(port)
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp drain_port(port) do
    receive do
      {^port, {:data, _data}} -> drain_port(port)
      {^port, {:exit_status, _status}} -> :ok
    after
      0 -> :ok
    end
  end
end
