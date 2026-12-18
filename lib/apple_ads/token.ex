defmodule AppleAds.Token do
  @moduledoc """
  Apple Ads OAuth client-secret signing and access-token exchange.

  Client secrets are ES256-signed JWTs. They are exchanged with Apple ID for a
  one-hour bearer access token; the client never uses the client secret itself
  as the API bearer token.
  """

  alias AppleAds.{Config, Error}

  @derive {Inspect, except: [:value]}
  defstruct [:value, :token_type, :scope, :expires_at]

  @type t :: %__MODULE__{
          value: String.t(),
          token_type: String.t(),
          scope: String.t(),
          expires_at: integer()
        }

  @audience "https://appleid.apple.com"

  @doc "Create an ES256 client-secret JWT for the OAuth token endpoint."
  @spec client_secret(keyword() | Config.t()) :: {:ok, String.t()} | {:error, Error.t()}
  def client_secret(opts \\ [])

  def client_secret(%Config{} = config), do: sign_client_secret(config)
  def client_secret(opts) when is_list(opts), do: opts |> Config.load() |> sign_client_secret()

  @doc "Exchange a signed client secret for an Apple Ads bearer access token."
  @spec exchange(keyword() | Config.t()) :: {:ok, t()} | {:error, Error.t()}
  def exchange(opts \\ [])

  def exchange(%Config{} = config), do: exchange_config(config)
  def exchange(opts) when is_list(opts), do: opts |> Config.load() |> exchange_config()

  @doc "Return only the bearer token value."
  @spec access_token(keyword() | Config.t()) :: {:ok, String.t()} | {:error, Error.t()}
  def access_token(opts \\ []) do
    case exchange(opts) do
      {:ok, %__MODULE__{value: value}} -> {:ok, value}
      {:error, _} = error -> error
    end
  end

  defp sign_client_secret(config) do
    now = System.system_time(:second)

    with :ok <- config_error(Config.validate(config)),
         {:ok, pem} <- config_result(Config.private_key_pem(config)) do
      claims = %{
        "sub" => config.client_id,
        "aud" => @audience,
        "iat" => now,
        "exp" => now + config.client_secret_ttl_seconds,
        "iss" => config.team_id
      }

      header = %{"alg" => "ES256", "kid" => config.key_id}

      try do
        jwk = JOSE.JWK.from_pem(pem)
        {_jws, compact} = JOSE.JWT.sign(jwk, header, claims) |> JOSE.JWS.compact()
        {:ok, compact}
      rescue
        _error ->
          {:error,
           Error.local(
             :invalid_private_key,
             "could not sign client secret with the configured PEM key"
           )}
      end
    end
  end

  defp exchange_config(config) do
    with :ok <- config_error(Config.validate(config)),
         {:ok, secret} <- sign_client_secret(config),
         {:ok, response} <- token_request(config, secret),
         {:ok, token} <- parse_token_response(response) do
      {:ok, token}
    end
  end

  defp token_request(config, secret) do
    headers = [
      {"accept", "application/json"},
      {"content-type", "application/x-www-form-urlencoded"}
    ]

    req =
      Req.new(retry: false, redirect: false)
      |> Req.merge(config.req_options)
      |> Req.merge(headers: headers)

    case Req.post(req,
           url: config.token_url,
           form: [
             grant_type: "client_credentials",
             client_id: config.client_id,
             client_secret: secret,
             scope: "searchadsorg"
           ]
         ) do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
        {:ok, body}

      {:ok, %Req.Response{status: status, body: body}} ->
        {:error, Error.from_http(status, body)}

      {:error, _reason} ->
        {:error,
         Error.local(
           :oauth_transport_error,
           "OAuth token request failed before receiving a response"
         )}
    end
  end

  defp parse_token_response(body) when is_map(body) do
    value = body["access_token"] || body[:access_token]
    token_type = body["token_type"] || body[:token_type]
    scope = body["scope"] || body[:scope]
    expires_in = body["expires_in"] || body[:expires_in]

    cond do
      not (is_binary(value) and value != "") ->
        {:error,
         Error.local(
           :invalid_token_response,
           "OAuth response did not include a usable access_token"
         )}

      token_type != "Bearer" ->
        {:error, Error.local(:invalid_token_response, "OAuth response token_type must be Bearer")}

      not is_integer(expires_in) or expires_in <= 0 ->
        {:error,
         Error.local(
           :invalid_token_response,
           "OAuth response expires_in must be a positive integer"
         )}

      scope != "searchadsorg" ->
        {:error,
         Error.local(:invalid_token_response, "OAuth response scope must be searchadsorg")}

      true ->
        {:ok,
         %__MODULE__{
           value: value,
           token_type: token_type,
           scope: scope,
           expires_at: System.system_time(:second) + expires_in
         }}
    end
  end

  defp parse_token_response(_body),
    do: {:error, Error.local(:invalid_token_response, "OAuth response must be a JSON object")}

  defp config_error(:ok), do: :ok
  defp config_error({:error, code, message}), do: {:error, Error.local(code, message)}

  defp config_result({:ok, value}), do: {:ok, value}
  defp config_result({:error, code, message}), do: {:error, Error.local(code, message)}
end
