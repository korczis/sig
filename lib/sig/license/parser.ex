defmodule Sig.License.Parser do
  @moduledoc """
  GHL License Parser

  Handles parsing and structuring of the GHL (General Honest License) v2.0
  markdown content into searchable, navigable sections.
  """

  @license_file "LICENSE.md"

  @doc """
  Parses the complete license file into structured data
  """
  def parse_license_file do
    content = File.read!(@license_file)

    # Parse the markdown content into structured data
    sections = extract_sections(content)
    categories = group_sections_by_category(sections)

    %{
      sections: sections,
      categories: categories,
      total_words: calculate_total_words(sections),
      estimated_read_time: calculate_read_time(sections)
    }
  end

  @doc """
  Extracts structured sections from the raw markdown content
  """
  def extract_sections(content) do
    # Split content by sections (## headers)
    sections = Regex.split(~r/^## /m, content, include_captures: true)

    sections
    # Remove content before first section
    |> Enum.drop(1)
    |> Enum.chunk_every(2)
    |> Enum.with_index(1)
    |> Enum.map(fn {[header, body], index} ->
      %{
        id: generate_section_id(header),
        number: index,
        title: clean_header(header),
        category: determine_category(header),
        content: String.trim(body),
        content_html: markdown_to_html(String.trim(body)),
        word_count: count_words(body),
        read_time: estimate_read_time(body)
      }
    end)
    |> link_sections()
  end

  @doc """
  Groups sections by their thematic categories
  """
  def group_sections_by_category(sections) do
    sections
    |> Enum.group_by(& &1.category)
    |> Enum.sort_by(fn {category, _} -> category_order(category) end)
  end

  # Private helper functions

  defp generate_section_id(header) do
    header
    |> clean_header()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9\s]/, "")
    |> String.replace(~r/\s+/, "-")
    |> String.slice(0, 50)
  end

  defp clean_header(header) do
    header
    |> String.replace("## ", "")
    |> String.replace(~r/\n.*/, "")
    |> String.trim()
  end

  defp determine_category(header) do
    cond do
      String.contains?(header, [
        "Introduction",
        "Definitions",
        "Ownership",
        "License Grant",
        "Restrictions",
        "Honest Engagement",
        "Absurdity"
      ]) ->
        "🔹 Core Framework"

      String.contains?(header, [
        "Revocation",
        "Termination",
        "Governing Law",
        "Entire Agreement",
        "Limitation",
        "Indemnification",
        "Export",
        "Cryptographic"
      ]) ->
        "🔹 Execution, Risk, and Termination"

      String.contains?(header, [
        "Computational",
        "Integration",
        "Mutation",
        "Dependency",
        "Simulation"
      ]) ->
        "🔹 Technical and Environmental Boundaries"

      String.contains?(header, [
        "Archival",
        "Jurisdictional",
        "Organizational",
        "Network",
        "Security"
      ]) ->
        "🔹 Temporal, Spatial, and Jurisdictional Frameworks"

      String.contains?(header, ["Ethical", "Attribution", "Execution Boundaries"]) ->
        "🔹 Ethical and Philosophical Boundaries"

      true ->
        "🔹 Additional Terms"
    end
  end

  defp category_order("🔹 Core Framework"), do: 1
  defp category_order("🔹 Execution, Risk, and Termination"), do: 2
  defp category_order("🔹 Technical and Environmental Boundaries"), do: 3
  defp category_order("🔹 Temporal, Spatial, and Jurisdictional Frameworks"), do: 4
  defp category_order("🔹 Ethical and Philosophical Boundaries"), do: 5
  defp category_order(_), do: 6

  defp link_sections(sections) do
    sections
    |> Enum.with_index()
    |> Enum.map(fn {section, index} ->
      prev_section = if index > 0, do: Enum.at(sections, index - 1), else: nil
      next_section = if index < length(sections) - 1, do: Enum.at(sections, index + 1), else: nil

      section
      |> Map.put(:prev_section, prev_section)
      |> Map.put(:next_section, next_section)
    end)
  end

  defp markdown_to_html(markdown) do
    # Simple markdown to HTML conversion for basic formatting
    markdown
    |> String.replace(~r/\*\*(.*?)\*\*/, "<strong>\\1</strong>")
    |> String.replace(~r/\*(.*?)\*/, "<em>\\1</em>")
    |> String.replace(~r/`(.*?)`/, "<code>\\1</code>")
    |> String.replace(~r/\n\n+/, "</p><p>")
    |> String.replace(~r/\n/, "<br>")
    |> (&("<p>" <> &1 <> "</p>")).()
    |> String.replace("<p></p>", "")
    |> String.replace("<p><br>", "<p>")
    |> String.replace("<br></p>", "</p>")
  end

  defp count_words(text) do
    text
    |> String.split(~r/\s+/)
    |> Enum.reject(&(&1 == ""))
    |> length()
  end

  defp estimate_read_time(text) do
    words = count_words(text)
    # 250 words per minute average reading speed
    max(1, round(words / 250))
  end

  defp calculate_total_words(sections) do
    sections
    |> Enum.map(& &1.word_count)
    |> Enum.sum()
  end

  defp calculate_read_time(sections) do
    sections
    |> Enum.map(& &1.read_time)
    |> Enum.sum()
  end
end
