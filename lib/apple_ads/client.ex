defmodule AppleAds.Client do
  @moduledoc false

  alias AppleAds.{Config, Error, TokenCache}

  @account_header "x-ap-context"

  @spec request(atom(), String.t(), map() | nil, String.t() | nil, keyword()) ::
          {:ok, map() | binary()} | {:error, Error.t()}
  def request(method, path, body \\ nil, ad_account_id \\ nil, opts \\ []) do
    config = Config.load(opts)

    with :ok <- config_error(Config.validate(config)),
         {:ok, token} <- TokenCache.fetch(config),
         {:ok, response} <- api_request(config, token.value, method, path, body, ad_account_id) do
      {:ok, response}
    end
  end

  defp api_request(config, access_token, method, path, body, ad_account_id) do
    headers = [
      {"accept", "application/json"},
      {"authorization", "Bearer #{access_token}"}
    ]

    headers =
      if ad_account_id,
        do: [{@account_header, "adAccountId=#{ad_account_id}"} | headers],
        else: headers

    req =
      Req.new(retry: false, redirect: false)
      |> Req.merge(config.req_options)
      |> Req.merge(base_url: config.base_url, headers: headers)

    request_options = if is_nil(body), do: [], else: [json: body]

    case Req.request(req, Keyword.merge([method: method, url: path], request_options)) do
      {:ok, %Req.Response{status: status, body: response_body}} when status in 200..299 ->
        if Error.has_api_error?(response_body) do
          {:error, Error.from_http(status, response_body)}
        else
          {:ok, response_body}
        end

      {:ok, %Req.Response{status: status, body: response_body}} ->
        {:error, Error.from_http(status, response_body)}

      {:error, _reason} ->
        {:error,
         Error.local(:transport_error, "Apple Ads request failed before receiving a response")}
    end
  end

  defp config_error(:ok), do: :ok
  defp config_error({:error, code, message}), do: {:error, Error.local(code, message)}
end
