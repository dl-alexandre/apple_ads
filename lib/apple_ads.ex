defmodule AppleAds do
  @moduledoc """
  Elixir client for Apple's current [Apple Ads Platform API](https://developer.apple.com/documentation/apple-ads-platform-api).

  The client signs OAuth client secrets with ES256, exchanges them for Apple ID
  bearer tokens, and exposes organization identity, campaign and ad group
  workflows, offset pagination, and campaign/ad group reporting for App Store
  and Apple Maps.

  ## Configuration

      config :apple_ads,
        client_id: System.get_env("APPLE_ADS_CLIENT_ID"),
        team_id: System.get_env("APPLE_ADS_TEAM_ID"),
        key_id: System.get_env("APPLE_ADS_KEY_ID"),
        private_key_path: System.get_env("APPLE_ADS_PRIVATE_KEY_PATH")

  You can provide `private_key` inline instead of `private_key_path`. Every
  function accepts per-call overrides. The API defaults to
  `https://api.ads.apple.com`; OAuth uses
  `https://appleid.apple.com/auth/oauth2/token`.

  ## Safe request behavior

  Ad-account operations require an explicit ad account ID. Requests are not
  automatically retried or redirected, so writes are not replayed after a
  transport failure and credentials are not forwarded after a redirect.
  Campaign and ad group create, update, and delete calls send live requests
  when invoked; use mocks for tests and previews.

  API responses are returned as their decoded Apple JSON envelopes so callers
  can inspect result and pagination fields without losing endpoint-specific
  data. Failures return `AppleAds.Error`.
  """

  alias AppleAds.{Client, Error, Query, ReportRequest, Token, TokenCache}

  @type opts :: keyword()
  @type api_response :: {:ok, map() | binary()} | {:error, Error.t()}

  @doc "Sign an OAuth client-secret JWT."
  @spec client_secret(opts()) :: {:ok, String.t()} | {:error, Error.t()}
  def client_secret(opts \\ []), do: Token.client_secret(opts)

  @doc "Exchange credentials for an access token. Tokens are cached until near expiry."
  @spec token(opts()) :: {:ok, Token.t()} | {:error, Error.t()}
  def token(opts \\ []) do
    config = AppleAds.Config.load(opts)
    TokenCache.fetch(config)
  end

  @doc "Return the authenticated caller's user and organization IDs (`GET /v1/me`)."
  @spec me(opts()) :: api_response()
  def me(opts \\ []), do: Client.request(:get, "/v1/me", nil, nil, opts)

  @doc "Return accessible ad accounts and roles (`GET /v1/acls`)."
  @spec user_acl(opts()) :: api_response()
  def user_acl(opts \\ []), do: Client.request(:get, "/v1/acls", nil, nil, opts)

  @doc "Retrieve organization details by ID (`GET /v1/orgs/{id}`)."
  @spec get_org(integer() | String.t(), opts()) :: api_response()
  def get_org(org_id, opts \\ []) do
    with {:ok, id} <- path_id(org_id, :org_id) do
      Client.request(:get, "/v1/orgs/#{id}", nil, nil, opts)
    end
  end

  @doc "Retrieve an ad account under its own X-AP-Context."
  @spec get_ad_account(integer() | String.t(), opts()) :: api_response()
  def get_ad_account(ad_account_id, opts \\ []) do
    with {:ok, id} <- account_id(ad_account_id) do
      Client.request(:get, "/v1/ad-accounts/#{id}", nil, id, opts)
    end
  end

  @doc "Query campaigns in an ad account (`POST /v1/campaigns/query`)."
  @spec query_campaigns(integer() | String.t(), Query.t() | map(), opts()) :: api_response()
  def query_campaigns(ad_account_id, query \\ %Query{}, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         {:ok, body} <- Query.normalize(query) do
      Client.request(:post, "/v1/campaigns/query", body, account_id, opts)
    end
  end

  @doc "Fetch every campaign page. Supply the requested page size explicitly."
  @spec all_campaigns(integer() | String.t(), Query.t() | map(), opts()) ::
          {:ok, [map()]} | {:error, Error.t()}
  def all_campaigns(ad_account_id, query, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         {:ok, body} <- Query.normalize(query),
         {:ok, page_size} <- requested_page_size(body) do
      paginated_body =
        body
        |> Map.delete(:pagination)
        |> Map.put("pagination", %{
          "offset" => 0,
          "pageSize" => page_size,
          "fetchTotalCount" => true
        })

      collect_pages(:campaigns, account_id, paginated_body, page_size, 0, [], 0, opts)
    end
  end

  @doc "Retrieve a campaign (`GET /v1/campaigns/{id}`)."
  @spec get_campaign(integer() | String.t(), integer() | String.t(), opts()) :: api_response()
  def get_campaign(ad_account_id, campaign_id, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         {:ok, id} <- path_id(campaign_id, :campaign_id) do
      Client.request(:get, "/v1/campaigns/#{id}", nil, account_id, opts)
    end
  end

  @doc "Create a campaign (`POST /v1/campaigns`)."
  @spec create_campaign(integer() | String.t(), map(), opts()) :: api_response()
  def create_campaign(ad_account_id, attributes, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         :ok <-
           required_fields(attributes, [
             "name",
             "adAccountId",
             "billingEvent",
             "dailyBudget",
             "bidStrategy",
             "targeting",
             "promotedObjectId",
             "promotedObjectType",
             "status"
           ]),
         :ok <- validate_create_status(attributes, :campaign),
         :ok <- account_matches_campaign(account_id, attributes) do
      Client.request(:post, "/v1/campaigns", attributes, account_id, opts)
    end
  end

  @doc "Partially update a campaign (`PUT /v1/campaigns/{id}`)."
  @spec update_campaign(integer() | String.t(), integer() | String.t(), map(), opts()) ::
          api_response()
  def update_campaign(ad_account_id, campaign_id, attributes, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         {:ok, id} <- path_id(campaign_id, :campaign_id),
         :ok <- non_empty_map(attributes, :campaign_update),
         :ok <-
           reject_fields(
             attributes,
             ["adAccountId", "billingEvent", "promotedObjectId", "promotedObjectType"],
             :campaign_update
           ) do
      Client.request(:put, "/v1/campaigns/#{id}", attributes, account_id, opts)
    end
  end

  @doc "Soft-delete a campaign (`DELETE /v1/campaigns/{id}`)."
  @spec delete_campaign(integer() | String.t(), integer() | String.t(), opts()) :: api_response()
  def delete_campaign(ad_account_id, campaign_id, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         {:ok, id} <- path_id(campaign_id, :campaign_id) do
      Client.request(:delete, "/v1/campaigns/#{id}", nil, account_id, opts)
    end
  end

  @doc "Query ad groups in an ad account (`POST /v1/adgroups/query`)."
  @spec query_ad_groups(integer() | String.t(), Query.t() | map(), opts()) :: api_response()
  def query_ad_groups(ad_account_id, query \\ %Query{}, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         {:ok, body} <- Query.normalize(query) do
      Client.request(:post, "/v1/adgroups/query", body, account_id, opts)
    end
  end

  @doc "Fetch every ad group page. Supply the requested page size explicitly."
  @spec all_ad_groups(integer() | String.t(), Query.t() | map(), opts()) ::
          {:ok, [map()]} | {:error, Error.t()}
  def all_ad_groups(ad_account_id, query, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         {:ok, body} <- Query.normalize(query),
         {:ok, page_size} <- requested_page_size(body) do
      paginated_body =
        body
        |> Map.delete(:pagination)
        |> Map.put("pagination", %{
          "offset" => 0,
          "pageSize" => page_size,
          "fetchTotalCount" => true
        })

      collect_pages(:ad_groups, account_id, paginated_body, page_size, 0, [], 0, opts)
    end
  end

  @doc "Retrieve an ad group (`GET /v1/adgroups/{id}`)."
  @spec get_ad_group(integer() | String.t(), integer() | String.t(), opts()) :: api_response()
  def get_ad_group(ad_account_id, ad_group_id, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         {:ok, id} <- path_id(ad_group_id, :ad_group_id) do
      Client.request(:get, "/v1/adgroups/#{id}", nil, account_id, opts)
    end
  end

  @doc "Create an ad group (`POST /v1/adgroups`)."
  @spec create_ad_group(integer() | String.t(), map(), opts()) :: api_response()
  def create_ad_group(ad_account_id, attributes, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         :ok <- required_fields(attributes, ["name", "campaignId", "pricingModel", "status"]),
         :ok <- validate_create_status(attributes, :ad_group) do
      Client.request(:post, "/v1/adgroups", attributes, account_id, opts)
    end
  end

  @doc "Partially update an ad group (`PUT /v1/adgroups/{id}`)."
  @spec update_ad_group(integer() | String.t(), integer() | String.t(), map(), opts()) ::
          api_response()
  def update_ad_group(ad_account_id, ad_group_id, attributes, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         {:ok, id} <- path_id(ad_group_id, :ad_group_id),
         :ok <- non_empty_map(attributes, :ad_group_update),
         :ok <-
           reject_fields(
             attributes,
             ["campaignId", "pricingModel", "adAccountId", "id", "deleted"],
             :ad_group_update
           ) do
      Client.request(:put, "/v1/adgroups/#{id}", attributes, account_id, opts)
    end
  end

  @doc "Soft-delete an ad group (`DELETE /v1/adgroups/{id}`)."
  @spec delete_ad_group(integer() | String.t(), integer() | String.t(), opts()) :: api_response()
  def delete_ad_group(ad_account_id, ad_group_id, opts \\ []) do
    with {:ok, account_id} <- account_id(ad_account_id),
         {:ok, id} <- path_id(ad_group_id, :ad_group_id) do
      Client.request(:delete, "/v1/adgroups/#{id}", nil, account_id, opts)
    end
  end

  @doc "Retrieve campaign report rows for App Store (`:apps`) or Apple Maps (`:business_brands`)."
  @spec campaign_report(
          integer() | String.t(),
          :apps | :business_brands,
          ReportRequest.t() | map(),
          opts()
        ) :: api_response()
  def campaign_report(ad_account_id, product, request, opts \\ []) do
    report(:campaigns, ad_account_id, product, request, opts)
  end

  @doc "Retrieve ad group report rows for App Store or Apple Maps."
  @spec ad_group_report(
          integer() | String.t(),
          :apps | :business_brands,
          ReportRequest.t() | map(),
          opts()
        ) :: api_response()
  def ad_group_report(ad_account_id, product, request, opts \\ []) do
    report(:adgroups, ad_account_id, product, request, opts)
  end

  defp report(level, ad_account_id, product, request, opts) do
    with {:ok, account_id} <- account_id(ad_account_id),
         {:ok, product_path} <- product_path(product),
         {:ok, body} <- ReportRequest.normalize(request),
         :ok <- maybe_require_campaign_filter(level, product, body) do
      Client.request(:post, "/v1/reports/#{product_path}/#{level}/query", body, account_id, opts)
    end
  end

  defp maybe_require_campaign_filter(:adgroups, product, body),
    do: ReportRequest.validate_ad_group_filter(body, product)

  defp maybe_require_campaign_filter(:campaigns, _product, _body), do: :ok

  defp product_path(:apps), do: {:ok, "apps"}
  defp product_path(:business_brands), do: {:ok, "business-brands"}

  defp product_path(_),
    do: {:error, Error.local(:invalid_product, "product must be :apps or :business_brands")}

  defp collect_pages(_level, _account_id, _body, _page_size, _offset, _acc, 1_000, _opts),
    do:
      {:error,
       Error.local(
         :pagination_limit_reached,
         "pagination stopped after 1000 pages; increase the requested page size"
       )}

  defp collect_pages(level, account_id, body, page_size, offset, acc, pages, opts) do
    path = if level == :campaigns, do: "/v1/campaigns/query", else: "/v1/adgroups/query"
    request = put_query_offset(body, offset, page_size)

    with {:ok, response} <- Client.request(:post, path, request, account_id, opts),
         {:ok, items, total_count} <- query_page(response) do
      next_acc = Enum.reverse(items, acc)
      next_offset = offset + length(items)

      cond do
        items == [] ->
          {:ok, Enum.reverse(next_acc)}

        is_integer(total_count) and next_offset >= total_count ->
          {:ok, Enum.reverse(next_acc)}

        is_nil(total_count) and length(items) < page_size ->
          {:ok, Enum.reverse(next_acc)}

        true ->
          collect_pages(
            level,
            account_id,
            body,
            page_size,
            next_offset,
            next_acc,
            pages + 1,
            opts
          )
      end
    end
  end

  defp query_page(%{"result" => items} = response) when is_list(items),
    do: page_total(items, response["pagination"])

  defp query_page(%{result: items} = response) when is_list(items),
    do: page_total(items, response[:pagination])

  defp query_page(_response),
    do: {:error, Error.local(:invalid_api_response, "query response must contain a result array")}

  defp page_total(items, nil), do: {:ok, items, nil}

  defp page_total(items, pagination) when is_map(pagination) do
    case Map.get(pagination, "totalCount", pagination[:total_count]) do
      nil -> {:ok, items, nil}
      count when is_integer(count) and count >= 0 -> {:ok, items, count}
      _ -> invalid_page()
    end
  end

  defp page_total(_, _), do: invalid_page()

  defp invalid_page,
    do: {:error, Error.local(:invalid_api_response, "invalid pagination metadata")}

  defp put_query_offset(body, offset, page_size) do
    pagination =
      body
      |> Map.get("pagination", %{})
      |> Map.put("offset", offset)
      |> Map.put("pageSize", page_size)
      |> Map.put("fetchTotalCount", true)

    Map.put(body, "pagination", pagination)
  end

  defp requested_page_size(body) do
    with pagination when is_map(pagination) <- get_field(body, "pagination"),
         size when is_integer(size) and size > 0 <- get_field(pagination, "pageSize") do
      {:ok, size}
    else
      _ ->
        {:error,
         Error.local(
           :invalid_pagination,
           "all-page helpers require pagination.pageSize as a positive integer"
         )}
    end
  end

  defp account_id(value) when is_integer(value) and value > 0, do: {:ok, Integer.to_string(value)}
  defp account_id(value) when is_binary(value), do: validate_id_string(value, :ad_account_id)

  defp account_id(_),
    do:
      {:error,
       Error.local(:invalid_id, "ad_account_id must be a positive integer or digit string")}

  defp path_id(value, _field) when is_integer(value) and value > 0,
    do: {:ok, Integer.to_string(value)}

  defp path_id(value, field) when is_binary(value), do: validate_id_string(value, field)

  defp path_id(_value, field),
    do: {:error, Error.local(:invalid_id, "#{field} must be a positive integer or digit string")}

  defp validate_id_string(value, field) do
    if Regex.match?(~r/\A[1-9][0-9]*\z/, value),
      do: {:ok, value},
      else: {:error, Error.local(:invalid_id, "#{field} must contain only a positive numeric ID")}
  end

  defp required_fields(attributes, fields) when is_map(attributes) do
    missing = Enum.reject(fields, &has_field?(attributes, &1))

    if missing == [] do
      :ok
    else
      {:error,
       Error.local(
         :missing_required_field,
         "request is missing required field(s): #{Enum.join(missing, ", ")}"
       )}
    end
  end

  defp required_fields(_attributes, _fields),
    do: {:error, Error.local(:invalid_request, "request attributes must be a map")}

  defp validate_create_status(attributes, entity) do
    case get_field(attributes, "status") do
      status when status in ["PAUSED", "ENABLED"] ->
        :ok

      _ ->
        {:error,
         Error.local(
           :invalid_status,
           "#{entity} status must be explicitly set to \"PAUSED\" or \"ENABLED\""
         )}
    end
  end

  defp account_matches_campaign(account_id, attributes) do
    case get_field(attributes, "adAccountId") do
      value when is_integer(value) ->
        if Integer.to_string(value) == account_id,
          do: :ok,
          else:
            {:error,
             Error.local(
               :account_mismatch,
               "campaign adAccountId must match the scoped ad account ID"
             )}

      value when is_binary(value) ->
        if value == account_id,
          do: :ok,
          else:
            {:error,
             Error.local(
               :account_mismatch,
               "campaign adAccountId must match the scoped ad account ID"
             )}

      _ ->
        {:error,
         Error.local(:invalid_request, "campaign adAccountId must be a positive numeric ID")}
    end
  end

  defp non_empty_map(attributes, _operation) when is_map(attributes) and map_size(attributes) > 0,
    do: :ok

  defp non_empty_map(_attributes, operation),
    do: {:error, Error.local(:invalid_request, "#{operation} attributes must be a non-empty map")}

  defp reject_fields(attributes, fields, operation) do
    rejected = Enum.filter(fields, &has_field?(attributes, &1))

    if rejected == [] do
      :ok
    else
      {:error,
       Error.local(
         :immutable_fields,
         "#{operation} cannot change immutable field(s): #{Enum.join(rejected, ", ")}"
       )}
    end
  end

  defp has_field?(map, field),
    do: Map.has_key?(map, field) or Map.has_key?(map, String.to_atom(field))

  defp get_field(map, field), do: Map.get(map, field, Map.get(map, String.to_atom(field)))
end
