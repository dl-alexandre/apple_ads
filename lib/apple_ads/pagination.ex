defmodule AppleAds.Pagination do
  @moduledoc """
  Typed offset pagination used by query and reporting requests.

  Apple Ads query pagination uses `offset`, `pageSize`, and optional
  `fetchTotalCount`. Reporting uses the same first two fields and documents a
  maximum page size of 5,000.
  """

  defstruct offset: 0, page_size: nil, fetch_total_count: nil

  @type t :: %__MODULE__{
          offset: non_neg_integer(),
          page_size: pos_integer() | nil,
          fetch_total_count: boolean() | nil
        }

  @doc "Build pagination from snake-case keyword options."
  @spec new(keyword()) :: {:ok, t()} | {:error, AppleAds.Error.t()}
  def new(opts \\ []) when is_list(opts) do
    pagination = %__MODULE__{
      offset: Keyword.get(opts, :offset, 0),
      page_size: Keyword.get(opts, :page_size),
      fetch_total_count: Keyword.get(opts, :fetch_total_count)
    }

    with :ok <- validate(pagination, :query), do: {:ok, pagination}
  end

  @doc false
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = pagination) do
    %{}
    |> put_if_set("offset", pagination.offset)
    |> put_if_set("pageSize", pagination.page_size)
    |> put_if_set("fetchTotalCount", pagination.fetch_total_count)
  end

  @doc false
  @spec validate(t() | map(), :query | :report) :: :ok | {:error, AppleAds.Error.t()}
  def validate(%__MODULE__{} = pagination, kind) do
    validate_values(pagination.offset, pagination.page_size, pagination.fetch_total_count, kind)
  end

  def validate(pagination, kind) when is_map(pagination) do
    offset = value(pagination, "offset")
    page_size = value(pagination, "pageSize")
    fetch_total_count = value(pagination, "fetchTotalCount")
    validate_values(offset, page_size, fetch_total_count, kind)
  end

  def validate(_pagination, _kind),
    do:
      {:error,
       AppleAds.Error.local(
         :invalid_pagination,
         "pagination must be a map or AppleAds.Pagination"
       )}

  defp validate_values(offset, page_size, fetch_total_count, kind)
       when is_integer(offset) and offset >= 0 do
    with :ok <- validate_page_size(page_size, kind) do
      validate_total_count(fetch_total_count)
    end
  end

  defp validate_values(_, _, _, _),
    do: invalid("pagination offset must be a non-negative integer")

  defp validate_page_size(nil, _kind), do: :ok

  defp validate_page_size(size, :report) when is_integer(size) and size > 5_000,
    do: invalid("report pagination page_size cannot exceed 5000")

  defp validate_page_size(size, _kind) when is_integer(size) and size > 0, do: :ok
  defp validate_page_size(_, _), do: invalid("pagination page_size must be a positive integer")

  defp validate_total_count(value) when is_nil(value) or is_boolean(value), do: :ok
  defp validate_total_count(_), do: invalid("pagination fetch_total_count must be a boolean")

  defp invalid(message), do: {:error, AppleAds.Error.local(:invalid_pagination, message)}

  defp put_if_set(map, _key, nil), do: map
  defp put_if_set(map, key, value), do: Map.put(map, key, value)

  defp value(map, key), do: Map.get(map, key, Map.get(map, String.to_atom(key)))
end
