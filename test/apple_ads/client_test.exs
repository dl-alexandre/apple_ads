defmodule AppleAds.ClientTest do
  use ExUnit.Case, async: false

  alias AppleAds.{Error, Pagination, Query, ReportRequest, TokenCache}

  setup do
    bypass = Bypass.open()
    owner = self()
    previous_env = Application.get_all_env(:apple_ads)

    opts = [
      client_id: "SEARCHADS.client",
      team_id: "SEARCHADS.team",
      key_id: "test-key-id",
      private_key: AppleAds.TestKey.generate_private_key(),
      base_url: "http://localhost:#{bypass.port}",
      token_url: "http://localhost:#{bypass.port}/auth/oauth2/token",
      req_options: [retry: false]
    ]

    Application.put_all_env(apple_ads: [])
    :ok = TokenCache.clear()
    AppleAds.TestServer.install(bypass, owner)

    on_exit(fn ->
      Application.put_all_env(apple_ads: previous_env)
      TokenCache.clear()
    end)

    {:ok, bypass: bypass, owner: owner, opts: opts}
  end

  test "exchanges the signed client secret for a cached bearer token", %{opts: opts, owner: owner} do
    assert {:ok, token} = AppleAds.token(opts)
    assert token.value == "test-access-token"
    assert token.token_type == "Bearer"
    assert token.scope == "searchadsorg"
    assert token.expires_at > System.system_time(:second)

    assert_receive {:oauth_request, "/auth/oauth2/token", form, headers}
    assert form["grant_type"] == "client_credentials"
    assert form["client_id"] == "SEARCHADS.client"
    assert form["scope"] == "searchadsorg"
    assert length(String.split(form["client_secret"], ".")) == 3
    assert {"content-type", "application/x-www-form-urlencoded"} in headers

    assert {:ok, ^token} = AppleAds.token(opts)
    refute_receive {:oauth_request, _, _, _}, 50
    assert owner == self()
  end

  test "uses account-free identity paths and scopes ad-account queries", %{opts: opts} do
    assert {:ok, %{"result" => %{"orgId" => 23}}} = AppleAds.me(opts)
    assert_receive {:oauth_request, _, _, _}
    assert_receive {:api_request, "GET", "/v1/me", nil, me_headers}
    refute header(me_headers, "x-ap-context")

    assert {:ok, %{"result" => %{"id" => 23}}} = AppleAds.get_org("23", opts)
    assert_receive {:api_request, "GET", "/v1/orgs/23", nil, org_headers}
    refute header(org_headers, "x-ap-context")

    assert {:ok, %{"result" => []}} = AppleAds.query_campaigns(123, %Query{}, opts)
    assert_receive {:api_request, "POST", "/v1/campaigns/query", %{}, campaign_headers}
    assert header(campaign_headers, "x-ap-context") == "adAccountId=123"
    assert header(campaign_headers, "authorization") == "Bearer test-access-token"
  end

  test "sends the documented campaign create shape to the v1 endpoint", %{opts: opts} do
    attributes = %{
      "name" => "Test Campaign",
      "adAccountId" => 123,
      "billingEvent" => "TAPS",
      "promotedObjectType" => "APPSTORE_APP",
      "promotedObjectId" => "987654321",
      "dailyBudget" => %{"value" => %{"amount" => "10.00", "currency" => "USD"}},
      "targeting" => %{"countryOrRegion" => %{"include" => ["US"]}},
      "bidStrategy" => %{"bidStrategyType" => "MANUAL_CPT", "bidStrategyGoal" => "TAP"},
      "status" => "PAUSED"
    }

    assert {:ok, %{"result" => %{"id" => 456}}} = AppleAds.create_campaign(123, attributes, opts)
    assert_receive {:oauth_request, _, _, _}
    assert_receive {:api_request, "POST", "/v1/campaigns", ^attributes, headers}
    assert header(headers, "x-ap-context") == "adAccountId=123"
  end

  test "sends the documented ad group create shape to the v1 endpoint", %{opts: opts} do
    attributes = %{
      "name" => "Test Ad Group",
      "campaignId" => 456,
      "pricingModel" => "CPT",
      "bidStrategy" => %{
        "bidStrategyType" => "MANUAL_CPT",
        "bidStrategyGoal" => "TAP",
        "bid" => %{"amount" => "1.00", "currency" => "USD"}
      },
      "status" => "PAUSED"
    }

    assert {:ok, %{"result" => %{"id" => 789}}} = AppleAds.create_ad_group(123, attributes, opts)
    assert_receive {:oauth_request, _, _, _}
    assert_receive {:api_request, "POST", "/v1/adgroups", ^attributes, headers}
    assert header(headers, "x-ap-context") == "adAccountId=123"
  end

  test "sends partial updates and deletes through documented campaign and ad group routes", %{
    opts: opts
  } do
    assert {:ok, %{"result" => %{"status" => "PAUSED"}}} =
             AppleAds.update_campaign(123, 456, %{"status" => "PAUSED"}, opts)

    assert_receive {:oauth_request, _, _, _}
    assert_receive {:api_request, "PUT", "/v1/campaigns/456", %{"status" => "PAUSED"}, _}

    assert {:ok, %{"result" => %{"status" => "PAUSED"}}} =
             AppleAds.update_ad_group(123, 789, %{"status" => "PAUSED"}, opts)

    assert_receive {:api_request, "PUT", "/v1/adgroups/789", %{"status" => "PAUSED"}, _}

    assert {:ok, %{"result" => %{"deleted" => true}}} = AppleAds.delete_ad_group(123, 789, opts)
    assert_receive {:api_request, "DELETE", "/v1/adgroups/789", nil, _}
  end

  test "collects campaign pages using zero-based offset and totalCount", %{opts: opts} do
    query = %Query{pagination: %Pagination{page_size: 2}}

    assert {:ok, campaigns} = AppleAds.all_campaigns(123, query, opts)
    assert Enum.map(campaigns, & &1["id"]) == [1, 2, 3]

    assert_receive {:oauth_request, _, _, _}
    assert_receive {:api_request, "POST", "/v1/campaigns/query", first, _}
    assert first["pagination"] == %{"offset" => 0, "pageSize" => 2, "fetchTotalCount" => true}
    assert_receive {:api_request, "POST", "/v1/campaigns/query", second, _}
    assert second["pagination"] == %{"offset" => 2, "pageSize" => 2, "fetchTotalCount" => true}
  end

  test "rejects all-page requests without an explicit page size", %{opts: opts} do
    assert {:error, %Error{code: :invalid_pagination}} =
             AppleAds.all_campaigns(123, %Query{}, opts)
  end

  test "sends typed ad-group report with the campaign filter", %{opts: opts} do
    assert {:ok, request} =
             ReportRequest.new(
               time_range: %{
                 "start" => "2026-11-01",
                 "end" => "2026-11-30",
                 "timeZone" => "ORTZ",
                 "granularity" => "DAILY"
               },
               filters: [%{"field" => "campaignId", "operator" => "EQUALS", "value" => "456"}],
               group_by: ["deviceClass"],
               pagination: %Pagination{offset: 0, page_size: 100}
             )

    assert {:ok, %{"result" => %{"rows" => []}}} =
             AppleAds.ad_group_report(123, :apps, request, opts)

    assert_receive {:oauth_request, _, _, _}
    assert_receive {:api_request, "POST", "/v1/reports/apps/adgroups/query", body, headers}
    assert body["timeRange"]["granularity"] == "DAILY"

    assert body["filters"] == [
             %{"field" => "campaignId", "operator" => "EQUALS", "value" => "456"}
           ]

    assert body["pagination"] == %{"offset" => 0, "pageSize" => 100}
    assert header(headers, "x-ap-context") == "adAccountId=123"
  end

  test "requires App Store report scope and selects the Apple Maps campaign route", %{
    opts: opts
  } do
    request = %{
      "timeRange" => %{"start" => "2026-11-01", "end" => "2026-11-01", "timeZone" => "UTC"}
    }

    assert {:error,
            %Error{
              code: :invalid_report_request,
              message: "App Store ad group reports require a campaignId filter"
            }} =
             AppleAds.ad_group_report(123, :apps, request, opts)

    assert {:ok, %{"result" => %{"rows" => []}}} =
             AppleAds.campaign_report(123, :business_brands, request, opts)

    assert_receive {:oauth_request, _, _, _}

    assert_receive {:api_request, "POST", "/v1/reports/business-brands/campaigns/query", ^request,
                    headers}

    assert header(headers, "x-ap-context") == "adAccountId=123"
  end

  test "accepts Apple Maps ad-group report scoped only to adGroupId", %{opts: opts} do
    request = %{
      "timeRange" => %{"start" => "2026-11-01", "end" => "2026-11-30", "timeZone" => "UTC"},
      "filters" => [%{"field" => "adGroupId", "operator" => "EQUALS", "value" => "789"}]
    }

    assert {:ok, %{"result" => %{"rows" => []}}} =
             AppleAds.ad_group_report(123, :business_brands, request, opts)

    assert_receive {:oauth_request, _, _, _}

    assert_receive {:api_request, "POST", "/v1/reports/business-brands/adgroups/query", ^request,
                    _}
  end

  test "preserves Apple API status, code, and message", %{opts: opts} do
    assert {:error, %Error{status: 404, code: "NOT_FOUND", message: "Campaign not found"}} =
             AppleAds.get_campaign(123, 999, opts)

    assert_receive {:oauth_request, _, _, _}
    assert_receive {:api_request, "GET", "/v1/campaigns/999", nil, _}
  end

  test "reports bad IDs, missing fields, and immutable updates before sending a request", %{
    opts: opts
  } do
    assert {:error, %Error{code: :invalid_id}} = AppleAds.get_campaign(123, "12/3", opts)

    assert {:error, %Error{code: :missing_required_field}} =
             AppleAds.create_campaign(123, %{}, opts)

    campaign_without_status = %{
      "name" => "Test",
      "adAccountId" => 123,
      "billingEvent" => "TAPS",
      "promotedObjectType" => "APPSTORE_APP",
      "promotedObjectId" => "987654321",
      "dailyBudget" => %{"value" => %{"amount" => "10.00", "currency" => "USD"}},
      "targeting" => %{},
      "bidStrategy" => %{"bidStrategyType" => "MANUAL_CPT", "bidStrategyGoal" => "TAP"}
    }

    assert {:error, %Error{code: :missing_required_field, message: message}} =
             AppleAds.create_campaign(123, campaign_without_status, opts)

    assert message =~ "status"

    mismatched_campaign = %{
      "name" => "Test",
      "adAccountId" => 456,
      "billingEvent" => "TAPS",
      "promotedObjectType" => "APPSTORE_APP",
      "promotedObjectId" => "987654321",
      "dailyBudget" => %{"value" => %{"amount" => "10.00", "currency" => "USD"}},
      "targeting" => %{},
      "bidStrategy" => %{"bidStrategyType" => "MANUAL_CPT", "bidStrategyGoal" => "TAP"},
      "status" => "PAUSED"
    }

    assert {:error, %Error{code: :account_mismatch}} =
             AppleAds.create_campaign(123, mismatched_campaign, opts)

    assert {:error, %Error{code: :immutable_fields}} =
             AppleAds.update_ad_group(123, 789, %{"campaignId" => 456}, opts)

    assert {:error, %Error{code: :missing_required_field}} =
             AppleAds.create_ad_group(
               123,
               %{"name" => "Test", "campaignId" => 456, "pricingModel" => "CPT"},
               opts
             )

    assert {:error, %Error{code: :invalid_status}} =
             AppleAds.create_ad_group(
               123,
               %{
                 "name" => "Test",
                 "campaignId" => 456,
                 "pricingModel" => "CPT",
                 "status" => "ACTIVE"
               },
               opts
             )

    refute_receive {:oauth_request, _, _, _}, 50
    refute_receive {:api_request, _, _, _, _}, 50
  end

  test "returns an error for invalid OAuth scope and missing configuration", %{opts: opts} do
    assert {:error, %Error{code: :invalid_token_response}} =
             AppleAds.token(
               Keyword.put(
                 opts,
                 :token_url,
                 "http://localhost:#{URI.parse(opts[:base_url]).port}/bad-token"
               )
             )

    empty = Keyword.merge(opts, client_id: nil)
    assert {:error, %Error{code: :missing_config, message: "set :client_id"}} = AppleAds.me(empty)
  end

  test "redacts credentials from API error details", %{opts: opts, bypass: bypass} do
    Bypass.stub(bypass, "GET", "/v1/orgs/23", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(
        400,
        Jason.encode!(%{
          "error" => %{
            "code" => "BAD",
            "client_secret" => "do-not-expose",
            "accessToken" => "do-not-expose-token",
            "private-key" => "do-not-expose-key",
            "Authorization" => "Bearer do-not-expose-header"
          }
        })
      )
    end)

    assert {:error,
            %Error{
              details: %{
                "error" => %{
                  "client_secret" => "[REDACTED]",
                  "accessToken" => "[REDACTED]",
                  "private-key" => "[REDACTED]",
                  "Authorization" => "[REDACTED]"
                }
              }
            } = error} = AppleAds.get_org(23, opts)

    refute inspect(error) =~ "do-not-expose"
    refute inspect(error) =~ "do-not-expose-token"
    refute inspect(error) =~ "do-not-expose-key"
    refute inspect(error) =~ "do-not-expose-header"
  end

  @tag :tmp_dir
  test "rotating a signing key at the same path forces a fresh exchange", %{
    opts: opts,
    tmp_dir: dir
  } do
    path = Path.join(dir, "signing.pem")
    on_exit(fn -> File.rm(path) end)
    File.write!(path, opts[:private_key])
    opts = opts |> Keyword.delete(:private_key) |> Keyword.put(:private_key_path, path)
    assert {:ok, _} = AppleAds.token(opts)
    assert_receive {:oauth_request, _, first, _}
    updated = AppleAds.TestKey.generate_private_key()
    File.write!(path, updated)
    assert {:ok, _} = AppleAds.token(opts)
    assert_receive {:oauth_request, _, second, _}
    refute first["client_secret"] == second["client_secret"]

    assert {true, _, _} =
             JOSE.JWT.verify_strict(
               JOSE.JWK.from_pem(updated),
               ["ES256"],
               second["client_secret"]
             )
  end

  test "account lookup uses the same ID in the path and context", %{opts: opts} do
    assert {:ok, %{"result" => %{"id" => 123}}} = AppleAds.get_ad_account("123", opts)
    assert_receive {:api_request, "GET", "/v1/ad-accounts/123", nil, headers}
    assert header(headers, "x-ap-context") == "adAccountId=123"
    assert {:error, %Error{code: :invalid_id}} = AppleAds.get_ad_account("123\n", opts)
  end

  test "a short page with more results does not end a campaign query", %{opts: opts} do
    assert {:ok, pagination} = Pagination.new(page_size: 10)
    assert {:ok, query} = Query.new(pagination: pagination)

    assert {:ok, [%{"id" => 1}, %{"id" => 2}, %{"id" => 3}]} =
             AppleAds.all_campaigns(123, query, opts)

    assert_receive {:api_request, "POST", "/v1/campaigns/query",
                    %{"pagination" => %{"offset" => 2}}, _}
  end

  test "unsafe overrides and duplicate status fields fail before OAuth", %{opts: opts} do
    for override <- [
          [token_url: "http://example.org/token"],
          [base_url: "https://example.org"],
          [req_options: [retry: :transient]],
          [req_options: [redirect: true]],
          [req_options: [headers: [{"x-ap-context", "adAccountId=1"}]]]
        ] do
      assert {:error, %Error{code: :invalid_config}} =
               AppleAds.update_campaign(
                 123,
                 456,
                 %{"status" => "PAUSED"},
                 Keyword.merge(opts, override)
               )
    end

    assert {:error, %Error{code: :invalid_request}} =
             AppleAds.update_campaign(123, 456, %{"status" => "PAUSED", status: "ENABLED"}, opts)

    refute_received {:oauth_request, _, _, _}
  end

  test "a 401 evicts the bearer token without replaying the update", %{bypass: bypass, opts: opts} do
    Bypass.expect_once(bypass, "PUT", "/v1/campaigns/456", fn conn ->
      Plug.Conn.resp(conn, 401, "")
    end)

    assert {:error, %Error{status: 401}} =
             AppleAds.update_campaign(123, 456, %{"status" => "PAUSED"}, opts)

    assert_receive {:oauth_request, _, _, _}
    refute_received {:oauth_request, _, _, _}
    assert {:ok, _} = AppleAds.me(opts)
    assert_receive {:oauth_request, _, _, _}
  end

  test "a write stops at a redirect", %{bypass: bypass, opts: opts} do
    Bypass.expect_once(bypass, "PUT", "/v1/campaigns/456", fn conn ->
      conn |> Plug.Conn.put_resp_header("location", "/v1/adgroups/789") |> Plug.Conn.resp(307, "")
    end)

    assert {:error, %Error{status: 307}} =
             AppleAds.update_campaign(123, 456, %{"status" => "PAUSED"}, opts)

    refute_received {:api_request, "PUT", "/v1/adgroups/789", _, _}
  end

  test "wraps transport failures without exposing request headers", %{opts: opts, bypass: bypass} do
    assert {:ok, _token} = AppleAds.token(opts)
    Bypass.down(bypass)
    assert {:error, %Error{code: :transport_error}} = AppleAds.me(opts)
  end

  defp header(headers, key) do
    case Enum.find(headers, fn {name, _value} -> name == key end) do
      {_name, value} -> value
      nil -> nil
    end
  end
end
