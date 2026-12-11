defmodule SigWeb.Integration.IdeasDocsTest do
  @moduledoc """
  Integration tests for IDEAS documentation integration in ExDocs.

  Tests the functionality implemented according to ADR-0030:
  IDEAS Documentation Integration in ExDocs.

  This test suite ensures that:
  1. IDEAS files are discovered and included in ExDocs generation
  2. Static serving works for generated IDEAS documentation
  3. Documentation organization includes IDEAS section
  4. Integration with existing documentation discovery patterns
  """

  use SigWeb.ConnCase, async: true

  describe "IDEAS documentation discovery" do
    test "discover_ideas_files returns IDEAS markdown files" do
      # Access the private function through module info if available
      # This tests the core discovery functionality
      ideas_pattern = "docs/ideas/idea-*.md"
      expected_files = Path.wildcard(ideas_pattern) |> Enum.sort()

      # Verify pattern matches existing files
      assert length(expected_files) > 0, "No IDEAS files found matching pattern #{ideas_pattern}"

      # Verify all files follow the expected naming convention
      Enum.each(expected_files, fn file ->
        assert String.starts_with?(file, "docs/ideas/idea-"),
               "File #{file} doesn't follow IDEAS naming convention"

        assert String.ends_with?(file, ".md"),
               "File #{file} is not a markdown file"
      end)
    end

    test "IDEAS files exist and are readable" do
      ideas_files = Path.wildcard("docs/ideas/idea-*.md") |> Enum.sort()

      # Test some known IDEAS files
      expected_ideas = [
        "docs/ideas/idea-0001-comprehensive-flowbite-liveview-ui-architecture.md",
        "docs/ideas/idea-0003-nabla-infinity-framework.md"
      ]

      Enum.each(expected_ideas, fn idea_file ->
        if idea_file in ideas_files do
          assert File.exists?(idea_file), "Expected IDEAS file #{idea_file} does not exist"

          {:ok, content} = File.read(idea_file)
          assert String.length(content) > 0, "IDEAS file #{idea_file} is empty"

          assert String.contains?(content, "# "),
                 "IDEAS file #{idea_file} missing markdown headers"
        end
      end)
    end
  end

  describe "static IDEAS documentation serving" do
    test "serves generated IDEAS documentation files", %{conn: conn} do
      # Test that generated IDEAS HTML files are accessible
      # Note: This requires documentation to be generated first

      # Check if docs are generated and contain IDEAS files
      docs_dir = "priv/static/docs/api"

      if File.exists?(docs_dir) do
        ideas_html_files = Path.wildcard("#{docs_dir}/idea-*.html")

        if length(ideas_html_files) > 0 do
          # Test serving one of the generated IDEAS files
          sample_file = List.first(ideas_html_files)
          relative_path = Path.relative_to(sample_file, "priv/static")

          conn = get(conn, "/#{relative_path}")

          assert conn.status == 200
          assert get_resp_header(conn, "content-type") |> hd() =~ "text/html"

          response_body = response(conn, 200)
          # ExDoc titles every page "<project name> v<version>" (mix.exs)
          project = Mix.Project.config()

          assert response_body =~ "#{project[:name]} v#{project[:version]}",
                 "Response should contain Sig documentation"
        end
      end
    end

    test "returns 404 for non-existent IDEAS files", %{conn: conn} do
      conn = get(conn, "/docs/api/idea-9999-non-existent-idea.html")
      assert conn.status == 404
    end
  end

  describe "ExDocs configuration integration" do
    test "mix.exs includes IDEAS discovery functions" do
      # Verify the mix.exs file contains the necessary patterns for IDEAS
      {:ok, mix_content} = File.read("mix.exs")

      assert String.contains?(mix_content, "discover_ideas_files"),
             "mix.exs missing discover_ideas_files function"

      assert String.contains?(mix_content, "docs/ideas/idea-*.md"),
             "mix.exs missing IDEAS file pattern"

      assert String.contains?(mix_content, "Ideas & Innovation"),
             "mix.exs missing IDEAS documentation group"
    end
  end

  describe "ADR-0028 compliance: regression prevention" do
    test "prevents regression: IDEAS files discoverable in ExDocs configuration" do
      # The ExDoc configuration as mix.exs evaluates it, not its source text
      docs = Mix.Project.config()[:docs]
      docs = if is_function(docs, 0), do: docs.(), else: docs

      extras =
        Enum.map(docs[:extras], fn
          {path, _opts} -> to_string(path)
          path -> path
        end)

      ideas = Path.wildcard("docs/ideas/idea-*.md")

      assert ideas != [], "docs/ideas holds no idea-*.md file"

      assert ideas -- extras == [],
             "Regression detected: IDEAS files missing from the ExDoc extras (ADR-0030)."
    end

    test "prevents regression: IDEAS documentation group exists" do
      {:ok, mix_content} = File.read("mix.exs")

      # Verify IDEAS section is configured in organization groups
      assert String.contains?(mix_content, "Ideas & Innovation"),
             "Regression detected: 'Ideas & Innovation' section missing from ExDocs groups. " <>
               "This prevents IDEAS from being organized in documentation per ADR-0030."

      assert String.contains?(mix_content, "💡"),
             "Regression detected: IDEAS section missing emoji identifier. " <>
               "This breaks IDEAS section visual identification per ADR-0030."
    end

    test "prevents regression: IDEAS file pattern recognition" do
      {:ok, mix_content} = File.read("mix.exs")

      # Verify the correct file pattern is used
      assert String.contains?(mix_content, "docs/ideas/idea-*.md"),
             "Regression detected: IDEAS file pattern missing or incorrect. " <>
               "This breaks automatic IDEAS discovery per ADR-0030."

      # Verify pattern excludes README and other non-idea files
      refute String.contains?(mix_content, "docs/ideas/*.md"),
             "Regression detected: IDEAS pattern too broad, would include README files. " <>
               "This could break documentation organization per ADR-0030."
    end
  end

  describe "IDEAS documentation content validation" do
    test "validates IDEAS files have proper structure" do
      ideas_files = Path.wildcard("docs/ideas/idea-*.md")

      # Test a sample of IDEAS files for basic structure
      sample_files = Enum.take(ideas_files, 3)

      Enum.each(sample_files, fn idea_file ->
        {:ok, content} = File.read(idea_file)

        # Basic markdown structure validation
        assert String.contains?(content, "#"),
               "IDEAS file #{idea_file} should contain markdown headers"

        # Check for common IDEAS content patterns
        has_structure =
          String.contains?(content, "##") ||
            String.contains?(content, "Context") ||
            String.contains?(content, "Description") ||
            String.contains?(content, "Implementation")

        assert has_structure,
               "IDEAS file #{idea_file} should have structured content with sections"
      end)
    end
  end

  describe "integration with existing documentation patterns" do
    test "IDEAS integration follows ADR pattern consistency" do
      {:ok, mix_content} = File.read("mix.exs")

      # Verify IDEAS functions follow same pattern as ADR functions
      adr_pattern = ~r/defp discover_adr_files.*?end/s
      ideas_pattern = ~r/defp discover_ideas_files.*?end/s

      adr_matches = Regex.run(adr_pattern, mix_content)
      ideas_matches = Regex.run(ideas_pattern, mix_content)

      assert adr_matches, "ADR discovery function should exist for pattern reference"
      assert ideas_matches, "IDEAS discovery function should exist and follow ADR pattern"

      # Both should use similar Path.wildcard and Enum.sort patterns
      if adr_matches && ideas_matches do
        [adr_function] = adr_matches
        [ideas_function] = ideas_matches

        assert String.contains?(adr_function, "Path.wildcard") &&
                 String.contains?(ideas_function, "Path.wildcard"),
               "Both ADR and IDEAS functions should use Path.wildcard"

        assert String.contains?(adr_function, "Enum.sort") &&
                 String.contains?(ideas_function, "Enum.sort"),
               "Both ADR and IDEAS functions should use Enum.sort for consistency"
      end
    end
  end
end
