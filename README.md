# AppleAds

Standalone Elixir client for the current [Apple Ads Platform API](https://developer.apple.com/documentation/apple-ads-platform-api). It covers OAuth, organization and ad-account discovery, campaign and ad group workflows, offset pagination, and campaign/ad group reports for App Store and Apple Maps.

Apple's [API changelog](https://developer.apple.com/documentation/apple-ads-platform-api/changelog-apple-ads-platform-api) identifies **API 1.1** as current. The Platform API supersedes the deprecated Campaign Management API, which Apple says will be sunset on January 26, 2027. This client uses only the Platform API host and `/v1` routes.

## Installation

Add `apple_ads` to your dependencies:

```elixir
def deps do
  [
    {:apple_ads, "~> 0.1.0"}
  ]
end
```

Requires Elixir `~> 1.19`.

## OAuth setup

Apple Ads API users need an account administrator to grant an API role and upload an elliptic-curve public key. Keep the corresponding private key in a secret store or a protected file. The client signs the OAuth client-secret JWT with ES256, exchanges it at Apple ID, and caches the returned one-hour bearer token until it is close to expiry.

```elixir
config :apple_ads,
  client_id: System.get_env("APPLE_ADS_CLIENT_ID"),
  team_id: System.get_env("APPLE_ADS_TEAM_ID"),
  key_id: System.get_env("APPLE_ADS_KEY_ID"),
  private_key_path: System.get_env("APPLE_ADS_PRIVATE_KEY_PATH")
```

You can pass `private_key: pem_contents` instead of `private_key_path`. The client secret expiry defaults to 30 days and must be less than Apple's 180-day maximum. The API and token URLs default to `https://api.ads.apple.com` and `https://appleid.apple.com/auth/oauth2/token`.

Every public function accepts per-call overrides for `client_id`, `team_id`, `key_id`, `private_key`, `private_key_path`, `client_secret_ttl_seconds`, `base_url`, `token_url`, and `req_options`.

For local tests, override both URLs with endpoints on the same loopback server. Production requests use the Apple endpoints above. Supported `req_options` include `:receive_timeout` and `:pool_timeout` in milliseconds, a test `:plug`, and explicit `retry: false` and `redirect: false`. A 401 clears the rejected token for the next call. The client never replays the operation automatically.

## Identify your organization and accounts

The API exposes authenticated user details and accessible accounts; organization details are retrieved by ID. It does not expose a list-organizations endpoint.

```elixir
{:ok, %{"result" => %{"userId" => user_id, "orgId" => org_id}}} = AppleAds.me()
{:ok, %{"result" => %{"acls" => accounts}}} = AppleAds.user_acl()
{:ok, %{"result" => organization}} = AppleAds.get_org(org_id)
{:ok, %{"result" => account}} = AppleAds.get_ad_account(123_456_789)
```

The account IDs in the ACL response are used to scope campaign, ad group, and report calls. Every scoped operation requires the account ID explicitly and sends the documented `X-AP-Context: adAccountId=<id>` header.

## Query and paginate campaigns

`AppleAds.Query` and `AppleAds.Pagination` keep the query request shape explicit. A normal query returns Apple's response envelope, including its `pagination` metadata:

```elixir
{:ok, query} =
  AppleAds.Query.new(
    filters: [%{"field" => "status", "operator" => "EQUALS", "value" => "ENABLED"}],
    sorting: [%{"field" => "name", "order" => "ASC"}],
    pagination: %AppleAds.Pagination{
      offset: 0,
      page_size: 50,
      fetch_total_count: true
    }
  )

{:ok, page} = AppleAds.query_campaigns(123_456_789, query)
```

To collect every campaign or ad group page, provide the page size you want the client to request. The helper asks Apple for `totalCount`, advances the zero-based offset, stops at the end of the result set, and has a 1,000-page safety limit.

```elixir
{:ok, campaigns} = AppleAds.all_campaigns(123_456_789, query)
```

## Campaign and ad group workflows

The client implements documented query, get, create, partial-update, and soft-delete routes. Create requests use the API's camel-case field names. The ad account in a campaign create request must match the account used for `X-AP-Context`.

```elixir
campaign = %{
  "name" => "Spring App Store campaign",
  "adAccountId" => 123_456_789,
  "billingEvent" => "TAPS",
  "promotedObjectType" => "APPSTORE_APP",
  "promotedObjectId" => "987654321",
  "dailyBudget" => %{"value" => %{"amount" => "100.00", "currency" => "USD"}},
  "targeting" => %{
    "countryOrRegion" => %{"include" => ["US"]},
    "supplyPlacement" => %{"include" => ["APPSTORE_SEARCH_RESULTS"]}
  },
  "bidStrategy" => %{"bidStrategyType" => "MANUAL_CPT", "bidStrategyGoal" => "TAP"},
  "status" => "PAUSED"
}

{:ok, created} = AppleAds.create_campaign(123_456_789, campaign)
{:ok, paused} = AppleAds.update_campaign(123_456_789, 444_555_666, %{"status" => "PAUSED"})
```

`create_campaign/3` and `create_ad_group/3` require an explicit `status` of `"PAUSED"` or `"ENABLED"`; this avoids leaving the initial serving state to an API default. `create_ad_group/3` also requires `name`, `campaignId`, and `pricingModel`; the campaign must already exist. Updates are partial. Apple replaces an array field's full value when that field is included, so read the current value before changing part of an array. Campaign and ad group deletion are soft deletes.

Create, update, and delete calls send live API requests when called. The client does not automatically retry requests or follow redirects, which avoids replaying writes or forwarding credentials after an uncertain response. Examples above use `PAUSED` as an initial serving status; the client does not silently change the status supplied by the caller.

## Campaign and ad group reports

Reports use Apple's shared `timeRange`, `filters`, `sorting`, `pagination`, `fields`, `groupBy`, and `options` body. App Store ad group reports require a `campaignId` filter; Apple Maps ad group reports accept a `campaignId` or `adGroupId` filter. `page_size` for reports may be up to 5,000; Apple's documented default is 100.

```elixir
{:ok, request} =
  AppleAds.ReportRequest.new(
    time_range: %{
      "start" => "2026-11-01",
      "end" => "2026-11-30",
      "timeZone" => "ORTZ",
      "granularity" => "DAILY"
    },
    filters: [%{"field" => "campaignId", "operator" => "EQUALS", "value" => "444555666"}],
    group_by: ["deviceClass"],
    pagination: %AppleAds.Pagination{offset: 0, page_size: 100}
  )

{:ok, report} = AppleAds.ad_group_report(123_456_789, :apps, request)
```

Use `:apps` for App Store campaigns and `:business_brands` for Apple Maps campaigns:

```elixir
AppleAds.campaign_report(123_456_789, :business_brands, report_request)
```

The request constructor validates date format/order, supported timezone and granularity values, and pagination bounds. Apple validates endpoint-specific filters, fields, grouping dimensions, and date-window limits and returns its detailed error response.

## Errors

Calls return `{:ok, decoded_response}` or `{:error, %AppleAds.Error{}}`. HTTP errors preserve Apple's status, code, message, and sanitized response body. Local errors identify invalid IDs, missing required create fields, immutable update fields, malformed report requests, missing configuration, and OAuth failures. Client secrets, private keys, bearer tokens, and authorization headers are redacted from error bodies and omitted from Inspect output.

## Scope

This first release implements organization identity and lookup (`/v1/me`, `/v1/acls`, `/v1/orgs/{id}`), campaign and ad group CRUD/query, their App Store and Apple Maps reports, and common offset pagination. It does not yet cover ad creatives, keywords, budget orders, or the API 1.1 low-volume search-term insight endpoint.

## Development

```bash
mix deps.get
mix hex.audit
mix format --check-formatted
mix compile --warnings-as-errors
mix test
mix credo --strict
mix docs
mix hex.build
```

Tests use Bypass for both OAuth and API requests; they do not contact Apple's servers.

## License

MIT
