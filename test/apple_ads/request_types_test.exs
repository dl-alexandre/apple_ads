defmodule AppleAds.RequestTypesTest do
  use ExUnit.Case, async: true

  alias AppleAds.{Error, Pagination, Query, ReportRequest}

  test "query serializes typed pagination to Apple's field names" do
    assert {:ok, query} =
             Query.new(
               filters: [%{"field" => "status", "operator" => "EQUALS", "value" => "ENABLED"}],
               pagination: %Pagination{offset: 5, page_size: 25, fetch_total_count: true}
             )

    assert Query.to_map(query) == %{
             "filters" => [%{"field" => "status", "operator" => "EQUALS", "value" => "ENABLED"}],
             "pagination" => %{"offset" => 5, "pageSize" => 25, "fetchTotalCount" => true}
           }
  end

  test "query rejects invalid pagination locally" do
    assert {:error,
            %Error{
              code: :invalid_pagination,
              message: "pagination offset must be a non-negative integer"
            }} =
             Pagination.new(offset: -1, page_size: 10)
  end

  test "report request validates required dates and Apple's pagination limit" do
    assert {:error, %Error{code: :invalid_report_request}} =
             ReportRequest.new(
               time_range: %{"start" => "2026-12-02", "end" => "2026-12-01", "timeZone" => "UTC"}
             )

    valid_time_range = %{"start" => "2026-12-01", "end" => "2026-12-02", "timeZone" => "ORTZ"}

    assert {:error,
            %Error{
              code: :invalid_pagination,
              message: "report pagination page_size cannot exceed 5000"
            }} =
             ReportRequest.new(
               time_range: valid_time_range,
               pagination: %Pagination{offset: 0, page_size: 5001}
             )
  end
end
