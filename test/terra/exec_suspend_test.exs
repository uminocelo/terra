defmodule Terra.ExecSuspendTest.CaptureBackend do
  @moduledoc false
  @behaviour Terra.Terminal.Backend

  @name __MODULE__

  def start do
    case Agent.start(fn -> %{writes: []} end, name: @name) do
      {:ok, pid} ->
        pid

      {:error, {:already_started, pid}} ->
        Agent.update(@name, fn _state -> %{writes: []} end)
        pid
    end
  end

  def stop do
    if pid = Process.whereis(@name) do
      try do
        Agent.stop(pid)
      catch
        :exit, _reason -> :ok
      end
    end

    :ok
  end

  def output do
    Agent.get(@name, fn state -> state.writes |> Enum.reverse() |> IO.iodata_to_binary() end)
  end

  @impl true
  def write(data) do
    Agent.update(@name, fn state ->
      %{state | writes: [IO.iodata_to_binary(data) | state.writes]}
    end)

    :ok
  end

  @impl true
  def encoding, do: :unicode

  @impl true
  def set_encoding(_encoding), do: :ok

  @impl true
  def terminal?, do: true

  @impl true
  def size, do: {:ok, {80, 24}}

  @impl true
  def enter_raw, do: :ok

  @impl true
  def leave_raw, do: :ok

  @impl true
  def set_isig(_flag), do: :ok
end

defmodule Terra.ExecSuspendTest.ExecApp do
  @moduledoc false
  use Terra

  def init(opts) do
    cmd = Keyword.fetch!(opts, :cmd)
    {%{result: nil}, [{:exec, cmd, :done}]}
  end

  def update({:done, result}, state), do: {:quit, %{state | result: result}}
  def update(_event, state), do: state

  def view(state), do: text("result=#{inspect(state.result)}")
end

defmodule Terra.ExecSuspendTest.SuspendApp do
  @moduledoc false
  use Terra

  def init(_opts), do: {%{result: nil}, [{:suspend, :resumed}]}

  def update({:resumed, result}, state), do: {:quit, %{state | result: result}}
  def update(_event, state), do: state

  def view(state), do: text("result=#{inspect(state.result)}")
end

defmodule Terra.ExecSuspendTest do
  use ExUnit.Case, async: false

  alias Terra.ExecSuspendTest.{CaptureBackend, ExecApp, SuspendApp}
  alias Terra.Terminal.ANSI
  alias Terra.{Command, Runtime, Terminal}

  setup do
    CaptureBackend.start()
    on_exit(&CaptureBackend.stop/0)
    on_exit(fn -> Terminal.exit() end)
    :ok
  end

  defp run_live(module, app_opts) do
    Runtime.run(module,
      terminal: true,
      terminal_backend: CaptureBackend,
      read: false,
      app: app_opts
    )
  end

  describe "{:exec, cmd, msg}" do
    test "runs a stub program and restores the terminal" do
      assert {:ok, state} = run_live(ExecApp, cmd: "printf 'hi\\n'")
      assert {:ok, {["hi"], 0}} = state.result

      output = CaptureBackend.output()
      assert output =~ ANSI.alt_screen(true)
      assert output =~ ANSI.alt_screen(false)
      # leave then resume then final exit — modes torn down at least once mid-run
      assert output =~ ANSI.cursor(:show)
    end

    test "tuple form with executable args" do
      assert {:ok, state} = run_live(ExecApp, cmd: {"/bin/echo", ["ok"]})
      assert {:ok, {["ok"], 0}} = state.result
    end

    test "start failure returns error without corrupting restore" do
      assert {:ok, state} = run_live(ExecApp, cmd: {"/no/such/terra-editor", []})
      assert {:error, _reason} = state.result

      assert eventually(fn -> Terminal.info() == nil end)
      assert CaptureBackend.output() =~ ANSI.alt_screen(false)
    end

    test "Command.editor/2 builds an exec using VISUAL/EDITOR" do
      previous = System.get_env("EDITOR")
      on_exit(fn -> restore_env("EDITOR", previous) end)
      System.put_env("EDITOR", "true")

      assert {:exec, cmd, :edited} = Command.editor("/tmp/x", :edited)
      assert cmd =~ "true"
      assert cmd =~ "/tmp/x"
    end
  end

  describe "{:suspend, msg}" do
    test "leave/resume round-trip on capture backend delivers :ok" do
      assert {:ok, state} = run_live(SuspendApp, [])
      assert state.result == :ok

      output = CaptureBackend.output()
      assert output =~ ANSI.alt_screen(false)
      assert output =~ ANSI.alt_screen(true)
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

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)
end
