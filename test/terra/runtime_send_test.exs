defmodule Terra.RuntimeSendTest.Bump do
  @moduledoc false
  use Terra

  def init(_opts), do: 0

  def update(:bump, count), do: count + 1
  def update({:char, "q"}, count), do: {:quit, count}
  def update(_msg, count), do: count

  def view(count), do: box(text("Count: #{count}"))
end

defmodule Terra.RuntimeSendTest do
  use ExUnit.Case, async: true

  alias Terra.Runtime
  alias Terra.RuntimeSendTest.Bump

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

  describe "Terra.Runtime.send/2" do
    test "casts a message into update/2 and re-renders" do
      machine = Terra.Test.start(Bump)

      assert Runtime.send(machine, :bump) == :ok
      assert Terra.Test.state(machine) == 1
      assert Terra.Test.render(machine) =~ "Count: 1"

      assert Runtime.send(machine, :bump) == :ok
      assert Terra.Test.state(machine) == 2

      Runtime.stop(machine)
    end

    test "delivers from another process" do
      machine = Terra.Test.start(Bump)
      parent = self()

      spawn(fn ->
        result = Runtime.send(machine, :bump)
        send(parent, {:sent, result})
      end)

      assert_receive {:sent, :ok}
      assert eventually(fn -> Terra.Test.state(machine) == 1 end)

      Runtime.stop(machine)
    end

    test "returns {:error, :noproc} after quit without crashing the caller" do
      machine = Terra.Test.start(Bump)
      ref = Process.monitor(machine)

      Terra.Test.send_keys(machine, "q")
      assert_receive {:DOWN, ^ref, :process, ^machine, :normal}

      assert Runtime.send(machine, :bump) == {:error, :noproc}
      assert Process.alive?(self())
    end

    test "returns {:error, :noproc} after stop" do
      machine = Terra.Test.start(Bump)
      Runtime.stop(machine)

      assert Runtime.send(machine, :bump) == {:error, :noproc}
    end
  end

  describe "Terra.Test.inject/2" do
    test "updates state and the render snapshot" do
      machine = Terra.Test.start(Bump)

      assert machine |> Terra.Test.inject(:bump) |> Terra.Test.state() == 1
      assert Terra.Test.render(machine) =~ "Count: 1"

      Terra.Test.inject(machine, :bump)
      assert Terra.Test.state(machine) == 2
      assert Terra.Test.render(machine) =~ "Count: 2"

      Runtime.stop(machine)
    end

    test "does not crash the test process after quit" do
      machine = Terra.Test.start(Bump)
      ref = Process.monitor(machine)

      Terra.Test.send_keys(machine, "q")
      assert_receive {:DOWN, ^ref, :process, ^machine, :normal}

      assert Terra.Test.inject(machine, :bump) == machine
      assert Process.alive?(self())
    end
  end
end
