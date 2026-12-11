defmodule Sig.Site.LinkCheck do
  @moduledoc """
  Every internal `href` and `src` of every HTML file of a built site must name a file of the
  site, as the site is served under its base path (`/sig/` on GitHub Pages), and every
  fragment must name an element of the page it points to.

  A root-relative link must start with the base and name a file below it; a relative link
  must not climb above the site root. A directory link resolves to its `index.html`. A path
  must spell each file's name in its exact case, as GitHub Pages serves it. A
  fragment (`page.html#section`, or `#section` on the same page) must equal the `id` (or the
  `name` of an `<a>`) of an element of the target HTML page; `#` and `#top` mean the top of
  the page, and a fragment holding `=` is page state a script reads (`providers/#status=live`),
  not an element. Links with a scheme (`https:`, `mailto:`, `data:`) and protocol-relative links
  leave the site and are not followed, but an `http:` or `https:` URL must parse (a Markdown
  autolink that swallowed a quote, `http://localhost:4000%22`, does not).
  """

  @type broken :: %{page: String.t(), link: String.t()}

  @doc "The broken links of the site in `out`, served under `base`."
  @spec run(Path.t(), String.t()) :: [broken()]
  def run(out, base) do
    pages =
      out
      |> Path.join("**/*.html")
      |> Path.wildcard(match_dot: true)
      |> Map.new(fn page ->
        doc = page |> File.read!() |> Floki.parse_document!()
        {Path.relative_to(page, out), %{links: links(doc), ids: ids(doc)}}
      end)

    # Every file by its exact name: a lookup on a case-insensitive file system (the macOS
    # default) would accept `Foo.html` for `foo.html`, which GitHub Pages serves as a 404
    files =
      out
      |> Path.join("**")
      |> Path.wildcard(match_dot: true)
      |> Enum.filter(&File.regular?/1)
      |> MapSet.new(&Path.relative_to(&1, out))

    for {rel, %{links: links}} <- Enum.sort(pages),
        link <- links,
        not resolves?(link, rel, files, base, pages) do
      %{page: rel, link: link}
    end
  end

  @doc "Raises with the list when any link is broken; `:ok` otherwise."
  @spec ensure!([broken()]) :: :ok
  def ensure!([]), do: :ok

  def ensure!(broken) do
    lines = Enum.map_join(broken, "\n", &"  #{&1.page}: #{&1.link}")
    raise ArgumentError, "#{length(broken)} broken internal link(s):\n#{lines}"
  end

  defp links(doc) do
    doc
    |> Floki.find("[href], [src]")
    |> Enum.flat_map(&(Floki.attribute(&1, "href") ++ Floki.attribute(&1, "src")))
    |> Enum.uniq()
  end

  defp ids(doc) do
    ids = doc |> Floki.find("[id]") |> Enum.flat_map(&Floki.attribute(&1, "id"))
    names = doc |> Floki.find("a[name]") |> Enum.flat_map(&Floki.attribute(&1, "name"))
    MapSet.new(ids ++ names)
  end

  # `page` is the linking page relative to the site root, `files` holds every file; `pages` maps every HTML page to its ids
  defp resolves?(link, page, files, base, pages) do
    {path, fragment} = split(link)

    cond do
      String.starts_with?(link, "//") ->
        true

      link =~ ~r/\A[a-z][a-z0-9+.-]*:/i ->
        external_ok?(link)

      path == "" ->
        fragment_ok?(page, fragment, pages)

      String.starts_with?(path, "/") ->
        String.starts_with?(path, base) and
          target_ok?(
            files,
            path |> String.replace_prefix(base, "") |> Path.split(),
            fragment,
            pages
          )

      true ->
        target_ok?(files, Path.split(Path.dirname(page)) ++ Path.split(path), fragment, pages)
    end
  end

  defp split(link) do
    {before_fragment, fragment} =
      case String.split(link, "#", parts: 2) do
        [before, fragment] -> {before, URI.decode(fragment)}
        [before] -> {before, ""}
      end

    path = before_fragment |> String.split("?", parts: 2) |> hd() |> URI.decode()
    {path, fragment}
  end

  defp external_ok?(link) do
    if link =~ ~r/\Ahttps?:/i, do: match?({:ok, _}, URI.new(link)), else: true
  end

  # the segments of a path below the site root; a `..` above the root resolves to nothing
  defp target_ok?(files, segments, fragment, pages) do
    with {:ok, parts} <- normalize(segments, []),
         {:ok, rel} <- file(files, parts) do
      fragment_ok?(rel, fragment, pages)
    else
      _ -> false
    end
  end

  defp file(files, parts) do
    index = Path.join(parts ++ ["index.html"])

    cond do
      parts != [] and MapSet.member?(files, Path.join(parts)) -> {:ok, Path.join(parts)}
      MapSet.member?(files, index) -> {:ok, index}
      true -> :missing
    end
  end

  # a fragment is checked on HTML pages only
  defp fragment_ok?(_rel, fragment, _pages) when fragment in ["", "top"], do: true

  defp fragment_ok?(rel, fragment, pages) when is_binary(fragment) do
    String.contains?(fragment, "=") or element?(rel, fragment, pages)
  end

  defp element?(rel, fragment, pages) do
    case Map.fetch(pages, rel) do
      {:ok, %{ids: ids}} -> MapSet.member?(ids, fragment)
      :error -> true
    end
  end

  defp normalize([], acc), do: {:ok, Enum.reverse(acc)}
  defp normalize([seg | rest], acc) when seg in [".", "/"], do: normalize(rest, acc)
  defp normalize([".." | _], []), do: :above_root
  defp normalize([".." | rest], [_ | acc]), do: normalize(rest, acc)
  defp normalize([seg | rest], acc), do: normalize(rest, [seg | acc])
end
