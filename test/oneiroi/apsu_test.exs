defmodule Oneiroi.ApsuTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu
  alias Oneiroi.Component.Composer

  test "Lifeline rescues orphaned jobs after the declared bound, which outlasts the longest regression run" do
    minutes = Oneiroi.Config.fetch!(:apsu, :lifeline_rescue_after_minutes)
    plugins = Keyword.fetch!(Apsu.oban_config(), :plugins)

    assert {Oban.Lifeline, [rescue_after: {^minutes, :minutes}]} =
             List.keyfind(plugins, Oban.Lifeline, 0)

    # Time alone decides a rescue, so a live job older than the bound is
    # taken for orphaned and runs twice: the bound must exceed the
    # longest run the regression bounds allow at the request timeout.
    longest_ms =
      Oneiroi.Config.fetch!(:eunomia, :run_models_max) *
        Oneiroi.Config.fetch!(:eunomia, :run_tests_max) *
        Oneiroi.Config.fetch!(:nisaba, :request_timeout_ms)

    assert minutes * 60_000 > longest_ms
  end

  test "the roster validates and the platform is on it" do
    assert Composer.validate!(Oneiroi.Boot.components()) == :ok
    assert Apsu in Oneiroi.Boot.components()
  end

  test "the secret's cast holds the cookie store's floor and names no value" do
    assert {:ok, given} = Apsu.cast_secret_key_base(String.duplicate("x", 64))
    assert given == String.duplicate("x", 64)
    assert {:error, reason} = Apsu.cast_secret_key_base("short")
    assert reason =~ "at least 64 bytes"
    refute reason =~ "short"
  end

  test "the public URL casts to the endpoint's url: options and refuses anything but an origin" do
    assert {:ok, [scheme: "https", host: "oneiroi.onrender.com", port: 443]} =
             Apsu.cast_public_url("https://oneiroi.onrender.com")

    assert {:ok, [scheme: "http", host: "localhost", port: 4000]} =
             Apsu.cast_public_url("http://localhost:4000")

    # A trailing slash is how a value gets pasted; a path is a mistake.
    assert {:ok, [scheme: "https", host: "oneiroi.test", port: 443]} =
             Apsu.cast_public_url("https://oneiroi.test/")

    # The new host reads as RENDER_EXTERNAL_URL would carry it on a
    # service answering there (apsu#72's override reads it strictly,
    # `Oneiroi.Apsu.OriginsTest`).
    assert {:ok, [scheme: "https", host: "oneiroi.ai", port: 443]} =
             Apsu.cast_public_url("https://oneiroi.ai")

    for bad <- [
          "oneiroi.onrender.com",
          "https://oneiroi.test/v1",
          "https://",
          "ftp://x",
          "https://x?y"
        ] do
      assert {:error, reason} = Apsu.cast_public_url(bad)
      assert reason =~ "is not an origin"
    end
  end

  test "the public URL refuses credentials by its own check, naming no part of them" do
    for bad <- [
          "https://lily:hunter2-secret@oneiroi.test",
          "https://lily@oneiroi.test",
          "https://:hunter2-secret@oneiroi.test",
          # URI.parse/1 reads a bare @ as no userinfo; it is still no origin.
          "https://@oneiroi.test"
        ] do
      assert {:error, reason} = Apsu.cast_public_url(bad)
      assert reason =~ "is not an origin"
      assert reason =~ "credentials"
      refute reason =~ "lily"
      refute reason =~ "hunter2-secret"
    end
  end

  test "Render's generated value, base64 of 32 bytes, derives a stable 64-byte secret" do
    # What `generateValue: true` produces (render.yaml): 44 characters,
    # short of Plug's floor in length and not in entropy.
    generated = Base.encode64(:crypto.strong_rand_bytes(32))
    assert byte_size(generated) == 44
    assert {:ok, derived} = Apsu.cast_secret_key_base(generated)
    assert byte_size(derived) >= 64
    assert {:ok, ^derived} = Apsu.cast_secret_key_base(generated)
    refute derived =~ generated

    # Base64 of fewer than 32 bytes is still refused.
    assert {:error, _} = Apsu.cast_secret_key_base(Base.encode64(:crypto.strong_rand_bytes(16)))
  end

  test "a server's name is a domain with a dot; a refusal says so and names what is missing" do
    for good <- ["strutco.io", "oneiroi.strutco.io", "oneiroi.onrender.com", "a-1.b2"] do
      assert {:ok, ^good} = Apsu.cast_server_name(good)
    end

    for bad <- [
          "oneiroi",
          "my-house",
          "https://oneiroi.onrender.com",
          "oneiroi.onrender.com/",
          "oneiroi.onrender.com:443",
          "Oneiroi.onrender.com",
          ".strutco.io",
          "strutco.io.",
          "strutco..io",
          "oneiroi_prod.strutco.io",
          "strutco.io\n",
          " strutco.io"
        ] do
      assert {:error, reason} = Apsu.cast_server_name(bad)
      assert reason =~ "domain"
      assert reason =~ "at least one dot"
      assert reason =~ "oneiroi.example.com"
    end
  end
end
