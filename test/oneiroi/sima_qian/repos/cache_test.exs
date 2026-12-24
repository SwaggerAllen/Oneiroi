defmodule Oneiroi.SimaQian.Repos.CacheTest do
  @moduledoc """
  The blob cache's two bounds (sima-qian#90): by entries and by the bytes
  it holds. Bounded by entries alone it held whole transcripts, and the
  instance ran out of memory (2026-12-13).
  """
  # The cache is one node-wide table: clearing it and filling it to its
  # bound would race every other test that reads a repository.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.SimaQian.Repos.Cache

  setup do
    Cache.clear()
    on_exit(&Cache.clear/0)
    :ok
  end

  test "past its byte bound it sheds entries until it is under, never all of them" do
    configure(%{{:sima_qian, :blob_cache_bytes} => 16_000})

    for n <- 1..40, do: Cache.put("sha#{n}", :binary.copy("x", 900))

    assert Cache.held() <= 16_000
    assert Cache.held() > 0
    assert Cache.get("sha40") == :binary.copy("x", 900)
  end

  test "an entry larger than a sixteenth of the byte bound is never kept" do
    configure(%{{:sima_qian, :blob_cache_bytes} => 16_000})

    Cache.put("big", :binary.copy("x", 1_001))
    Cache.put("small", :binary.copy("x", 1_000))

    assert Cache.get("big") == nil
    assert Cache.get("small") == :binary.copy("x", 1_000)
    assert Cache.held() == 1_000
  end

  # sima-qian#98: every head tree a busy repository had was kept, a
  # whole repository's paths each, until the bound shed them.
  test "a repository's new head tree lets its last head's go, and counts it gone" do
    slot = {:head_tree, :inst, "org", "repo"}
    Cache.put_current(slot, {:tree, :inst, "org", "repo", "a"}, :binary.copy("x", 500))
    Cache.put_current(slot, {:tree, :inst, "org", "repo", "a"}, :binary.copy("x", 500))

    Cache.put_current(
      {:head_tree, :inst, "org", "other"},
      {:tree, :inst, "org", "other", "a"},
      "abc"
    )

    assert Cache.held() == 503

    Cache.put_current(slot, {:tree, :inst, "org", "repo", "b"}, :binary.copy("y", 400))

    assert Cache.get({:tree, :inst, "org", "repo", "a"}) == nil
    assert Cache.get({:tree, :inst, "org", "repo", "b"}) == :binary.copy("y", 400)
    assert Cache.get({:tree, :inst, "org", "other", "a"}) == "abc"
    assert Cache.held() == 403
  end

  test "a sha kept twice is counted once" do
    Cache.put("same", "abc")
    Cache.put("same", "abc")

    assert Cache.held() == 3
  end
end
