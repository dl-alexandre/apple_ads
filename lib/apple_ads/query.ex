defmodule AppleAds.Query do
  @moduledoc """
  Typed request body for Apple Ads `/query` endpoints.

  Query fields are passed through as documented API objects. Query filters are
  combined by Apple with logical AND. Unknown fields and operators are left for
  Apple to validate so its endpoint-specific schema error is preserved.
  """

  alias AppleAds.{Error, Pagination}

  defstruct [:filters, :sorting, :pagination, :fields]

  @type t :: %__MODULE__{
          filters: [map()] | nil,
          sorting: [map()] | nil,
          pagination: Pagination.t() | map() | nil,
          fields: [String.t()] | nil
        }

  @doc "Build a query from snake-case keyword options."
  @spec new(keyword()) :: {:ok, t()} | {:error, Error.t()}
  def new(opts \\ []) when is_list(opts) do
    query = %__MODULE__{
      filters: Keyword.get(opts, :filters),
      sorting: Keyword.get(opts, :sorting),
      pagination: Keyword.get(opts, :pagination),
      fields: Keyword.get(opts, :fields)
    }

    with :ok <- validate_list(query.filters, :filters),
         :ok <- validate_list(query.sorting, :sorting),
         :ok <- validate_list(query.fields, :fields),
         :ok <- validate_pagination(query.pagination) do
      {:ok, query}
    end
  end

  @doc false
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = query) do
    %{}
    |> put_if_set("filters", query.filters)
    |> put_if_set("sorting", query.sorting)
    |> put_if_set("pagination", pagination_map(query.pagination))
    |> put_if_set("fields", query.fields)
  end

  @doc false
  @spec normalize(t() | map()) :: {:ok, map()} | {:error, Error.t()}
  def normalize(%__MODULE__{} = query) do
    with :ok <- validate_list(query.filters, :filters),
         :ok <- validate_list(query.sorting, :sorting),
         :ok <- validate_list(query.fields, :fields),
         :ok <- validate_pagination(query.pagination) do
      {:ok, to_map(query)}
    end
  end

  def normalize(query) when is_map(query) do
    pagination = value(query, "pagination")

    with :ok <- validate_api_list(value(query, "filters"), :filters),
         :ok <- validate_api_list(value(query, "sorting"), :sorting),
         :ok <- validate_api_list(value(query, "fields"), :fields),
         :ok <- validate_pagination(pagination) do
      {:ok, query}
    end
  end

  def normalize(_query),
    do: {:error, Error.local(:invalid_query, "query request must be a map or AppleAds.Query")}

  defp validate_list(nil, _field), do: :ok
  defp validate_list(value, _field) when is_list(value), do: :ok
  defp validate_list(_value, field), do: invalid("query #{field} must be a list")

  defp validate_api_list(nil, _field), do: :ok
  defp validate_api_list(value, field) when is_list(value), do: validate_list(value, field)
  defp validate_api_list(_value, field), do: invalid("query #{field} must be a list")

  defp validate_pagination(nil), do: :ok

  defp validate_pagination(%Pagination{} = pagination),
    do: Pagination.validate(pagination, :query)

  defp validate_pagination(pagination) when is_map(pagination),
    do: Pagination.validate(pagination, :query)

  defp validate_pagination(_),
    do: invalid("query pagination must be a map or AppleAds.Pagination")

  defp pagination_map(%Pagination{} = pagination), do: Pagination.to_map(pagination)
  defp pagination_map(pagination), do: pagination

  defp put_if_set(map, _key, nil), do: map
  defp put_if_set(map, key, value), do: Map.put(map, key, value)

  defp value(map, key), do: Map.get(map, key, Map.get(map, String.to_atom(key)))
  defp invalid(message), do: {:error, Error.local(:invalid_query, message)}
end
