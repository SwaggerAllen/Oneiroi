import Config

# The daemon starts its processes only where runtime.exs says so (a
# release, `mix run`); under `mix test` a test starts what it needs.
config :oneiroi_truss, start: false

if config_env() == :test do
  config :logger, level: :warning
end
