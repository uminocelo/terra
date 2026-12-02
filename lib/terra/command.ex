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

  A non-zero exit status is not an error: the command ran and produced output,
  and the app decides what that output means (a failing `mix test` run is still
  parseable). `{:error, reason}` means there is no usable output.

  `view/1` is never invoked to run a command; results arrive in `update/2` like
  any other message, and the terminal restore contract is unchanged.
  """

  @type stream_id :: reference()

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

  @doc false
  @spec start_stream(binary, term, keyword, pid, stream_id) :: pid
  def start_stream(cmd, msg, opts, runtime, id)
      when is_binary(cmd) and is_list(opts) and is_pid(runtime) and is_reference(id) do
    line? = Keyword.get(opts, :line, false)

    spawn_link(fn ->
      stream_main(cmd, msg, line?, runtime, id)
    end)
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
