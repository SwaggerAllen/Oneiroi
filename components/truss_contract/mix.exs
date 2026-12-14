defmodule Oneiroi.TrussContract.MixProject do
  use Mix.Project

  # The truss socket's contract (systems/truss.md #3, #4): the closed
  # schema of every message between the platform and the daemon, and
  # between the daemon and the kit's hooks, with its validation. One
  # source both ends parse, so neither acts on a frame the other did not
  # mean. Its own mix project, Apache-2.0, because the daemon that
  # depends on it is conveyed to the witness's machine; pure, with no
  # dependency on the core, and JSON by Elixir's built-in `JSON`.
  def project do
    [
      app: :oneiroi_truss_contract,
      version: "0.1.0",
      # Floor, not pin: the pin is .tool-versions and CI enforces it.
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      package: package(),
      licensing: licensing()
    ]
  end

  # `licenses:` arms `mix oneiroi.audit`'s license check (LICENSING.md).
  defp package do
    [licenses: ["Apache-2.0"]]
  end

  # The sdk's allow list: no terms on the linking application, so no
  # copyleft anywhere in the closure.
  defp licensing do
    [allow: ~w(Apache-2.0 MIT BSD-2-Clause BSD-3-Clause ISC)]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp deps do
    [
      # The audit only (`mix oneiroi.audit`); nothing of it runs with the contract.
      {:oneiroi_daedalus, path: "../daedalus", runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false}
    ]
  end
end
