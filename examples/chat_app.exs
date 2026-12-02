# Chat shell used by examples/chat.exs.
#
# Kept in its own file so tests can load the app without taking a terminal.
# Proves Terra 1.2: flex layout, viewport, textarea, streaming ports, optional inject.

defmodule Chat do
  @moduledoc """
  A minimal multi-pane chat TUI: moons sidebar, scrolling log, and a prompt.

  Layout uses `:grow` so the log fills the space between a fixed sidebar and a
  fixed-height prompt. Replies arrive from `{:stream, …}` (or from
  `Terra.Test.feed_stream/3` in tests). `c` cancels a live stream; Esc / Ctrl+C
  quits. External `Terra.Runtime.send/2` messages tagged `{:system, text}` land
  in the log (US-2).
  """

  use Terra

  alias Terra.{Focus, Widget}

  @sidebar_width 16
  @prompt_height 4
  @log_height 12

  @impl Terra.App
  def init(opts) do
    moons = Keyword.get(opts, :moons, ["moon-a", "moon-b-dev", "moon-c"])
    stream_cmd = Keyword.get(opts, :stream_cmd, nil)

    %{
      moons: moons,
      selected: 0,
      focus: :prompt,
      log: "Welcome to Terra chat.\nSelect a moon, type a prompt, Enter to send.\n",
      offset: 0,
      stick: true,
      draft: "",
      cursor: 0,
      stream_id: nil,
      streaming?: false,
      stream_cmd: stream_cmd
    }
  end

  @impl Terra.App
  def event_to_msg(event, state) do
    case Focus.event(event, Focus.ids(view(state)), state.focus) do
      {:focus, id} -> {:focus, id}
      :ignore -> event
    end
  end

  @impl Terra.App
  def update({:focus, id}, state), do: %{state | focus: id}

  def update({:system, text}, state) when is_binary(text) do
    append_log(state, "[system] #{text}\n")
  end

  def update({:bot, {:chunk, data, id}}, state) do
    state
    |> Map.put(:stream_id, id)
    |> Map.put(:streaming?, true)
    |> append_log(data)
  end

  def update({:bot, {:line, data, id}}, state) do
    state
    |> Map.put(:stream_id, id)
    |> Map.put(:streaming?, true)
    |> append_log(data <> "\n")
  end

  def update({:bot, {:exit, _status, _id}}, state) do
    %{state | stream_id: nil, streaming?: false}
  end

  def update({:bot, {:error, reason}}, state) do
    append_log(%{state | stream_id: nil, streaming?: false}, "[error] #{inspect(reason)}\n")
  end

  def update({:cancelled, {:exit, _status, _id}}, state) do
    append_log(%{state | stream_id: nil, streaming?: false}, "\n[cancelled]\n")
  end

  def update({:cancelled, {:error, :unknown_id}}, state) do
    %{state | stream_id: nil, streaming?: false}
  end

  def update({:char, "c"}, %{streaming?: true, stream_id: id} = state) when is_reference(id) do
    {state, [{:port_kill, id, :cancelled}]}
  end

  def update({:char, "q"}, state), do: {:quit, state}
  def update(:interrupt, state), do: {:quit, state}

  def update(event, %{focus: :prompt} = state) do
    case Widget.textarea_event(event, state.draft, state.cursor) do
      {:edit, draft, cursor} ->
        %{state | draft: draft, cursor: cursor}

      {:submit, draft} ->
        send_prompt(state, draft)

      :cancel ->
        {:quit, state}

      :ignore ->
        update_elsewhere(event, state)
    end
  end

  def update(event, %{focus: :log} = state) do
    case Widget.viewport_event(event, state.offset,
           height: @log_height,
           content: state.log,
           width: log_width()
         ) do
      {:scroll, offset, stick} ->
        %{state | offset: offset, stick: stick}

      :ignore ->
        update_elsewhere(event, state)
    end
  end

  def update(event, %{focus: :sidebar} = state) do
    case Widget.list_event(event, state.selected, length(state.moons)) do
      {:move, index} -> %{state | selected: index}
      {:chosen, index} -> %{state | selected: index}
      :cancel -> {:quit, state}
      :ignore -> update_elsewhere(event, state)
    end
  end

  def update(event, state), do: update_elsewhere(event, state)

  @impl Terra.App
  def view(state) do
    box(
      hstack([
        Focus.focus(:sidebar, sidebar(state)),
        vstack(
          [
            Focus.focus(:log, log_pane(state)),
            Focus.focus(:prompt, prompt_pane(state)),
            footer(state)
          ],
          grow: 1
        )
      ]),
      title: "terra chat",
      border: :rounded,
      padding: 0
    )
  end

  defp sidebar(state) do
    box(
      vstack([
        text("moons", bold: true, fg: :accent),
        Widget.list(state.moons,
          selected: state.selected,
          focused: state.focus == :sidebar,
          height: max(length(state.moons), 3)
        )
      ]),
      width: @sidebar_width,
      border: :line,
      title: "sidebar"
    )
  end

  defp log_pane(state) do
    box(
      Widget.viewport(state.log,
        offset: state.offset,
        height: @log_height,
        stick_bottom: state.stick,
        width: log_width()
      ),
      grow: 1,
      border: :line,
      title: log_title(state)
    )
  end

  defp prompt_pane(state) do
    box(
      Widget.textarea(state.draft,
        cursor: state.cursor,
        focused: state.focus == :prompt,
        placeholder: "message… (Enter send, Shift+Enter newline)",
        max_height: @prompt_height - 1,
        width: log_width()
      ),
      height: @prompt_height,
      border: :line,
      title: "prompt"
    )
  end

  defp footer(%{streaming?: true}),
    do: text("streaming…  c cancel  Tab focus  q quit", dim: true)

  defp footer(_state),
    do: text("Tab focus  Enter send  q quit", dim: true)

  defp log_title(%{streaming?: true, moons: moons, selected: i}),
    do: "#{Enum.at(moons, i)} (streaming)"

  defp log_title(%{moons: moons, selected: i}), do: Enum.at(moons, i, "chat")

  defp log_width, do: 40

  defp send_prompt(state, draft) do
    text = String.trim_trailing(draft)

    if text == "" do
      state
    else
      moon = Enum.at(state.moons, state.selected, "moon")
      state = append_log(%{state | draft: "", cursor: 0}, "#{moon}> #{text}\n")
      cmd = state.stream_cmd || default_stream_cmd(text)

      {%{state | streaming?: true}, [{:stream, cmd, :bot}]}
    end
  end

  defp default_stream_cmd(prompt) do
    safe =
      prompt
      |> String.replace(~r/[^a-zA-Z0-9 _.-]/, "")
      |> String.slice(0, 40)

    "printf 'assistant: thinking about #{safe}…\\n'; sleep 0.15; printf 'assistant: done.\\n'"
  end

  defp append_log(state, chunk) do
    log = state.log <> chunk

    {offset, stick} =
      Widget.viewport_follow(log,
        offset: state.offset,
        stick_bottom: state.stick,
        height: @log_height,
        width: log_width()
      )

    %{state | log: log, offset: offset, stick: stick}
  end

  defp update_elsewhere({:char, "q"}, state), do: {:quit, state}
  defp update_elsewhere(_event, state), do: state
end
