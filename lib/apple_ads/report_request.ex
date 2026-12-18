defmodule AppleAds.ReportRequest do
  @moduledoc "Typed request body for Apple Ads campaign and ad group reports."

  alias AppleAds.{Error, Pagination}

  defstruct [:time_range, :filters, :sorting, :pagination, :fields, :group_by, :options]

  @type t :: %__MODULE__{
          time_range: map() | nil,
          filters: [map()] | nil,
          sorting: [map()] | nil,
          pagination: Pagination.t() | map() | nil,
          fields: [String.t()] | nil,
          group_by: [String.t()] | nil,
          options: map() | nil
        }

  @doc "Build a report request from snake-case keyword options."
  @spec new(keyword()) :: {:ok, t()} | {:error, Error.t()}
  def new(opts \\ []) when is_list(opts) do
    request = %__MODULE__{
      time_range: Keyword.get(opts, :time_range),
      filters: Keyword.get(opts, :filters),
      sorting: Keyword.get(opts, :sorting),
      pagination: Keyword.get(opts, :pagination),
      fields: Keyword.get(opts, :fields),
      group_by: Keyword.get(opts, :group_by),
      options: Keyword.get(opts, :options)
    }

    with :ok <- validate_request(to_map(request)) do
      {:ok, request}
    end
  end

  @doc false
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = request) do
    %{}
    |> put_if_set("timeRange", request.time_range)
    |> put_if_set("filters", request.filters)
    |> put_if_set("sorting", request.sorting)
    |> put_if_set("pagination", pagination_map(request.pagination))
    |> put_if_set("fields", request.fields)
    |> put_if_set("groupBy", request.group_by)
    |> put_if_set("options", request.options)
  end

  @doc false
  @spec normalize(t() | map()) :: {:ok, map()} | {:error, Error.t()}
  def normalize(%__MODULE__{} = request) do
    request |> to_map() |> validate_and_return()
  end

  def normalize(request) when is_map(request), do: validate_and_return(request)

  def normalize(_request),
    do:
      {:error,
       Error.local(
         :invalid_report_request,
         "report request must be a map or AppleAds.ReportRequest"
       )}

  @doc false
  @spec validate_ad_group_filter(map(), :apps | :business_brands) :: :ok | {:error, Error.t()}
  def validate_ad_group_filter(request, product) do
    filters = value(request, "filters") || []
    accepted_fields = if product == :apps, do: ["campaignId"], else: ["campaignId", "adGroupId"]

    if is_list(filters) and Enum.any?(filters, &(value(&1, "field") in accepted_fields)) do
      :ok
    else
      {:error,
       Error.local(
         :invalid_report_request,
         if(product == :apps,
           do: "App Store ad group reports require a campaignId filter",
           else: "Apple Maps ad group reports require a campaignId or adGroupId filter"
         )
       )}
    end
  end

  defp validate_and_return(request) do
    with :ok <- validate_request(request) do
      {:ok, request}
    end
  end

  defp validate_request(request) do
    time_range = value(request, "timeRange")

    with :ok <- validate_time_range(time_range),
         :ok <- validate_list(value(request, "filters"), :filters),
         :ok <- validate_list(value(request, "sorting"), :sorting),
         :ok <- validate_list(value(request, "fields"), :fields),
         :ok <- validate_list(value(request, "groupBy"), :group_by),
         :ok <- validate_pagination(value(request, "pagination")) do
      :ok
    end
  end

  defp validate_time_range(time_range) when is_map(time_range) do
    start_date = value(time_range, "start")
    end_date = value(time_range, "end")
    time_zone = value(time_range, "timeZone")
    granularity = value(time_range, "granularity")

    with {:ok, start_day} <- date(start_date, "start"),
         {:ok, end_day} <- date(end_date, "end"),
         :ok <- validate_order(start_day, end_day),
         :ok <- validate_time_zone(time_zone),
         :ok <- validate_granularity(granularity) do
      :ok
    end
  end

  defp validate_time_range(_),
    do: invalid("report request requires a timeRange map with start, end, and timeZone")

  defp date(value, field) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} ->
        {:ok, date}

      _ ->
        {:error, Error.local(:invalid_report_request, "timeRange.#{field} must use YYYY-MM-DD")}
    end
  end

  defp date(_value, field),
    do: {:error, Error.local(:invalid_report_request, "timeRange.#{field} must use YYYY-MM-DD")}

  defp validate_order(start_day, end_day) do
    if Date.compare(start_day, end_day) in [:lt, :eq],
      do: :ok,
      else: invalid("timeRange.start must be on or before timeRange.end")
  end

  defp validate_time_zone(zone) when zone in ["UTC", "ORTZ"], do: :ok
  defp validate_time_zone(_), do: invalid("timeRange.timeZone must be UTC or ORTZ")

  defp validate_granularity(nil), do: :ok
  defp validate_granularity(value) when value in ["HOURLY", "DAILY", "WEEKLY", "MONTHLY"], do: :ok

  defp validate_granularity(_),
    do: invalid("timeRange.granularity must be HOURLY, DAILY, WEEKLY, or MONTHLY")

  defp validate_list(nil, _field), do: :ok
  defp validate_list(value, _field) when is_list(value), do: :ok
  defp validate_list(_value, field), do: invalid("report #{field} must be a list")

  defp validate_pagination(nil), do: :ok

  defp validate_pagination(%Pagination{} = pagination),
    do: Pagination.validate(pagination, :report)

  defp validate_pagination(pagination) when is_map(pagination),
    do: Pagination.validate(pagination, :report)

  defp validate_pagination(_),
    do: invalid("report pagination must be a map or AppleAds.Pagination")

  defp pagination_map(%Pagination{} = pagination), do: Pagination.to_map(pagination)
  defp pagination_map(pagination), do: pagination

  defp put_if_set(map, _key, nil), do: map
  defp put_if_set(map, key, value), do: Map.put(map, key, value)

  defp value(map, key) when is_map(map) do
    Map.get(map, key, Map.get(map, String.to_atom(key)))
  end

  defp value(_map, _key), do: nil

  defp invalid(message), do: {:error, Error.local(:invalid_report_request, message)}
end
