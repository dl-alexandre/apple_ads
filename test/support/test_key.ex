defmodule AppleAds.TestKey do
  @moduledoc false

  def generate_private_key do
    JOSE.JWK.generate_key({:ec, "P-256"})
    |> JOSE.JWK.to_pem()
    |> elem(1)
  end
end
