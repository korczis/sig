defmodule Sig.Deploy.Validator.Links do
  @moduledoc """
  Validates links within HTML content to identify broken links.

  This validator checks HTML content from specified endpoints to:
  - Extract all href and src attributes
  - Validate each link's accessibility
  - Report broken links and redirects
  - Identify internal vs external links

  It's particularly useful for validating documentation pages, Swagger UI,
  and other HTML-based endpoints to ensure all referenced resources are accessible.
  """

  @behaviour Sig.Deploy.Validator

  require Logger

  alias Sig.CallerBoundTask
  alias Sig.Deploy.Validator.Base

  @default_endpoints [
    "/api/swagger",
    "/",
    "/docs"
  ]

  @link_selector ~r/<a\s+[^>]*href=["']([^"']+)["'][^>]*>/i
  @src_selector ~r/<(?:img|script|link|iframe)\s+[^>]*(?:src|href)=["']([^"']+)["'][^>]*>/i

  @impl true
  def endpoints, do: @default_endpoints

  @doc """
  Validates links within HTML content from specified endpoints.

  ## Parameters

  - `base_url` - Base URL of the API (e.g. `"http://localhost:4000"`)
  - `options` - A keyword list of options:
    - `:endpoints` - List of HTML endpoints to check (defaults to `endpoints/0`)
    - `:check_external` - Whether to check external links (defaults to true)
    - `:timeout` - Request timeout in milliseconds (defaults to 5000)
    - `:headers` - Additional headers to include in requests
    - `:max_depth` - Maximum depth for following redirects (defaults to 3)
    - `:concurrency` - Number of concurrent link checks (defaults to 5)
    - `:user_agent` - User agent to use for requests (defaults to "Sig Deploy Validator")
    - `:ignore_patterns` - List of regex patterns to ignore (e.g. [~r/^mailto:/, ~r/^tel:/])

  ## Returns

  `{:ok, result}` when no endpoint has broken links and `{:error, result}` otherwise, where
  `result` is built by `Sig.Deploy.Validator.Base.format_result/4` and its `:data` holds
  `:results`, one map per endpoint with the following keys:
  - `:endpoint` - The HTML endpoint that was validated
  - `:success` - Boolean indicating whether validation succeeded (all links are valid)
  - `:valid_links` - List of valid links found
  - `:broken_links` - List of broken links, each with URL, status code, and error message
  - `:redirect_links` - List of links that result in redirects
  - `:error` - Error message if the endpoint could not be fetched or parsed
  """
  @impl true
  def validate(base_url, options \\ []) do
    endpoints = options[:endpoints] || @default_endpoints
    check_external = Keyword.get(options, :check_external, true)
    timeout = options[:timeout] || 5000
    headers = options[:headers] || []
    max_depth = options[:max_depth] || 3
    concurrency = options[:concurrency] || 5
    user_agent = options[:user_agent] || "Sig Deploy Validator"
    ignore_patterns = options[:ignore_patterns] || [~r/^mailto:/, ~r/^tel:/, ~r/^javascript:/]

    # Add User-Agent header
    headers = [{"User-Agent", user_agent} | headers]

    # Define common request options
    request_options = [
      headers: headers,
      timeout: timeout,
      retry: 1,
      response_type: :html
    ]

    # Validate each endpoint
    results =
      Enum.map(endpoints, fn endpoint ->
        Logger.info("Validating links in #{endpoint}")

        # Fetch the HTML content
        case Base.request(base_url <> endpoint, request_options) do
          {:ok, %{status_code: status, body: body}} when status >= 200 and status < 300 ->
            # Extract links from HTML
            links = extract_links(body, base_url, endpoint)

            # Filter out ignored links
            links =
              Enum.reject(links, fn link ->
                Enum.any?(ignore_patterns, fn pattern -> String.match?(link, pattern) end)
              end)

            # Filter external links if not checking them
            links =
              if check_external do
                links
              else
                Enum.filter(links, fn link -> String.starts_with?(link, base_url) end)
              end

            # Check each link
            link_results = check_links(links, headers, timeout, max_depth, concurrency)

            # Categorize links
            valid_links =
              Enum.filter(link_results, fn {_link, result} -> result.valid end)
              |> Enum.map(fn {link, _} -> link end)

            broken_links =
              Enum.filter(link_results, fn {_link, result} -> not result.valid end)
              |> Enum.map(fn {link, result} ->
                %{url: link, status: result.status, error: result.error}
              end)

            redirect_links =
              Enum.filter(link_results, fn {_link, result} -> result.redirect end)
              |> Enum.map(fn {link, result} -> %{url: link, location: result.location} end)

            # Determine success (no broken links)
            success = Enum.empty?(broken_links)

            # Prepare result
            result = %{
              endpoint: endpoint,
              success: success,
              valid_links: valid_links,
              broken_links: broken_links,
              redirect_links: redirect_links,
              total_links: length(links),
              valid_count: length(valid_links),
              broken_count: length(broken_links),
              redirect_count: length(redirect_links)
            }

            # Add error message if broken links found
            if not success do
              error_message = "#{length(broken_links)} broken links found"
              Map.put(result, :error, error_message)
            else
              result
            end

          {:ok, %{status_code: status}} ->
            %{
              endpoint: endpoint,
              success: false,
              error: "Failed to fetch HTML content: HTTP #{status}",
              valid_links: [],
              broken_links: [],
              redirect_links: [],
              total_links: 0,
              valid_count: 0,
              broken_count: 0,
              redirect_count: 0
            }

          {:error, reason} ->
            %{
              endpoint: endpoint,
              success: false,
              error: "Failed to fetch HTML content: #{inspect(reason)}",
              valid_links: [],
              broken_links: [],
              redirect_links: [],
              total_links: 0,
              valid_count: 0,
              broken_count: 0,
              redirect_count: 0
            }
        end
      end)

    data = %{results: results}

    if Enum.all?(results, & &1.success) do
      {:ok, Base.format_result("links", :pass, data)}
    else
      {:error,
       Base.format_result("links", :fail, data, %{
         type: :broken_links,
         details: "One or more HTML endpoints have broken links or could not be fetched"
       })}
    end
  end

  @doc """
  Extracts links from HTML content.

  ## Parameters

  - `html` - The HTML content to parse
  - `base_url` - Base URL for resolving relative links
  - `current_path` - Current path for resolving relative links

  ## Returns

  Returns a list of absolute URLs extracted from the HTML.
  """
  def extract_links(html, base_url, current_path) do
    # Extract href attributes from a tags
    href_links =
      Regex.scan(@link_selector, html, capture: :all_but_first)
      |> List.flatten()

    # Extract src attributes from img, script, link, and iframe tags
    src_links =
      Regex.scan(@src_selector, html, capture: :all_but_first)
      |> List.flatten()

    # Combine all links
    all_links = href_links ++ src_links

    # Resolve relative links to absolute URLs
    Enum.map(all_links, fn link ->
      resolve_url(link, base_url, current_path)
    end)
    |> Enum.uniq()
  end

  @doc """
  Resolves a URL, converting relative URLs to absolute ones.

  ## Parameters

  - `url` - The URL to resolve
  - `base_url` - Base URL for resolving relative links
  - `current_path` - Current path for resolving relative links

  ## Returns

  Returns an absolute URL.
  """
  def resolve_url(url, base_url, current_path) do
    cond do
      # Already absolute (any scheme: http, https, mailto, tel, javascript, ...), so the
      # :ignore_patterns such as ~r/^mailto:/ still see the scheme
      Regex.match?(~r/^[a-zA-Z][a-zA-Z0-9+.-]*:/, url) ->
        url

      # Root-relative URL (starts with /)
      String.starts_with?(url, "/") ->
        URI.merge(base_url, url) |> URI.to_string()

      # Fragment-only URL (starts with #)
      String.starts_with?(url, "#") ->
        URI.merge(base_url, current_path <> url) |> URI.to_string()

      # Relative URL
      true ->
        # Get directory of current path
        directory = current_path |> String.split("/") |> Enum.drop(-1) |> Enum.join("/")
        directory = if String.ends_with?(directory, "/"), do: directory, else: directory <> "/"

        URI.merge(base_url, directory <> url) |> URI.to_string()
    end
  end

  @doc """
  Checks a list of links for validity.

  ## Parameters

  - `links` - List of links to check
  - `headers` - Headers to include in requests
  - `timeout` - Request timeout in milliseconds
  - `max_depth` - Maximum depth for following redirects
  - `concurrency` - Number of concurrent link checks

  ## Returns

  Returns a list of tuples {link, result}, where result is a map with validation info.
  """
  def check_links(links, headers, timeout, max_depth, concurrency) do
    # A check that crashes (Req refuses a scheme such as ftp:) or outlives twice the
    # request timeout (Req retries a HEAD that times out) is a broken link, not the end of
    # the validation run
    links
    |> CallerBoundTask.async_stream(
      fn link ->
        {link, check_link(link, headers, timeout, max_depth)}
      end,
      max_concurrency: concurrency,
      timeout: timeout * 2,
      on_timeout: :kill_task,
      zip_input_on_exit: true
    )
    |> Enum.map(fn
      {:ok, result} ->
        result

      {:exit, {link, reason}} ->
        {link,
         %{
           valid: false,
           status: nil,
           error: link_check_failure(reason, timeout * 2),
           redirect: false,
           location: nil
         }}
    end)
  end

  defp link_check_failure(:timeout, limit), do: "Link check did not finish within #{limit} ms"

  defp link_check_failure({exception, stacktrace}, _limit)
       when is_exception(exception) and is_list(stacktrace),
       do: "Link check failed: #{Exception.message(exception)}"

  defp link_check_failure(reason, _limit), do: "Link check failed: #{inspect(reason)}"

  @doc """
  Checks a single link for validity.

  ## Parameters

  - `url` - The URL to check
  - `headers` - Headers to include in request
  - `timeout` - Request timeout in milliseconds
  - `max_depth` - Maximum depth for following redirects

  ## Returns

  Returns a map with validation info:
  - `:valid` - Boolean indicating whether the link is valid
  - `:status` - HTTP status code
  - `:error` - Error message if the link is invalid
  - `:redirect` - Boolean indicating whether the link redirects
  - `:location` - Redirect location if the link redirects
  """
  def check_link(url, headers, timeout, max_depth, depth \\ 0) do
    # Skip checking if maximum redirect depth is reached
    if depth >= max_depth do
      %{
        valid: false,
        status: nil,
        error: "Max redirect depth reached",
        redirect: true,
        location: url
      }
    else
      # Use HEAD request first for efficiency
      case Req.head(url,
             headers: headers,
             connect_options: [timeout: timeout],
             receive_timeout: timeout,
             redirect: false
           ) do
        {:ok, %{status: status} = response} ->
          cond do
            status >= 200 and status < 300 ->
              %{valid: true, status: status, error: nil, redirect: false}

            status >= 300 and status < 400 ->
              # Follow redirect
              case Req.Response.get_header(response, "location") do
                [] ->
                  %{
                    valid: false,
                    status: status,
                    error: "Redirect without location header",
                    redirect: true,
                    location: nil
                  }

                [location | _] ->
                  # Resolve location relative to the current URL if needed
                  absolute_location = resolve_redirect_location(location, url)

                  # Mark as redirect
                  result = %{
                    valid: true,
                    status: status,
                    error: nil,
                    redirect: true,
                    location: absolute_location
                  }

                  # Follow redirect if depth allows
                  if depth < max_depth - 1 do
                    redirect_result =
                      check_link(absolute_location, headers, timeout, max_depth, depth + 1)

                    Map.merge(result, %{
                      valid: redirect_result.valid,
                      error: redirect_result.error
                    })
                  else
                    result
                  end
              end

            true ->
              # Try GET for client errors, as some servers might reject HEAD requests
              if status >= 400 and status < 500 do
                case Req.get(url,
                       headers: headers,
                       connect_options: [timeout: timeout],
                       receive_timeout: timeout
                     ) do
                  {:ok, %{status: get_status}} when get_status >= 200 and get_status < 300 ->
                    %{valid: true, status: get_status, error: nil, redirect: false}

                  {:ok, %{status: get_status}} ->
                    %{
                      valid: false,
                      status: get_status,
                      error: "HTTP error: #{get_status}",
                      redirect: false
                    }

                  {:error, reason} ->
                    %{
                      valid: false,
                      status: nil,
                      error: "Request error: #{inspect(reason)}",
                      redirect: false
                    }
                end
              else
                %{valid: false, status: status, error: "HTTP error: #{status}", redirect: false}
              end
          end

        {:error, reason} ->
          %{
            valid: false,
            status: nil,
            error: "Request error: #{inspect(reason)}",
            redirect: false
          }
      end
    end
  end

  @doc """
  Resolves a redirect location URL, handling relative URLs.

  ## Parameters

  - `location` - The location URL from the redirect
  - `original_url` - The original URL that resulted in the redirect

  ## Returns

  Returns an absolute URL.
  """
  def resolve_redirect_location(location, original_url) do
    cond do
      # Already absolute URL with protocol
      Regex.match?(~r/^https?:\/\//, location) ->
        location

      # Root-relative URL (starts with /)
      String.starts_with?(location, "/") ->
        uri = URI.parse(original_url)
        "#{uri.scheme}://#{uri.authority}#{location}"

      # Relative URL
      true ->
        URI.merge(original_url, location) |> URI.to_string()
    end
  end
end
