defmodule Terra do
  @moduledoc """
  Zero-dependency TUI library for Elixir (please use OTP 28+) built around an Elm loop.

  An app is a module that implements `Terra.App`. `use Terra` wires up the
  behaviour, imports the layout primitives, and gives you the default
  `event_to_msg/2`:

      defmodule Counter do
        use Terra

        def init(_opts), do: 0

        def update({:char, "j"}, count), do: count + 1
        def update({:char, "k"}, count), do: count - 1
        def update({:char, "q"}, count), do: {:quit, count}
        def update(_event, count), do: count

        def view(count) do
          box([text("Count: \#{count}"), text("j/k to change, q to quit")])
        end
      end

      Terra.run(Counter)

  `run/1` takes the terminal, drives the loop, and gives the terminal back on
  `:quit`, `:interrupt`, or a callback crash. See `Terra.App` for the callbacks,
  `Terra.View` for the primitives, and `Terra.Test` for headless tests.
  """

  @type event :: Terra.Input.event()
  @type command :: Terra.App.command()

  @doc """
  Marks a module as a Terra app.

  Adds `@behaviour Terra.App`, imports `Terra.View` so `text/2`, `vstack/2`,
  `hstack/2`, `box/2`, `spacer/1` and `overlay/3` are available unqualified, and
  defines an overridable `event_to_msg/2` that passes events through unchanged.
  """
  defmacro __using__(_opts) do
    quote do
      @behaviour Terra.App
      import Terra.View

      @impl Terra.App
      def event_to_msg(event, _state), do: event

      defoverridable event_to_msg: 2
    end
  end

  @doc """
  Runs a Terra app and returns `{:ok, final_state}` when it quits.

  The terminal is restored on every exit path. If a callback raises, the terminal
  is restored first and then the original error is re-raised, so it is never
  swallowed. Missing callbacks raise `ArgumentError` before anything starts.

  Inside IEx it returns `{:error, :shell_running}` without touching the screen:
  the IEx shell owns the terminal, so keys could not be read one at a time. Run
  apps with `mix run app.exs` or `elixir app.exs` instead.

  Options are forwarded to `Terra.Runtime` (see its moduledoc), including
  `:terminal` (set `false` for a headless run), `:app` (options for `init/1`) and
  `:events`.
  """
  @spec run(module, keyword) :: {:ok, term} | {:error, term} | no_return
  def run(module, opts \\ []), do: Terra.Runtime.run(module, opts)

  @doc """
  Routes Logger output to `path` so debug logs do not corrupt the alternate screen.

  Removes the default console logger handler and installs a file handler
  (`:terra_file`). Returns `{:ok, expanded_path}` or `{:error, reason}`.

  Call this before `Terra.run/1` when you need file logging while the TUI is
  live. Tests that call it should restore the default handler in `on_exit`.
  """
  @spec log_to_file(Path.t()) :: {:ok, String.t()} | {:error, term}
  def log_to_file(path) when is_binary(path) do
    path = Path.expand(path)
    dir = Path.dirname(path)

    with :ok <- ensure_log_dir(dir),
         :ok <- remove_handler(:default),
         :ok <- remove_handler(:terra_file),
         :ok <- add_file_handler(path) do
      {:ok, path}
    end
  end

  defp ensure_log_dir("."), do: :ok
  defp ensure_log_dir(dir), do: File.mkdir_p(dir)

  defp remove_handler(id) do
    case :logger.remove_handler(id) do
      :ok -> :ok
      {:error, {:not_found, _}} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp add_file_handler(path) do
    # Debug helpers need info/debug through; the default primary level is :notice.
    :ok = :logger.set_primary_config(:level, :debug)

    config = %{
      level: :all,
      config: %{
        file: String.to_charlist(path),
        filesync_repeat_interval: :no_repeat
      },
      formatter:
        {:logger_formatter,
         %{
           template: [:time, " ", :level, ": ", :msg, "\n"]
         }}
    }

    :logger.add_handler(:terra_file, :logger_std_h, config)
  end
end
