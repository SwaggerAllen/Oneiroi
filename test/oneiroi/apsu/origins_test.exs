defmodule Oneiroi.Apsu.OriginsTest do
  @moduledoc """
  apsu#60: the endpoint's primary origin and the named few it accepts
  beside it. Each value is read at boot into an exact `https` origin or
  refused, naming the entry's place; matching is exact on the whole
  origin; and with both settings unset the accepted set is the
  endpoint's own URL alone, as it was before either existed.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Apsu
  alias Oneiroi.Apsu.Origins
  alias Oneiroi.Config

  describe "the boot reading" do
    test "an exact https origin, the host in lower case and :443 the same as no port" do
      assert {:ok, "https://oneiroi.ai"} = Origins.cast_primary("https://oneiroi.ai")
      assert {:ok, "https://oneiroi.ai"} = Origins.cast_primary("https://oneiroi.ai:443")
      assert {:ok, "https://oneiroi.ai"} = Origins.cast_primary("https://OneIroi.AI")
      # A lone trailing slash is how a value gets pasted; it is the origin.
      assert {:ok, "https://oneiroi.ai"} = Origins.cast_primary("https://oneiroi.ai/")
      # Another port is another origin, and kept.
      assert {:ok, "https://oneiroi.ai:8443"} = Origins.cast_primary("https://oneiroi.ai:8443")

      assert {:ok, ["https://oneiroi.ai", "https://oneiroi.onrender.com"]} =
               Origins.cast_also("https://oneiroi.ai, https://oneiroi.onrender.com:443/")
    end

    test "unset, or set to nothing, is no override and no list" do
      assert {:ok, nil} = Origins.cast_primary("")
      assert {:ok, nil} = Origins.cast_primary("  ")
      assert {:ok, []} = Origins.cast_also("")
      assert Config.fetch!(:apsu, :primary_url) == nil
      assert Config.fetch!(:apsu, :also_accept_origins) == nil
    end

    test "anything but an exact https origin is refused, saying what is wrong and never the value" do
      for {bad, why} <- [
            {"https://user:hunter2@oneiroi.test", "carries credentials"},
            {"https://oneiroi.ai/client", "has a path"},
            {"https://oneiroi.ai?x=1", "has a query"},
            {"https://oneiroi.ai#top", "has a fragment"},
            {"https://*.oneiroi.ai", "is a wildcard"},
            {"*", "is a wildcard"},
            {"http://oneiroi.ai", "is not https"},
            {"oneiroi.ai", "is not https"},
            {"https://", "is not an origin"},
            {"https://oneiroi.ai:0", "is not an origin"},
            {"https://one iroi.ai", "is not an origin"},
            {"https://" <> String.duplicate("a", 250) <> ".ai", "is longer than 256 characters"}
          ] do
        assert {:error, reason} = Origins.cast_primary(bad), bad
        assert reason =~ why, "#{bad}: #{reason}"
        refute reason =~ "hunter2"

        assert {:error, listed} = Origins.cast_also("https://oneiroi.onrender.com," <> bad), bad
        assert listed =~ "entry 2 " <> why, "#{bad}: #{listed}"
      end
    end

    test "a blank entry, a duplicate and one past the count are refused, naming the place" do
      assert {:error, "entry 2 is blank"} = Origins.cast_also("https://a.test,,https://b.test")
      assert {:error, "entry 2 is blank"} = Origins.cast_also("https://a.test,")

      assert {:error, "entry 3 repeats entry 1"} =
               Origins.cast_also("https://a.test,https://b.test,https://A.test:443")

      eight = Enum.map_join(1..8, ",", &"https://h#{&1}.test")
      assert {:ok, listed} = Origins.cast_also(eight)
      assert length(listed) == Origins.max_entries()

      assert {:error, "holds 9 entries, at most 8"} =
               Origins.cast_also(eight <> ",https://h9.test")

      # The length cap counts each entry, at the cap and one past it.
      label = String.duplicate("a", 60)
      at_cap = "https://" <> String.duplicate(label <> ".", 4) <> "test"
      assert String.length(at_cap) == Origins.max_length()
      assert {:ok, [_]} = Origins.cast_also(at_cap)

      assert {:error, "entry 1 is longer than 256 characters"} =
               Origins.cast_also("https://a" <> String.duplicate(label <> ".", 4) <> "test")
    end

    test "the boot refuses a list repeating the primary, naming the setting and the entry" do
      configure(%{
        {:apsu, :also_accept_origins} => ["https://oneiroi.ai", "https://oneiroi.test"]
      })

      error = assert_raise Config.LoadError, fn -> Apsu.endpoint_url!() end
      assert error.message =~ "APSU_ALSO_ACCEPT_ORIGINS"
      assert error.message =~ "entry 2 repeats the primary origin"

      configure(%{
        {:apsu, :primary_url} => "https://oneiroi.ai",
        {:apsu, :also_accept_origins} => ["https://oneiroi.ai"]
      })

      assert_raise Config.LoadError, ~r/entry 1 repeats the primary origin/, fn ->
        Apsu.endpoint_url!()
      end
    end
  end

  describe "the accepted set" do
    test "with both settings unset it is the endpoint's own URL alone, as before them" do
      assert Apsu.primary_origin() == OneiroiWeb.Endpoint.url()
      assert Apsu.accepted_origins() == [OneiroiWeb.Endpoint.url()]
      assert Apsu.accepted_origins() == ["https://oneiroi.test"]

      assert Apsu.endpoint_url!() == [scheme: "https", host: "oneiroi.test", port: 443]
    end

    test "the override is the primary, and the endpoint's url: is read from it" do
      configure(%{
        {:apsu, :primary_url} => "https://oneiroi.ai",
        {:apsu, :also_accept_origins} => ["https://oneiroi.test"]
      })

      assert Apsu.primary_origin() == "https://oneiroi.ai"
      assert Apsu.accepted_origins() == ["https://oneiroi.ai", "https://oneiroi.test"]
      assert Apsu.endpoint_url!() == [scheme: "https", host: "oneiroi.ai", port: 443]
    end

    test "matching is exact on the whole origin: no prefix, suffix, subdomain, scheme or port slack" do
      configure(%{{:apsu, :also_accept_origins} => ["https://oneiroi.ai"]})

      assert Apsu.accepted_origin?("https://oneiroi.test")
      assert Apsu.accepted_origin?("https://oneiroi.ai")

      for foreign <- [
            "https://oneiroi.ai.evil.test",
            "https://evil-oneiroi.ai",
            "https://www.oneiroi.ai",
            "http://oneiroi.ai",
            "https://oneiroi.ai:8443",
            "https://oneiroi.ai/",
            "null",
            ""
          ],
          do: refute(Apsu.accepted_origin?(foreign), foreign)

      refute Apsu.accepted_origin?(nil)
    end

    test "the socket's check compares scheme, host and port of the URI it parsed" do
      configure(%{{:apsu, :also_accept_origins} => ["https://oneiroi.ai"]})

      assert Apsu.accepted_origin?(URI.parse("https://oneiroi.ai"))
      assert Apsu.accepted_origin?(URI.parse("https://oneiroi.test:443"))
      refute Apsu.accepted_origin?(URI.parse("http://oneiroi.ai"))
      refute Apsu.accepted_origin?(URI.parse("https://oneiroi.ai:444"))
      refute Apsu.accepted_origin?(URI.parse("https://www.oneiroi.ai"))
      refute Apsu.accepted_origin?(URI.parse("https://oneiroi.ai.evil.test"))
    end
  end
end
