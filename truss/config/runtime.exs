import Config

# The base directory the kit writes (contract §2.4): `~/.config/oneiroi`,
# or `ONEIROI_CONFIG_HOME` for tests and unusual setups.
if config_env() != :test do
  config :oneiroi_truss,
    start: true,
    base_dir:
      System.get_env("ONEIROI_CONFIG_HOME") ||
        Path.join([System.user_home!(), ".config", "oneiroi"])
end
