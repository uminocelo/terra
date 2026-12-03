defmodule Terra.MarkdownTest do
  use ExUnit.Case, async: true

  alias Terra.{Markdown, Renderer}

  defp text(view, width, height) do
    view |> Renderer.render(width: width, height: height) |> Renderer.to_text()
  end

  test "parse_blocks recognizes the documented subset" do
    source = """
    # Title

    Hello **bold** and *italic* and `code`.

    - one
    - two

    > quoted

    ```elixir
    IO.puts("hi")
    ```
    """

    blocks = Markdown.parse_blocks(source)
    types = Enum.map(blocks, & &1.type)

    assert types == [:heading, :paragraph, :list, :quote, :code]
    assert hd(blocks).level == 1
    assert Enum.at(blocks, 2).items == ["one", "two"]
  end

  test "to_view renders headings, emphasis, lists, quotes, and code" do
    source = """
    ## Hello

    Say **hi** to *Terra* and `mix`.

    - alpha
    - beta

    > note

    ```
    code line
    ```
    """

    snapshot = text(Markdown.to_view(source), 36, 16)

    assert snapshot =~ "Hello"
    assert snapshot =~ "hi"
    assert snapshot =~ "Terra"
    assert snapshot =~ "mix"
    assert snapshot =~ "alpha"
    assert snapshot =~ "beta"
    assert snapshot =~ "note"
    assert snapshot =~ "code line"
  end

  test "inline links keep the label" do
    snapshot = text(Markdown.to_view("See [docs](https://example.com)."), 40, 2)
    assert snapshot =~ "docs"
    refute snapshot =~ "https://example.com"
  end

  test "to_view returns a vstack view tuple" do
    assert {:vstack, _children, _opts} = Markdown.to_view("# A\n\nB")
  end

  describe "syntax highlighting" do
    test "elixir fence gets keyword token styles" do
      source = """
      ```elixir
      def hello, do: :ok
      ```
      """

      view = Markdown.to_view(source)
      assert {:vstack, [box], _} = view
      assert {:box, code_stack, _} = box
      assert {:vstack, lines, _} = code_stack

      spans =
        lines
        |> Enum.flat_map(fn
          {:text, parts, _} when is_list(parts) -> parts
          _other -> []
        end)

      assert Enum.any?(spans, fn {text, style} -> text == "def" and style[:bold] == true end)
      assert Enum.any?(spans, fn {text, style} -> text == ":ok" and style[:fg] == :magenta end)
      assert text(view, 40, 6) =~ "hello"
    end

    test "json fence styles keys and literals" do
      spans = Terra.Markdown.Highlight.tokens("json", ~s({"a": true}))
      assert Enum.any?(spans, fn {t, s} -> t =~ "\"a\"" and s[:fg] == :cyan end)
      assert Enum.any?(spans, fn {t, s} -> t == "true" and s[:fg] == :magenta end)
    end

    test "unknown language falls back to plain styled code" do
      spans = Terra.Markdown.Highlight.tokens("ruby", "puts 1")
      assert spans == [{"puts 1", [fg: :green]}]
    end

    test "empty fence renders without crashing" do
      source = """
      ```elixir
      ```
      """

      snapshot = text(Markdown.to_view(source), 20, 4)
      assert is_binary(snapshot)
    end

    test "lexer hook replaces built-in highlighting" do
      lexer = fn lang, code ->
        assert lang == "elixir"
        [{code, [fg: :red, bold: true]}]
      end

      source = """
      ```elixir
      x = 1
      ```
      """

      view = Markdown.to_view(source, lexer: lexer)
      assert {:vstack, [box], _} = view
      assert {:box, {:vstack, [line], _}, _} = box
      assert {:text, [{"x = 1", [fg: :red, bold: true]}], _} = line
    end
  end
end
