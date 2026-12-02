defmodule Terra.CommandTest do
  use ExUnit.Case, async: true

  defmodule FileApp do
    @moduledoc false
    use Terra

    def init(opts), do: {%{result: nil}, [{:read_file, Keyword.fetch!(opts, :path), :loaded}]}

    def update({:loaded, result}, state), do: %{state | result: result}
    def update(_event, state), do: state

    def view(state), do: box(text("result: #{inspect(state.result)}"))
  end

  defmodule PortApp do
    @moduledoc false
    use Terra

    def init(_opts), do: %{result: nil}

    def update({:char, "r"}, state), do: {state, [{:port, "echo hello", :ran}]}
    def update({:ran, result}, state), do: %{state | result: result}
    def update(_event, state), do: state

    def view(state), do: box(text("result: #{inspect(state.result)}"))
  end

  defmodule ExitApp do
    @moduledoc false
    use Terra

    def init(opts), do: {%{result: nil}, [{:port, Keyword.fetch!(opts, :cmd), :ran}]}

    def update({:ran, result}, state), do: %{state | result: result}
    def update({:char, "q"}, state), do: {:quit, state}
    def update(_event, state), do: state

    def view(state), do: box(text("result: #{inspect(state.result)}"))
  end

  defmodule StreamApp do
    @moduledoc false
    use Terra

    def init(opts) do
      cmd = Keyword.get(opts, :cmd, "printf 'a'; printf 'b'; printf 'c'")
      stream_opts = Keyword.get(opts, :stream_opts, [])

      command =
        case stream_opts do
          [] -> {:stream, cmd, :streamed}
          opts -> {:stream, cmd, :streamed, opts}
        end

      {%{chunks: [], lines: [], exit: nil, id: nil, error: nil}, [command]}
    end

    def update({:streamed, {:chunk, data, id}}, state) do
      %{state | chunks: state.chunks ++ [data], id: id}
    end

    def update({:streamed, {:line, data, id}}, state) do
      %{state | lines: state.lines ++ [data], id: id}
    end

    def update({:streamed, {:exit, status, id}}, state) do
      %{state | exit: status, id: id}
    end

    def update({:streamed, {:error, reason}}, state) do
      %{state | error: reason}
    end

    def update({:char, "q"}, state), do: {:quit, state}
    def update(_event, state), do: state

    def view(state), do: box(text("chunks: #{length(state.chunks)} exit: #{inspect(state.exit)}"))
  end

  defmodule StreamWriteApp do
    @moduledoc false
    use Terra

    def init(_opts) do
      # Print one chunk so the app learns the stream id, then block on cat for write/kill.
      {%{id: nil, exit: nil, writes: [], results: []},
       [{:stream, "printf 'ready\\n'; cat", :streamed}]}
    end

    def update({:streamed, {:chunk, _data, id}}, state), do: %{state | id: id}

    def update({:streamed, {:exit, status, id}}, state) do
      %{state | id: id, exit: status}
    end

    def update({:streamed, {:error, reason}}, state), do: %{state | exit: {:error, reason}}

    def update(:do_write, state) do
      {state, [{:port_write, state.id, "hello\n", :wrote}]}
    end

    def update({:wrote, result}, state) do
      %{state | writes: state.writes ++ [result]}
    end

    def update(:do_kill, state) do
      {state, [{:port_kill, state.id, :killed}]}
    end

    def update({:killed, {:exit, status, id}}, state) do
      %{state | exit: status, id: id}
    end

    def update({:killed, other}, state), do: %{state | exit: other}

    def update(:unknown_write, state) do
      {state, [{:port_write, make_ref(), "x", :wrote}]}
    end

    def update(:unknown_kill, state) do
      {state, [{:port_kill, make_ref(), :killed}]}
    end

    def update({:char, "q"}, state), do: {:quit, state}
    def update(_event, state), do: state

    def view(state), do: box(text("exit: #{inspect(state.exit)}"))
  end

  defmodule StaleIdApp do
    @moduledoc false
    use Terra

    def init(opts), do: %{id: Keyword.fetch!(opts, :id), result: nil}

    def update(:write, state), do: {state, [{:port_write, state.id, "x", :result}]}
    def update(:kill, state), do: {state, [{:port_kill, state.id, :result}]}
    def update({:result, result}, state), do: %{state | result: result}
    def update(_event, state), do: state

    def view(state), do: box(text(inspect(state.result)))
  end

  describe "read_file command" do
    test "init/1 can schedule a read and the result arrives as {msg, {:ok, data}}" do
      path =
        Path.join(
          System.tmp_dir!(),
          "terra_command_test_#{System.unique_integer([:positive])}.txt"
        )

      File.write!(path, "hello terra")
      on_exit(fn -> File.rm(path) end)

      machine = Terra.Test.start(FileApp, app: [path: path])

      assert eventually(fn -> Terra.Test.state(machine).result != nil end)
      assert Terra.Test.state(machine).result == {:ok, "hello terra"}

      Terra.Test.stop(machine)
    end

    test "a missing file arrives as {msg, {:error, reason}}" do
      path =
        Path.join(
          System.tmp_dir!(),
          "terra_command_test_missing_#{System.unique_integer([:positive])}"
        )

      machine = Terra.Test.start(FileApp, app: [path: path])

      assert eventually(fn -> Terra.Test.state(machine).result != nil end)
      assert {:error, reason} = Terra.Test.state(machine).result
      assert reason in [:enoent, :eacces]

      Terra.Test.stop(machine)
    end
  end

  describe "port command" do
    test "update/2 can schedule a port and the result arrives as {msg, {:ok, {lines, status}}}" do
      machine = Terra.Test.start(PortApp)

      Terra.Test.send_keys(machine, "r")

      assert eventually(fn -> Terra.Test.state(machine).result != nil end)
      assert Terra.Test.state(machine).result == {:ok, {["hello"], 0}}

      Terra.Test.stop(machine)
    end

    test "a non-zero exit status is data, not an error" do
      machine =
        Terra.Test.start(ExitApp, app: [cmd: "echo out && exit 3"])

      assert eventually(fn -> Terra.Test.state(machine).result != nil end)
      assert Terra.Test.state(machine).result == {:ok, {["out"], 3}}

      Terra.Test.stop(machine)
    end

    test "quitting while a port runs still stops cleanly" do
      machine = Terra.Test.start(ExitApp, app: [cmd: "sleep 30"])
      ref = Process.monitor(machine)

      Terra.Test.send_keys(machine, [{:char, "q"}])
      assert_receive {:DOWN, ^ref, :process, ^machine, :normal}
    end
  end

  describe "stream command" do
    test "delivers chunks before exit with a stable id" do
      machine = Terra.Test.start(StreamApp)

      assert eventually(fn -> Terra.Test.state(machine).exit != nil end)
      state = Terra.Test.state(machine)

      assert state.chunks != []
      assert Enum.join(state.chunks) == "abc"
      assert is_reference(state.id)
      assert state.exit == 0

      Terra.Test.stop(machine)
    end

    test "line: true splits on newlines and flushes a partial final line" do
      machine =
        Terra.Test.start(StreamApp,
          app: [cmd: "printf 'one\\ntwo\\npartial'", stream_opts: [line: true]]
        )

      assert eventually(fn -> Terra.Test.state(machine).exit != nil end)
      state = Terra.Test.state(machine)

      assert state.lines == ["one", "two", "partial"]
      assert state.exit == 0
      assert is_reference(state.id)

      Terra.Test.stop(machine)
    end

    test "skips empty output and still exits" do
      machine = Terra.Test.start(StreamApp, app: [cmd: "true"])

      assert eventually(fn -> Terra.Test.state(machine).exit != nil end)
      state = Terra.Test.state(machine)

      assert state.chunks == []
      assert state.exit == 0

      Terra.Test.stop(machine)
    end

    test "quitting while a stream runs still stops cleanly" do
      machine = Terra.Test.start(StreamApp, app: [cmd: "sleep 30"])
      ref = Process.monitor(machine)

      Terra.Test.send_keys(machine, [{:char, "q"}])
      assert_receive {:DOWN, ^ref, :process, ^machine, :normal}
    end
  end

  describe "port_write and port_kill" do
    test "write returns :ok and kill yields {:exit, :killed, id}" do
      machine = Terra.Test.start(StreamWriteApp)

      assert eventually(fn -> Terra.Test.state(machine).id != nil end)

      # cat produces no output until stdin has data; id is assigned at start.
      # Give the runner a moment to open the port before write.
      Process.sleep(20)

      GenServer.call(machine, {:keys, [:do_write]})
      assert eventually(fn -> Terra.Test.state(machine).writes != [] end)
      assert Terra.Test.state(machine).writes == [:ok]

      GenServer.call(machine, {:keys, [:do_kill]})
      assert eventually(fn -> Terra.Test.state(machine).exit == :killed end)
      assert is_reference(Terra.Test.state(machine).id)

      Terra.Test.stop(machine)
    end

    test "unknown id returns {:error, :unknown_id}" do
      machine = Terra.Test.start(StreamWriteApp)
      assert eventually(fn -> Terra.Test.state(machine).id != nil end)
      Process.sleep(20)

      GenServer.call(machine, {:keys, [:unknown_write]})
      assert eventually(fn -> {:error, :unknown_id} in Terra.Test.state(machine).writes end)

      GenServer.call(machine, {:keys, [:unknown_kill]})
      assert eventually(fn -> Terra.Test.state(machine).exit == {:error, :unknown_id} end)

      Terra.Test.stop(machine)
    end

    test "write and kill after natural exit return unknown_id" do
      machine = Terra.Test.start(StreamApp, app: [cmd: "printf done"])
      assert eventually(fn -> Terra.Test.state(machine).exit != nil end)
      id = Terra.Test.state(machine).id
      Terra.Test.stop(machine)

      stale = Terra.Test.start(StaleIdApp, app: [id: id])
      GenServer.call(stale, {:keys, [:write]})
      assert eventually(fn -> Terra.Test.state(stale).result == {:error, :unknown_id} end)

      GenServer.call(stale, {:keys, [:kill]})
      assert eventually(fn -> Terra.Test.state(stale).result == {:error, :unknown_id} end)

      Terra.Test.stop(stale)
    end
  end

  defp eventually(fun, attempts \\ 200) do
    Enum.reduce_while(1..attempts, false, fn _attempt, _acc ->
      if fun.() do
        {:halt, true}
      else
        Process.sleep(5)
        {:cont, false}
      end
    end)
  end
end
