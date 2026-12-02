defmodule Terra.ClipboardLogTest.CaptureBackend do
  @moduledoc false
  @behaviour Terra.Terminal.Backend

  @name __MODULE__

  def start do
    case Agent.start(fn -> initial() end, name: @name) do
      {:ok, pid} ->
        pid

      {:error, {:already_started, pid}} ->
        Agent.update(@name, fn _ -> initial() end)
        pid
    end
  end

  def stop do
    if Process.whereis(@name), do: Agent.stop(@name)
  end

  def output, do: Agent.get(@name, & &1).writes |> Enum.reverse() |> IO.iodata_to_binary()

  defp initial, do: %{writes: [], encoding: :unicode, isig: :on, raw?: false, size: {80, 24}}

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
  def size, do: {:ok, Agent.get(@name, & &1).size}

  @impl true
  def enter_raw, do: :ok

  @impl true
  def leave_raw, do: :ok

  @impl true
  def set_isig(_flag), do: :ok
end

defmodule Terra.ClipboardLogTest do
  use ExUnit.Case, async: false

  require Logger

  alias Terra.ClipboardLogTest.CaptureBackend
  alias Terra.Terminal.ANSI

  setup do
    CaptureBackend.start()

    on_exit(fn ->
      Terra.Terminal.exit()
      CaptureBackend.stop()
      restore_default_logger()
    end)

    :ok
  end

  describe "OSC 52 clipboard" do
    test "ANSI.clipboard_copy/1 encodes the payload as base64" do
      assert ANSI.clipboard_copy("hi") == "\e]52;c;" <> Base.encode64("hi") <> "\a"
    end

    test "Terminal.copy/1 writes OSC 52 through the capture backend" do
      assert {:ok, _} = Terra.Terminal.enter(backend: CaptureBackend)
      assert :ok = Terra.Terminal.copy("hello")

      output = CaptureBackend.output()
      assert output =~ ANSI.clipboard_copy("hello")
      assert output =~ Base.encode64("hello")
    end
  end

  describe "Terra.log_to_file/1" do
    test "writes logger output to the file and not to the capture backend" do
      path = Path.join(System.tmp_dir!(), "terra-us11-#{System.unique_integer([:positive])}.log")
      on_exit(fn -> File.rm(path) end)

      assert {:ok, ^path} = Terra.log_to_file(path)
      assert {:ok, _} = Terra.Terminal.enter(backend: CaptureBackend)

      before = CaptureBackend.output()
      Logger.info("terra-us11-log-line")
      assert :ok = :logger_std_h.filesync(:terra_file)
      after_log = CaptureBackend.output()

      assert after_log == before
      refute after_log =~ "terra-us11-log-line"

      assert File.read!(path) =~ "terra-us11-log-line"
    end

    test "creates parent directories when needed" do
      dir =
        Path.join(System.tmp_dir!(), "terra-us11-dir-#{System.unique_integer([:positive])}")

      path = Path.join(dir, "nested/debug.log")
      on_exit(fn -> File.rm_rf(dir) end)

      assert {:ok, ^path} = Terra.log_to_file(path)
      assert File.exists?(path)
    end
  end

  defp restore_default_logger do
    _ = :logger.remove_handler(:terra_file)

    case :logger.get_handler_config(:default) do
      {:ok, _} ->
        :ok

      {:error, _} ->
        :logger.add_handler(:default, :logger_std_h, %{
          config: %{type: :standard_io},
          formatter: Logger.default_formatter()
        })
    end
  end
end
