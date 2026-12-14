defmodule Oneiroi.TrussDaemon.MixProject do
  use Mix.Project

  # The release's version. A release build gives `TRUSS_BUILD`, a hash of
  # the daemon's sources (scripts/release.sh), as its build metadata, so
  # the binaries' path and the daemon's reported version change exactly
  # when its sources do (truss#3).
  @version "0.1.0"

  # The truss daemon (systems/truss.md #3 to #6): one process on the
  # witness's machine that holds a websocket to the platform, wakes a
  # resident's primary coder by typing one fixed line, and relays its
  # coders' permission prompts. Its own mix project, Apache-2.0, because
  # it is conveyed to the witness's machine as a release with ERTS
  # bundled; it shares only the contract library and Daedalus (the
  # audit) with the core.
  def project do
    [
      app: :oneiroi_truss,
      version: version(),
      # Floor, not pin: the pin is .tool-versions and CI enforces it.
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      package: package(),
      licensing: licensing(),
      releases: releases()
    ]
  end

  defp version do
    case System.get_env("TRUSS_BUILD") do
      build when is_binary(build) and build != "" -> @version <> "+" <> build
      _none -> @version
    end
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
    [
      mod: {Oneiroi.TrussDaemon.Application, []},
      extra_applications: [:logger, :crypto, :ssl, :public_key, :inets]
    ]
  end

  # One self-contained binary per target, cross-built from Linux by
  # Burrito in a stage of the app's own Dockerfile (truss#3): darwin-arm64,
  # darwin-x86_64, linux-x86_64 (WSL2) and linux-arm64, ERTS bundled so
  # the witness's machine needs no Erlang or Elixir. The Linux targets
  # carry a musl-built ERTS and Burrito's own musl runtime, so they need
  # no particular glibc. The same build writes each binary's SHA-256 into
  # the releases.json the app serves beside them
  # (`truss/scripts/release-manifest.sh`).
  defp releases do
    [
      oneiroi_truss: [
        include_erts: true,
        include_executables_for: [:unix],
        applications: [oneiroi_truss: :permanent],
        steps: [:assemble, &Burrito.wrap/1],
        burrito: [
          targets: [
            "darwin-arm64": [os: :darwin, cpu: :aarch64],
            "darwin-x86_64": [os: :darwin, cpu: :x86_64],
            "linux-x86_64": [os: :linux, cpu: :x86_64],
            "linux-arm64": [os: :linux, cpu: :aarch64]
          ]
        ]
      ]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp deps do
    [
      {:oneiroi_truss_contract, path: "../components/truss_contract"},
      # The audit only (`mix oneiroi.audit`); nothing of it runs in the release.
      {:oneiroi_daedalus, path: "../components/daedalus", runtime: false},
      {:mint_web_socket, "~> 1.0"},
      {:castore, "~> 1.0"},
      # The release's wrapper (truss#3): cross-builds every target's binary.
      {:burrito, "~> 1.6", runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      # A real localhost websocket for the link's round-trip test.
      {:bandit, "~> 1.5", only: :test},
      {:websock_adapter, "~> 0.5", only: :test}
    ]
  end
end
