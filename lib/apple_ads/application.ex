defmodule AppleAds.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    Supervisor.start_link([AppleAds.TokenCache],
      strategy: :one_for_one,
      name: AppleAds.Supervisor
    )
  end
end
