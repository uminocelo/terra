defmodule Terra.ChatExampleTest do
  use ExUnit.Case, async: true

  @examples Path.expand("../../examples", __DIR__)

  setup_all do
    Code.require_file("chat_app.exs", @examples)
    :ok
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

  @chat_golden Path.expand("../fixtures/goldens/chat.txt", __DIR__)

  test "golden frame shows sidebar, log, and prompt" do
    snapshot = Terra.Test.render(Chat, width: 72, height: 22)

    assert snapshot =~ "sidebar"
    assert snapshot =~ "moon-a"
    assert snapshot =~ "prompt"
    assert snapshot =~ "Welcome to Terra chat"

    # Optional fixture: create/update with TERRA_UPDATE_GOLDENS=1.
    if File.exists?(@chat_golden) do
      assert :ok = Terra.Test.assert_golden(snapshot, @chat_golden)
    end
  end

  test "paste into prompt then feed_stream appends and sticks to bottom" do
    # Neutral live stream so Port output cannot interleave with feed_stream
    # (default_stream_cmd sleeps 0.15s and raced on CI OTP 29).
    machine =
      Terra.Test.start(Chat,
        width: 72,
        height: 22,
        app: [stream_cmd: "true"]
      )

    Terra.Test.send_keys(machine, [{:paste, "hello from paste"}])
    assert Terra.Test.state(machine).draft =~ "hello from paste"

    Terra.Test.send_keys(machine, [:enter])
    assert Terra.Test.state(machine).draft == ""
    assert Terra.Test.state(machine).log =~ "hello from paste"
    assert eventually(fn -> Terra.Test.state(machine).streaming? == false end)

    {_pid, id} =
      Terra.Test.feed_stream(machine, :bot, [
        {:chunk, "assistant: one "},
        {:chunk, "two "},
        {:chunk, "three\n"},
        {:exit, 0}
      ])

    assert is_reference(id)
    assert eventually(fn -> Terra.Test.state(machine).streaming? == false end)

    state = Terra.Test.state(machine)
    assert state.log =~ "assistant: one two three"
    refute state.log =~ "thinking about"
    assert state.stick == true

    frame = Terra.Test.render(machine)
    assert frame =~ "assistant: one"
    assert frame =~ "moon-a"

    Terra.Test.stop(machine)
  end

  test "cancel stops a live stream" do
    machine =
      Terra.Test.start(Chat,
        width: 72,
        height: 22,
        app: [stream_cmd: "printf '…'; sleep 30; printf done\\n"]
      )

    Terra.Test.send_keys(machine, "ping")
    Terra.Test.send_keys(machine, [:enter])

    assert eventually(fn -> is_reference(Terra.Test.state(machine).stream_id) end)

    Terra.Test.send_keys(machine, "c")
    assert eventually(fn -> Terra.Test.state(machine).streaming? == false end)
    assert Terra.Test.state(machine).log =~ "[cancelled]"

    Terra.Test.stop(machine)
  end

  test "system inject lands in the log" do
    machine = Terra.Test.start(Chat, width: 72, height: 22)

    Terra.Test.inject(machine, {:system, "moon-b-dev joined"})
    assert Terra.Test.state(machine).log =~ "[system] moon-b-dev joined"
    assert Terra.Test.render(machine) =~ "moon-b-dev joined"

    Terra.Test.stop(machine)
  end

  test "quit restores cleanly while a stream is running" do
    machine =
      Terra.Test.start(Chat,
        width: 72,
        height: 22,
        app: [stream_cmd: "printf '…'; sleep 30"]
      )

    Terra.Test.send_keys(machine, "x")
    Terra.Test.send_keys(machine, [:enter])
    assert eventually(fn -> Terra.Test.state(machine).streaming? end)

    ref = Process.monitor(machine)
    Terra.Test.send_keys(machine, "q")
    assert_receive {:DOWN, ^ref, :process, ^machine, :normal}
  end
end
