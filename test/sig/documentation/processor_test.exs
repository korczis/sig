defmodule Sig.Documentation.ProcessorTest do
  use ExUnit.Case, async: true

  alias Sig.Documentation.Processor

  doctest Sig.Documentation.Processor, only: [render_markdown: 2]

  test "renders GitHub-flavoured markdown" do
    html =
      Processor.render_markdown("""
      # Title

      | a | b |
      |---|---|
      | 1 | 2 |

      - [x] done

      line one
      line two

      ```elixir
      IO.puts(1)
      ```
      """)

    assert html =~ "<h1>Title</h1>"
    assert html =~ "<table>"
    assert html =~ ~s(type="checkbox")
    assert html =~ "<br"
    assert html =~ ~s(<code class="language-elixir">)
  end

  test "cannot break out of link attributes or inject raw HTML (GHSA-52mm-h59v-f3c7)" do
    html =
      Processor.render_markdown(
        ~s{[click](http://example.com/?a=x" onerror="alert(1\\)) <script>alert(2)</script>}
      )

    {:ok, fragment} = Floki.parse_fragment(html)
    attributes = for {"a", attrs, _} <- Floki.find(fragment, "a"), {name, _} <- attrs, do: name
    refute "onerror" in attributes
    refute html =~ "<script>"
  end

  test "invalid options raise, and process_content/2 still renders a document" do
    assert_raise NimbleOptions.ValidationError, fn ->
      Processor.render_markdown("x", extension: [table: :yes])
    end

    assert {:ok, doc} = Processor.process_content("# Heading\n\nbody", "docs/adrs/adr-0001-x.md")
    assert inspect(doc) =~ "<h1>Heading</h1>"
  end
end
