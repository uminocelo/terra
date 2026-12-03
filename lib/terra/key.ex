defmodule Terra.Key do
  @moduledoc """
  Declare key bindings once and reuse them for matching and help.

  A binding is a map with `:id`, `:keys` (one or more events), and `:help`
  (human-readable label). Build the list with `bind/1`:

      bindings = Terra.Key.bind([
        {:quit, [{:char, "q"}, :esc], "Quit"},
        {:help, [{:char, "?"}], "Toggle help"},
        {:palette, [{:ctrl, :k}, {:char, ":"}], "Command palette"}
      ])

      Terra.Key.match(bindings, {:ctrl, :k})
      #=> {:ok, :palette}

      Terra.Key.match(bindings, {:char, "x"})
      #=> :unbound

  `help_short/1` and `help_full/1` derive both help surfaces from the same list so
  the footer hints and the full help page cannot drift. Rendering belongs in
  `Terra.Widget.help_short/1` and `Terra.Widget.help_full/1`.
  """

  @type id :: atom
  @type binding :: %{id: id, keys: [Terra.event()], help: binary}
  @type t :: [binding]

  @doc """
  Normalizes a list of binding specs into binding maps.

  Accepted forms:

  - `{id, keys, help}` where `keys` is one event or a list of events
  - `%{id: id, keys: keys, help: help}`
  """
  @spec bind([tuple | map]) :: t
  def bind(specs) when is_list(specs) do
    Enum.map(specs, &normalize_binding/1)
  end

  @doc """
  Looks up the first binding whose `:keys` include `event`.

  Returns `{:ok, id}` or `:unbound`.
  """
  @spec match(t, Terra.event()) :: {:ok, id} | :unbound
  def match(bindings, event) when is_list(bindings) do
    case Enum.find(bindings, fn %{keys: keys} -> event in keys end) do
      %{id: id} -> {:ok, id}
      nil -> :unbound
    end
  end

  @doc """
  Short help rows: `{keys_label, help}` for each binding, suitable for a footer.
  """
  @spec help_short(t) :: [{binary, binary}]
  def help_short(bindings) when is_list(bindings) do
    Enum.map(bindings, fn %{keys: keys, help: help} ->
      {format_keys(keys), help}
    end)
  end

  @doc """
  Full help rows: same data as `help_short/1`, kept as a separate name so call
  sites can grow richer formatting later without changing the short path.
  """
  @spec help_full(t) :: [{binary, binary}]
  def help_full(bindings) when is_list(bindings), do: help_short(bindings)

  @doc "Formats one or more events the way help views show them."
  @spec format_keys([Terra.event()] | Terra.event()) :: binary
  def format_keys(keys) when is_list(keys) do
    keys |> Enum.map(&format_key/1) |> Enum.join("/")
  end

  def format_keys(key), do: format_key(key)

  @doc "Formats a single event for help text."
  @spec format_key(Terra.event()) :: binary
  def format_key({:char, grapheme}) when is_binary(grapheme), do: grapheme
  def format_key({:ctrl, name}) when is_atom(name), do: "ctrl+" <> Atom.to_string(name)
  def format_key({:shift, :enter}), do: "shift+enter"
  def format_key({:shift, :tab}), do: "shift+tab"
  def format_key({:shift, {:char, grapheme}}), do: "shift+" <> grapheme
  def format_key({:shift, name}) when is_atom(name), do: "shift+" <> Atom.to_string(name)
  def format_key({:alt, :enter}), do: "alt+enter"
  def format_key({:alt, {:char, grapheme}}), do: "alt+" <> grapheme
  def format_key({:alt, name}) when is_atom(name), do: "alt+" <> Atom.to_string(name)
  def format_key(:esc), do: "esc"
  def format_key(:enter), do: "enter"
  def format_key(:tab), do: "tab"
  def format_key(:backspace), do: "backspace"
  def format_key(:delete), do: "delete"
  def format_key(:up), do: "up"
  def format_key(:down), do: "down"
  def format_key(:left), do: "left"
  def format_key(:right), do: "right"
  def format_key(:home), do: "home"
  def format_key(:end), do: "end"
  def format_key(:page_up), do: "pgup"
  def format_key(:page_down), do: "pgdn"
  def format_key(other), do: inspect(other)

  defp normalize_binding({id, keys, help})
       when is_atom(id) and is_binary(help) do
    %{id: id, keys: List.wrap(keys), help: help}
  end

  defp normalize_binding(%{id: id, keys: keys, help: help})
       when is_atom(id) and is_binary(help) do
    %{id: id, keys: List.wrap(keys), help: help}
  end
end
