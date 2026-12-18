defmodule AppleAds.TokenCache do
  @moduledoc false

  use GenServer

  alias AppleAds.{Config, Token}

  @refresh_buffer_seconds 60

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, %{}, Keyword.put_new(opts, :name, __MODULE__))
  end

  @doc "Fetch a cached token, refreshing it before expiry."
  @spec fetch(Config.t() | keyword()) :: {:ok, Token.t()} | {:error, AppleAds.Error.t()}
  def fetch(config_or_opts \\ []) do
    config =
      if match?(%Config{}, config_or_opts), do: config_or_opts, else: Config.load(config_or_opts)

    GenServer.call(__MODULE__, {:fetch, config}, 30_000)
  end

  @doc "Clear all cached tokens."
  @spec clear() :: :ok
  def clear, do: GenServer.call(__MODULE__, :clear)

  @impl true
  def init(state), do: {:ok, state}

  @impl true
  def handle_call({:fetch, %Config{} = config}, _from, state) do
    case cache_key(config) do
      {:ok, key} ->
        now = System.system_time(:second)

        case Map.get(state, key) do
          %Token{expires_at: expires_at} = token
          when expires_at - now > @refresh_buffer_seconds ->
            {:reply, {:ok, token}, state}

          _expired_or_missing ->
            case Token.exchange(config) do
              {:ok, token} -> {:reply, {:ok, token}, Map.put(state, key, token)}
              {:error, _} = error -> {:reply, error, state}
            end
        end

      {:error, _} = error ->
        {:reply, error, state}
    end
  end

  def handle_call(:clear, _from, _state), do: {:reply, :ok, %{}}

  defp cache_key(config) do
    with :ok <- config_error(Config.validate(config)),
         {:ok, pem} <- Config.private_key_pem(config) do
      material =
        {config.client_id, config.team_id, config.key_id, pem, config.token_url,
         config.client_secret_ttl_seconds}

      {:ok, :crypto.hash(:sha256, :erlang.term_to_binary(material))}
    end
  end

  defp config_error(:ok), do: :ok
  defp config_error({:error, code, message}), do: {:error, AppleAds.Error.local(code, message)}
end
