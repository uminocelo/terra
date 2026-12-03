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
end
