defmodule SigWeb.Plugs.BearerAuth do
  @moduledoc """
  Bearer token authentication plug for API endpoints.

  This plug provides basic bearer token authentication for the blackboard API
  endpoints. In the MVP version, it performs basic token validation and
  extraction. In production, this would integrate with a proper authentication
  system (JWT, database tokens, etc.).

  ## Features

  - Bearer token extraction from Authorization header
  - Basic token format validation
  - Configurable token requirements (optional vs required)
  - Integration with rate limiting (token-based limits)
  - Structured error responses for authentication failures

  ## Usage

  Add to your router pipeline:

      pipeline :api_auth do
        plug SigWeb.Plugs.BearerAuth, required: true
      end

  Or use as a selective plug:

      plug SigWeb.Plugs.BearerAuth when action in [:emit, :subscribe]

  ## Token Format

  Currently accepts any non-empty bearer token. In production, this should
  be enhanced to validate JWT tokens or lookup database tokens with proper
  role-based access control.

  ## Configuration

  - `:required` - Whether authentication is mandatory (default: false)
  - `:roles` - List of required roles (future enhancement)
  - `:scopes` - List of required scopes (future enhancement)

  ## Integration

  Sets the following assigns on successful authentication:
  - `:authenticated` - Boolean indicating auth status
  - `:auth_token` - The extracted bearer token
  - `:auth_subject` - Subject identifier (derived from token)
  """

  import Plug.Conn

  @behaviour Plug

  @doc """
  Initialize the plug with options.

  ## Options
  - `:required` - Whether authentication is mandatory (default: false)
  """
  @impl true
  def init(opts) do
    %{
      required: Keyword.get(opts, :required, false)
    }
  end

  @doc """
  Process the connection for bearer token authentication.

  Extracts and validates bearer tokens from the Authorization header,
  setting appropriate assigns for downstream use.
  """
  @impl true
  def call(conn, opts) do
    case extract_bearer_token(conn) do
      {:ok, token} ->
        # Token found and valid
        conn
        |> assign(:authenticated, true)
        |> assign(:auth_token, token)
        |> assign(:auth_subject, derive_subject(token))

      {:error, :missing_header} when opts.required ->
        # No authorization header and auth is required
        conn
        |> put_status(:unauthorized)
        |> put_resp_header("content-type", "application/json")
        |> send_resp(
          401,
          Jason.encode!(%{
            error: %{
              code: "missing_authorization",
              message: "Authorization header is required",
              details: %{
                header: "Authorization",
                format: "Bearer <token>"
              }
            }
          })
        )
        |> halt()

      {:error, :invalid_format} when opts.required ->
        # Invalid authorization format and auth is required
        conn
        |> put_status(:unauthorized)
        |> put_resp_header("content-type", "application/json")
        |> send_resp(
          401,
          Jason.encode!(%{
            error: %{
              code: "invalid_authorization",
              message: "Invalid authorization header format",
              details: %{
                expected_format: "Authorization: Bearer <token>"
              }
            }
          })
        )
        |> halt()

      {:error, :invalid_token} when opts.required ->
        # Invalid token and auth is required
        conn
        |> put_status(:unauthorized)
        |> put_resp_header("content-type", "application/json")
        |> send_resp(
          401,
          Jason.encode!(%{
            error: %{
              code: "invalid_token",
              message: "Invalid or expired bearer token",
              details: %{
                token_validation: "failed"
              }
            }
          })
        )
        |> halt()

      {:error, _reason} ->
        # Authentication failed but not required - continue without auth
        conn
        |> assign(:authenticated, false)
        |> assign(:auth_token, nil)
        |> assign(:auth_subject, :anonymous)
    end
  end

  # Private functions

  defp extract_bearer_token(conn) do
    case get_req_header(conn, "authorization") do
      [] ->
        {:error, :missing_header}

      [auth_header | _] ->
        case String.split(auth_header, " ", parts: 2) do
          ["Bearer", token] when byte_size(token) > 0 ->
            case validate_token(token) do
              :ok -> {:ok, token}
              :error -> {:error, :invalid_token}
            end

          _ ->
            {:error, :invalid_format}
        end
    end
  end

  defp validate_token(token) when is_binary(token) and byte_size(token) > 0 do
    # MVP: Accept any non-empty token
    # Production: Validate JWT, lookup in database, check expiration, etc.
    cond do
      String.length(token) < 8 ->
        :error

      String.contains?(token, " ") ->
        :error

      # Add more validation rules as needed
      true ->
        :ok
    end
  end

  defp validate_token(_), do: :error

  defp derive_subject(token) do
    # MVP: Use a hash of the token as subject
    # Production: Extract subject from JWT claims or database lookup
    :crypto.hash(:sha256, token)
    |> Base.encode16()
    |> String.slice(0, 16)
    |> String.downcase()
  end

  @doc """
  Helper function to check if the current connection is authenticated.

  ## Examples

      if SigWeb.Plugs.BearerAuth.authenticated?(conn) do
        # Proceed with authenticated operation
      else
        # Handle unauthenticated request
      end
  """
  @spec authenticated?(Plug.Conn.t()) :: boolean()
  def authenticated?(conn) do
    conn.assigns[:authenticated] == true
  end

  @doc """
  Get the authentication subject for the current connection.

  Returns the subject identifier derived from the bearer token,
  or `:anonymous` for unauthenticated connections.

  ## Examples

      subject = SigWeb.Plugs.BearerAuth.get_subject(conn)
      # => "a1b2c3d4" or :anonymous
  """
  @spec get_subject(Plug.Conn.t()) :: String.t() | :anonymous
  def get_subject(conn) do
    conn.assigns[:auth_subject] || :anonymous
  end

  @doc """
  Get the bearer token for the current connection.

  Returns the raw bearer token, or `nil` for unauthenticated connections.
  Useful for passing to downstream services or logging.

  ## Examples

      token = SigWeb.Plugs.BearerAuth.get_token(conn)
      # => "abc123def456" or nil
  """
  @spec get_token(Plug.Conn.t()) :: String.t() | nil
  def get_token(conn) do
    conn.assigns[:auth_token]
  end
end
