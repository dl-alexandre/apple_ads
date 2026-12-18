defmodule AppleAds.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/dl-alexandre/apple_ads"

  def project do
    [
      app: :apple_ads,
      version: @version,
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description: "Elixir client for the Apple Ads Platform API.",
      package: package(),
      docs: docs(),
      source_url: @source_url
    ]
  end

  def application do
    [
      extra_applications: [:logger, :crypto, :public_key],
      mod: {AppleAds.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:req, ">= 0.6.1 and < 1.0.0"},
      {:jose, ">= 1.11.13 and < 2.0.0"},
      # Keep patched HTTP dependencies in downstream lockfiles too.
      {:mint, "~> 1.12", runtime: false},
      {:hpax, ">= 1.1.1 and < 2.0.0", runtime: false},
      {:bypass, "~> 2.1", only: :test},
      {:jason, "~> 1.4"},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib mix.exs README.md CHANGELOG.md LICENSE .formatter.exs)
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: ["README.md", "CHANGELOG.md", "LICENSE"],
      source_ref: "v#{@version}",
      groups_for_modules: [
        Auth: [AppleAds.Config, AppleAds.Token, AppleAds.TokenCache],
        Requests: [AppleAds.Pagination, AppleAds.Query, AppleAds.ReportRequest],
        HTTP: [AppleAds.Client],
        API: [AppleAds],
        Errors: [AppleAds.Error]
      ]
    ]
  end
end
