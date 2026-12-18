defmodule AppleAds.TokenTest do
  use ExUnit.Case, async: true

  alias AppleAds.{Error, Token}

  test "client secret uses Apple's ES256 JWT claims and key id" do
    private_key = AppleAds.TestKey.generate_private_key()

    assert {:ok, secret} =
             Token.client_secret(
               client_id: "SEARCHADS.client",
               team_id: "SEARCHADS.team",
               key_id: "key-123",
               private_key: private_key,
               client_secret_ttl_seconds: 3600
             )

    [header_part, claims_part, signature] = String.split(secret, ".")
    {:ok, header_json} = Base.url_decode64(header_part, padding: false)
    {:ok, claims_json} = Base.url_decode64(claims_part, padding: false)
    header = Jason.decode!(header_json)
    claims = Jason.decode!(claims_json)

    assert header["alg"] == "ES256"
    assert header["kid"] == "key-123"
    assert claims["iss"] == "SEARCHADS.team"
    assert claims["sub"] == "SEARCHADS.client"
    assert claims["aud"] == "https://appleid.apple.com"
    assert claims["exp"] - claims["iat"] == 3600
    assert byte_size(signature) > 20
  end

  test "requires OAuth credentials and a PEM key" do
    assert {:error, %Error{code: :missing_config, message: "set :client_id"}} =
             Token.client_secret()
  end

  test "rejects client-secret lifetimes at or above Apple's 180-day limit" do
    assert {:error, %Error{code: :invalid_config}} =
             Token.client_secret(
               client_id: "client",
               team_id: "team",
               key_id: "key",
               private_key: AppleAds.TestKey.generate_private_key(),
               client_secret_ttl_seconds: 180 * 24 * 60 * 60
             )
  end

  test "does not expose the bearer token in Inspect output" do
    token = %Token{
      value: "secret-token",
      token_type: "Bearer",
      scope: "searchadsorg",
      expires_at: 1
    }

    refute inspect(token) =~ "secret-token"
  end
end
