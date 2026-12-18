defmodule AppleAds.Config do
  @moduledoc """
  Configuration for Apple Ads OAuth and API requests.

  Public entry points read application environment `:apple_ads` and merge
  per-call keyword overrides. The private key may be supplied inline or read
  from `private_key_path`; its value and path are excluded from Inspect output.

  `base_url`, `token_url`, and `req_options` are intended for custom HTTP
  adapters, local mocks, and timeout or transport configuration.
  """

  @derive {Inspect, except: [:private_key, :private_key_path]}

  @default_base_url "https://api.ads.apple.com"
  @default_token_url "https://appleid.apple.com/auth/oauth2/token"
  @default_client_secret_ttl 30 * 24 * 60 * 60
  @max_client_secret_ttl 180 * 24 * 60 * 60

  defstruct [
    :client_id,
    :team_id,
    :key_id,
    :private_key,
    :private_key_path,
    base_url: @default_base_url,
    token_url: @default_token_url,
    client_secret_ttl_seconds: @default_client_secret_ttl,
    req_options: []
  ]

  @type t :: %__MODULE__{
          client_id: String.t() | nil,
          team_id: String.t() | nil,
          key_id: String.t() | nil,
          private_key: String.t() | nil,
          private_key_path: String.t() | nil,
          base_url: String.t(),
          token_url: String.t(),
          client_secret_ttl_seconds: pos_integer(),
          req_options: keyword()
        }

  @doc "Load application config merged with per-call overrides."
  @spec load(keyword()) :: t()
  def load(opts \\ []) when is_list(opts) do
    merged = Keyword.merge(Application.get_all_env(:apple_ads), opts)

    %__MODULE__{
      client_id: value(merged, :client_id),
      team_id: value(merged, :team_id),
      key_id: value(merged, :key_id),
      private_key: value(merged, :private_key),
      private_key_path: value(merged, :private_key_path),
      base_url: Keyword.get(merged, :base_url, @default_base_url),
      token_url: Keyword.get(merged, :token_url, @default_token_url),
      client_secret_ttl_seconds:
        Keyword.get(merged, :client_secret_ttl_seconds, @default_client_secret_ttl),
      req_options: Keyword.get(merged, :req_options, [])
    }
  end

  @doc false
  @spec validate(t()) :: :ok | {:error, atom(), String.t()}
  def validate(%__MODULE__{} = config) do
    with :ok <- required(config.client_id, :client_id),
         :ok <- required(config.team_id, :team_id),
         :ok <- required(config.key_id, :key_id),
         :ok <- validate_private_key(config),
         :ok <- validate_url(config.base_url, :base_url),
         :ok <- validate_url(config.token_url, :token_url),
         :ok <- validate_ttl(config.client_secret_ttl_seconds),
         :ok <- validate_req_options(config.req_options) do
      :ok
    end
  end

  @doc false
  @spec private_key_pem(t()) :: {:ok, String.t()} | {:error, atom(), String.t()}
  def private_key_pem(%__MODULE__{private_key: pem}) when is_binary(pem) and pem != "" do
    {:ok, pem}
  end

  def private_key_pem(%__MODULE__{private_key_path: path}) when is_binary(path) and path != "" do
    case File.read(path) do
      {:ok, pem} -> {:ok, pem}
      {:error, _} -> {:error, :private_key_unreadable, "could not read :private_key_path"}
    end
  end

  def private_key_pem(_),
    do: {:error, :missing_config, "set either :private_key or :private_key_path"}

  @doc false
  @spec max_client_secret_ttl() :: pos_integer()
  def max_client_secret_ttl, do: @max_client_secret_ttl

  defp value(opts, key) do
    case Keyword.get(opts, key) do
      "" -> nil
      value -> value
    end
  end

  defp required(value, _key) when is_binary(value) and value != "", do: :ok
  defp required(_value, key), do: {:error, :missing_config, "set :#{key}"}

  defp validate_private_key(%__MODULE__{} = config) do
    case private_key_pem(config) do
      {:ok, pem} when is_binary(pem) and byte_size(pem) > 0 -> :ok
      {:ok, _} -> {:error, :invalid_private_key, "private key PEM is empty"}
      {:error, code, message} -> {:error, code, message}
    end
  end

  defp validate_url(value, key) when is_binary(value) do
    case URI.parse(value) do
      %URI{scheme: scheme, host: host} when scheme in ["http", "https"] and is_binary(host) ->
        :ok

      _ ->
        {:error, :invalid_config, ":#{key} must be an absolute HTTP or HTTPS URL"}
    end
  end

  defp validate_url(_value, key),
    do: {:error, :invalid_config, ":#{key} must be an absolute HTTP or HTTPS URL"}

  defp validate_ttl(ttl) when is_integer(ttl) and ttl > 0 and ttl < @max_client_secret_ttl,
    do: :ok

  defp validate_ttl(_ttl),
    do:
      {:error, :invalid_config,
       ":client_secret_ttl_seconds must be positive and less than 180 days"}

  defp validate_req_options(options) when is_list(options) do
    if Keyword.keyword?(options),
      do: :ok,
      else: {:error, :invalid_config, ":req_options must be a keyword list"}
  end

  defp validate_req_options(_),
    do: {:error, :invalid_config, ":req_options must be a keyword list"}
end
