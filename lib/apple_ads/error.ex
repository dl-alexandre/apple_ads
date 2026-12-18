defmodule AppleAds.Error do
  @moduledoc "Structured error returned by the Apple Ads client."

  defexception [:message, :status, :code, :details]

  @type t :: %__MODULE__{
          message: String.t(),
          status: non_neg_integer() | nil,
          code: String.t() | atom() | nil,
          details: term()
        }

  @doc false
  @spec from_http(non_neg_integer(), term()) :: t()
  def from_http(status, body) do
    safe_body = redact(body)
    api_error = error_object(safe_body)

    %__MODULE__{
      status: status,
      code: get_value(api_error, "code"),
      message:
        get_value(api_error, "message") || "Apple Ads Platform API returned HTTP #{status}",
      details: safe_body
    }
  end

  @doc false
  @spec local(atom(), String.t(), term()) :: t()
  def local(code, message, details \\ nil) do
    %__MODULE__{code: code, message: message, details: details}
  end

  @doc false
  def has_api_error?(%{"error" => error}) when is_map(error) and map_size(error) > 0, do: true
  def has_api_error?(%{error: error}) when is_map(error) and map_size(error) > 0, do: true
  def has_api_error?(_), do: false

  defp error_object(%{"error" => error}) when is_map(error), do: error
  defp error_object(%{error: error}) when is_map(error), do: error
  defp error_object(body), do: body

  defp get_value(map, key) when is_map(map),
    do: Map.get(map, key) || Map.get(map, String.to_atom(key))

  defp get_value(_, _), do: nil

  defp redact(value) when is_map(value) do
    Map.new(value, fn {key, item} ->
      if sensitive_key?(key), do: {key, "[REDACTED]"}, else: {key, redact(item)}
    end)
  end

  defp redact(value) when is_list(value), do: Enum.map(value, &redact/1)
  defp redact(value), do: value

  defp sensitive_key?(key) when is_atom(key), do: key |> Atom.to_string() |> sensitive_key?()

  defp sensitive_key?(key) when is_binary(key) do
    normalized = key |> String.downcase() |> String.replace("_", "") |> String.replace("-", "")

    normalized in [
      "accesstoken",
      "refreshtoken",
      "bearertoken",
      "clientsecret",
      "authorization",
      "privatekey"
    ]
  end

  defp sensitive_key?(_), do: false
end
