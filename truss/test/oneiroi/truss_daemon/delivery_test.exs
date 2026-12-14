defmodule Oneiroi.TrussDaemon.DeliveryTest do
  use ExUnit.Case, async: true

  alias Oneiroi.TrussDaemon.Delivery

  test "keeps frames until acked, in order, a fresh hello first" do
    d =
      Delivery.new()
      |> Delivery.push("a", :message, "A")
      |> Delivery.replace("h1", :hello, "H1")
      |> Delivery.push("b", :message, "B")
      |> Delivery.replace("h2", :hello, "H2")

    assert Delivery.pending(d) == ["H2", "A", "B"]
    assert d |> Delivery.acked("a") |> Delivery.pending() == ["H2", "B"]
  end

  test "remembers a handled msg_id with its reply, and forgets it after the ttl" do
    d = Delivery.remember(Delivery.new(), "m", 100, :pending)
    assert Delivery.seen(d, "m") == {:seen, :pending}
    assert Delivery.seen(d, "n") == :new
    d = Delivery.reply(d, "m", "R")
    assert Delivery.seen(d, "m") == {:seen, "R"}
    assert Delivery.seen(Delivery.prune(d, 100 + 86_400, 86_400), "m") == {:seen, "R"}
    assert Delivery.seen(Delivery.prune(d, 101 + 86_400, 86_400), "m") == :new
  end
end
