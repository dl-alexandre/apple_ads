defmodule AppleAds.TestServer do
  @moduledoc false

  import Plug.Conn

  @routes [
    {"POST", "/auth/oauth2/token"},
    {"POST", "/bad-token"},
    {"GET", "/v1/me"},
    {"GET", "/v1/acls"},
    {"GET", "/v1/orgs/23"},
    {"POST", "/v1/campaigns/query"},
    {"POST", "/v1/campaigns"},
    {"PUT", "/v1/campaigns/456"},
    {"GET", "/v1/campaigns/999"},
    {"POST", "/v1/adgroups"},
    {"PUT", "/v1/adgroups/789"},
    {"DELETE", "/v1/adgroups/789"},
    {"POST", "/v1/reports/apps/adgroups/query"},
    {"POST", "/v1/reports/business-brands/adgroups/query"},
    {"POST", "/v1/reports/business-brands/campaigns/query"}
  ]

  def install(bypass, owner) do
    Enum.each(@routes, fn {method, path} ->
      Bypass.stub(bypass, method, path, &stub(&1, owner))
    end)
  end

  def stub(conn, owner) do
    case {conn.method, conn.request_path} do
      {"POST", "/auth/oauth2/token"} ->
        token_response(conn, owner, :valid)

      {"POST", "/bad-token"} ->
        token_response(conn, owner, :invalid_scope)

      {"GET", "/v1/me"} ->
        api_response(conn, owner, %{"result" => %{"userId" => 17, "orgId" => 23}})

      {"GET", "/v1/acls"} ->
        api_response(conn, owner, %{"result" => %{"acls" => []}})

      {"GET", "/v1/orgs/23"} ->
        api_response(conn, owner, %{"result" => %{"id" => 23, "name" => "Test Org"}})

      {"POST", "/v1/campaigns/query"} ->
        campaigns_query(conn, owner)

      {"POST", "/v1/campaigns"} ->
        api_response(conn, owner, %{"result" => %{"id" => 456, "name" => "Test Campaign"}})

      {"PUT", "/v1/campaigns/456"} ->
        api_response(conn, owner, %{"result" => %{"id" => 456, "status" => "PAUSED"}})

      {"GET", "/v1/campaigns/999"} ->
        api_response(
          conn,
          owner,
          %{"error" => %{"code" => "NOT_FOUND", "message" => "Campaign not found"}},
          404
        )

      {"POST", "/v1/adgroups"} ->
        api_response(conn, owner, %{"result" => %{"id" => 789}})

      {"PUT", "/v1/adgroups/789"} ->
        api_response(conn, owner, %{"result" => %{"id" => 789, "status" => "PAUSED"}})

      {"DELETE", "/v1/adgroups/789"} ->
        api_response(conn, owner, %{"result" => %{"id" => 789, "deleted" => true}})

      {"POST", "/v1/reports/apps/adgroups/query"} ->
        api_response(conn, owner, %{
          "result" => %{"rows" => []},
          "pagination" => %{"offset" => 0, "pageSize" => 100}
        })

      {"POST", "/v1/reports/business-brands/adgroups/query"} ->
        api_response(conn, owner, %{
          "result" => %{"rows" => []},
          "pagination" => %{"offset" => 0, "pageSize" => 100}
        })

      {"POST", "/v1/reports/business-brands/campaigns/query"} ->
        api_response(conn, owner, %{
          "result" => %{"rows" => []},
          "pagination" => %{"offset" => 0, "pageSize" => 100}
        })

      _ ->
        json_response(conn, 404, %{"error" => %{"code" => "NOT_FOUND"}})
    end
  end

  defp token_response(conn, owner, mode) do
    {:ok, raw_body, conn} = read_body(conn)
    send(owner, {:oauth_request, conn.request_path, URI.decode_query(raw_body), conn.req_headers})

    response = %{
      "access_token" => "test-access-token",
      "token_type" => "Bearer",
      "expires_in" => 3600,
      "scope" => if(mode == :valid, do: "searchadsorg", else: "wrong-scope")
    }

    json_response(conn, 200, response)
  end

  defp api_response(conn, owner, response, status \\ 200) do
    {body, conn} = if conn.method in ["POST", "PUT"], do: read_json(conn), else: {nil, conn}
    send(owner, {:api_request, conn.method, conn.request_path, body, conn.req_headers})
    json_response(conn, status, response)
  end

  defp campaigns_query(conn, owner) do
    {body, conn} = read_json(conn)
    offset = get_in(body, ["pagination", "offset"])

    {items, total_count} =
      case offset do
        nil -> {[], 0}
        0 -> {[%{"id" => 1}, %{"id" => 2}], 3}
        _ -> {[%{"id" => 3}], 3}
      end

    response = %{
      "result" => items,
      "pagination" => %{"offset" => offset, "pageSize" => 2, "totalCount" => total_count}
    }

    send(owner, {:api_request, conn.method, conn.request_path, body, conn.req_headers})
    json_response(conn, 200, response)
  end

  defp read_json(conn) do
    {:ok, body, conn} = read_body(conn)
    {Jason.decode!(body), conn}
  end

  defp json_response(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> resp(status, Jason.encode!(body))
  end
end
