defmodule Terra.BatchSequenceTaskTest do
  use ExUnit.Case, async: true

  defmodule BatchApp do
    @moduledoc false
    use Terra

    def init(opts) do
      path_a = Keyword.fetch!(opts, :path_a)
      path_b = Keyword.fetch!(opts, :path_b)

      {%{a: nil, b: nil},
       [
         {:batch,
          [
            {:read_file, path_a, :got_a},
            {:read_file, path_b, :got_b}
          ]}
       ]}
    end

    def update({:got_a, result}, state), do: %{state | a: result}
    def update({:got_b, result}, state), do: %{state | b: result}
    def update(_event, state), do: state

    def view(state), do: box(text("a=#{inspect(state.a)} b=#{inspect(state.b)}"))
  end

  defmodule SequenceApp do
    @moduledoc false
    use Terra

    def init(_opts) do
      {%{order: [], phase: :start},
       [
         {:sequence,
          [
            {:tick, 10, :first},
            {:tick, 10, :second}
          ]}
       ]}
    end

    def update(:first, state) do
      %{state | order: state.order ++ [:first], phase: :after_first}
    end

    def update(:second, state) do
      %{state | order: state.order ++ [:second], phase: :done}
    end

    def update(_event, state), do: state

    def view(state), do: box(text(inspect(state.order)))
  end

  defmodule SequenceGateFileApp do
    @moduledoc false
    use Terra

    # Proves the second command starts only after the first result: the file is
    # created in the :create tick handler, then read_file runs.
    def init(opts) do
      path = Keyword.fetch!(opts, :path)

      {%{path: path, loaded: nil, order: []},
       [
         {:sequence,
          [
            {:tick, 15, :create},
            {:read_file, path, :loaded}
          ]}
       ]}
    end

    def update(:create, %{path: path} = state) do
      File.write!(path, "ready")
      %{state | order: state.order ++ [:create]}
    end

    def update({:loaded, result}, state) do
      %{state | loaded: result, order: state.order ++ [:loaded]}
    end

    def update(_event, state), do: state

    def view(state), do: box(text(inspect(state.order)))
  end

  defmodule TaskApp do
    @moduledoc false
    use Terra

    def init(opts) do
      fun = Keyword.fetch!(opts, :fun)
      {%{result: nil}, [{:task, fun, :done}]}
    end

    def update({:done, result}, state), do: %{state | result: result}
    def update(_event, state), do: state

    def view(state), do: box(text(inspect(state.result)))
  end

  defmodule CoalesceApp do
    @moduledoc false
    use Terra

    def init(_opts), do: %{n: 0}

    def update({:bump, n}, state), do: %{state | n: n}
    def update(_event, state), do: state

    def view(state), do: box(text("n=#{state.n}"))
  end

  defmodule NestedBatchApp do
    @moduledoc false
    use Terra

    def init(opts) do
      path = Keyword.fetch!(opts, :path)

      {%{ticks: [], file: nil},
       [
         {:batch,
          [
            {:tick, 5, :t1},
            [{:tick, 5, :t2}],
            {:read_file, path, :file}
          ]}
       ]}
    end

    def update(:t1, state), do: %{state | ticks: state.ticks ++ [:t1]}
    def update(:t2, state), do: %{state | ticks: state.ticks ++ [:t2]}
    def update({:file, result}, state), do: %{state | file: result}
    def update(_event, state), do: state

    def view(state), do: box(text(inspect(state)))
  end

  describe "batch" do
    test "starts children without waiting and both results arrive" do
      path_a = tmp("batch_a")
      path_b = tmp("batch_b")
      File.write!(path_a, "alpha")
      File.write!(path_b, "beta")

      machine = Terra.Test.start(BatchApp, app: [path_a: path_a, path_b: path_b])

      assert eventually(fn ->
               state = Terra.Test.state(machine)
               state.a != nil and state.b != nil
             end)

      assert Terra.Test.state(machine).a == {:ok, "alpha"}
      assert Terra.Test.state(machine).b == {:ok, "beta"}

      Terra.Test.stop(machine)
    end

    test "flattens nested lists inside batch" do
      path = tmp("batch_nested")
      File.write!(path, "ok")

      machine = Terra.Test.start(NestedBatchApp, app: [path: path])

      assert eventually(fn ->
               state = Terra.Test.state(machine)
               :t1 in state.ticks and :t2 in state.ticks and state.file != nil
             end)

      Terra.Test.stop(machine)
    end
  end

  describe "sequence" do
    test "delivers results in order" do
      machine = Terra.Test.start(SequenceApp)

      assert eventually(fn -> Terra.Test.state(machine).phase == :done end)
      assert Terra.Test.state(machine).order == [:first, :second]

      Terra.Test.stop(machine)
    end

    test "starts the second command only after the first result" do
      path = tmp("seq_gate")
      File.rm(path)

      machine = Terra.Test.start(SequenceGateFileApp, app: [path: path])

      assert eventually(fn -> Terra.Test.state(machine).order == [:create, :loaded] end)
      assert Terra.Test.state(machine).loaded == {:ok, "ready"}

      Terra.Test.stop(machine)
    end
  end

  describe "task" do
    test "delivers {:ok, value} on success" do
      machine = Terra.Test.start(TaskApp, app: [fun: fn -> 21 * 2 end])

      assert eventually(fn -> Terra.Test.state(machine).result != nil end)
      assert Terra.Test.state(machine).result == {:ok, 42}

      Terra.Test.stop(machine)
    end

    test "delivers {:error, exception} when the fun raises" do
      machine =
        Terra.Test.start(TaskApp,
          app: [fun: fn -> raise ArgumentError, "boom" end]
        )

      assert eventually(fn -> Terra.Test.state(machine).result != nil end)
      assert {:error, %ArgumentError{message: "boom"}} = Terra.Test.state(machine).result

      Terra.Test.stop(machine)
    end
  end

  describe "coalesce_ms" do
    test "default off paints every update" do
      machine = Terra.Test.start(CoalesceApp)
      base = Terra.Test.paint_count(machine)

      for n <- 1..8, do: Terra.Test.inject(machine, {:bump, n})
      # Casts are processed before the following call.
      assert Terra.Test.state(machine).n == 8
      assert Terra.Test.paint_count(machine) == base + 8

      Terra.Test.stop(machine)
    end

    test "when enabled, a burst paints fewer times than updates" do
      machine = Terra.Test.start(CoalesceApp, coalesce_ms: 40)
      base = Terra.Test.paint_count(machine)

      for n <- 1..12, do: Terra.Test.inject(machine, {:bump, n})
      mid = Terra.Test.paint_count(machine)
      assert Terra.Test.state(machine).n == 12
      # Within the coalesce window, paints stay near the initial frame.
      assert mid <= base + 1

      assert eventually(fn -> Terra.Test.paint_count(machine) > mid end)
      assert Terra.Test.state(machine).n == 12
      final = Terra.Test.paint_count(machine)
      assert final < base + 12
      assert final >= mid + 1

      Terra.Test.stop(machine)
    end
  end

  defp tmp(label) do
    path =
      Path.join(
        System.tmp_dir!(),
        "terra_#{label}_#{System.unique_integer([:positive])}.txt"
      )

    on_exit(fn -> File.rm(path) end)
    path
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
