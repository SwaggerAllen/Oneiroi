defmodule Oneiroi.TrussDaemon.ConfigTest do
  use ExUnit.Case, async: true

  alias Oneiroi.TrussDaemon.{Config, Paths}
  alias Oneiroi.TrussDaemon.Test.Fixture

  test "reads the config and the token" do
    base = Fixture.base()
    assert {:ok, config} = Config.load(base)
    assert config.token == "secret-token"
    assert config.url.host == "oneiroi.example"
    assert config.daemon_id == Fixture.daemon_id()
    assert config.coders == [%{slug: "lily", resident: "r1", runtime: "codex"}]
    assert Config.coder?(config, "lily", "codex")
    refute Config.coder?(config, "lily", "claude-code")
  end

  test "refuses a token that is not 0600" do
    base = Fixture.base()
    File.chmod!(Paths.token_file(base), 0o644)
    assert {:error, reason} = Config.load(base)
    assert reason =~ "the truss token"
    assert reason =~ "0644"
  end

  test "refuses a truss directory that is not 0700" do
    base = Fixture.base()
    File.chmod!(Paths.truss_dir(base), 0o755)
    assert {:error, reason} = Config.load(base)
    assert reason =~ "the truss directory"
  end

  test "refuses a config that is not the kit's" do
    base = Fixture.base()

    File.write!(
      Paths.config_file(base),
      ~s({"url":"ftp://x","daemon_id":"x","machine":"m","coders":[]})
    )

    assert {:error, reason} = Config.load(base)
    assert reason =~ "url"
  end

  test "the base directory follows ONEIROI_CONFIG_HOME" do
    assert String.ends_with?(Config.default_base(), ".config/oneiroi") or
             Config.default_base() == System.get_env("ONEIROI_CONFIG_HOME")
  end
end
