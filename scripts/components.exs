# Regenerate site previews from the same expressions visitors copy:
# mix run scripts/components.exs
defmodule Gallery do
  defmacro example(group, expression) do
    code = Macro.to_string(expression)

    quote do
      preview = Terra.Test.render(unquote(expression), width: 30, height: 8)
      %{group: unquote(group), code: unquote(code), preview: String.trim_trailing(preview)}
    end
  end
end

defmodule Components do
  import Gallery

  def all do
    [
      example(
        "Navigation",
        Terra.Widget.command_palette(["Open file", "Run tests", "Show help"])
      ),
      example(
        "Data",
        Terra.Widget.table([["api", "ready"], ["worker", "idle"]], columns: ["Service", "State"])
      ),
      example("Feedback", Terra.Widget.progress(0.7, width: 24)),
      example("Forms", Terra.Widget.radio(["Local", "Staging", "Production"], selected: 1)),
      example(
        "Data",
        Terra.Widget.sparkline([2, 3, 5, 8, 4, 2, 1, 3, 6, 7, 5, 4, 6, 9, 7, 5, 3, 2, 4, 6])
      ),
      example(
        "Overlays",
        Terra.Widget.modal("Project name", kind: :prompt, value: "terra", title: "New project")
      ),
      example("Navigation", Terra.Widget.tabs(["Files", "Logs", "Tests"], selected: 1)),
      example(
        "Navigation",
        Terra.Widget.list(["New project", "Open project", "Settings"], selected: 1)
      ),
      example(
        "Navigation",
        Terra.Widget.filterable_list(["Berlin", "Boston", "London"], filter: "b")
      ),
      example(
        "Navigation",
        Terra.Widget.file_picker([{"lib", :dir}, "mix.exs", "README.md"], cwd: "/terra")
      ),
      example("Navigation", Terra.Widget.paginator(3, total: 12)),
      example("Navigation", Terra.Widget.status_bar(["main", "12 files", "q quit"])),
      example(
        "Navigation",
        Terra.Widget.help_short(Terra.Key.bind([{:quit, [{:char, "q"}], "Quit"}]))
      ),
      example(
        "Navigation",
        Terra.Widget.help_full(
          Terra.Key.bind([{:quit, [:esc], "Close"}, {:save, [{:ctrl, :s}], "Save"}])
        )
      ),
      example("Forms", Terra.Widget.input("Search packages")),
      example("Forms", Terra.Widget.password("example")),
      example("Forms", Terra.Widget.textarea("Release notes\nAdd a new theme")),
      example("Forms", Terra.Widget.checkbox(true, label: "Watch files")),
      example("Forms", Terra.Widget.select(["Dark", "Light"], open: true)),
      example(
        "Forms",
        Terra.Widget.form(%{
          fields: [
            %{id: :name, type: :input, label: "Name"},
            %{id: :admin, type: :checkbox, label: "Admin"}
          ],
          values: %{name: "Ada"}
        })
      ),
      example(
        "Data",
        Terra.Widget.tree(
          [
            %{
              id: :lib,
              label: "lib",
              children: [%{id: :app, label: "app.ex"}, %{id: :view, label: "view.ex"}]
            }
          ],
          expanded: [:lib]
        )
      ),
      example(
        "Data",
        Terra.Widget.viewport(["Starting", "Compiling", "Testing", "Done"], height: 3)
      ),
      example("Feedback", Terra.Widget.spinner(3, frames: ~w(⠋ ⠙ ⠹ ⠸ ⠼ ⠴))),
      example("Feedback", Terra.Widget.timer(125_000)),
      example("Feedback", Terra.Widget.badge("Passing")),
      example("Overlays", Terra.Widget.toast("Changes saved")),
      example("Overlays", Terra.Widget.popup("No results", title: "Search"))
    ]
  end
end

File.write!(
  "site/src/components.json",
  "[\n" <>
    Enum.map_join(Components.all(), ",\n", &JSON.encode!/1) <> "\n]\n"
)
