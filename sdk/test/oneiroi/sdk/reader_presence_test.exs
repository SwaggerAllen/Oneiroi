defmodule Oneiroi.SDK.ReaderPresenceTest do
  @moduledoc """
  How the reader settles a presence send that failed (xenia#27): the
  sender's plain `posted: "no"` is the only answer that says nothing
  reached Substack, so the only one the witness may retry; everything
  else, a 5xx and an answer that says nothing included, goes to his
  check as `posted: unknown`. The sender is the harness's `node` shim,
  printing what the test gives it; nothing reaches Substack or Oneiroi.
  """
  use ExUnit.Case, async: true

  import Oneiroi.SDK.ReaderHarness

  setup do
    ctx = new("wsl")
    on_exit(fn -> cleanup(ctx) end)
    File.mkdir_p!(Path.join([ctx.reader, "node", "node_modules", "playwright-core"]))
    ctx
  end

  defp failed(ctx) do
    for {"POST", "/v1/residents/r1/reader/presence/" <> rest, body} <- bodies(ctx),
        [n, "failed"] <- [String.split(rest, "/")],
        into: %{},
        do: {String.to_integer(n), body["posted"]}
  end

  test "only the sender's plain no is posted: no; a 5xx or a silent answer is unknown", ctx do
    due = for n <- 1..6, do: %{number: n, action: "like", target: "post", id: n}
    api(ctx, "reader/presence", due)

    sender_answers(ctx, [
      %{number: 1, status: 404, ok: false, posted: "no", reason: "Substack answered 404"},
      %{number: 2, status: 502, ok: false, posted: "unknown", reason: "Substack answered 502"},
      %{number: 3, status: 504, ok: false, posted: "unknown", reason: "Substack answered 504"},
      %{number: 4, status: 403, ok: false, reason: "an answer that names no reach"},
      %{
        number: 5,
        status: nil,
        ok: false,
        posted: "no",
        reason: "no way to send a like on a piece"
      },
      %{number: 6, status: nil, ok: false, posted: "unknown", reason: "net::ERR_CONNECTION_RESET"}
    ])

    {out, 0} = run(ctx, ["presence"])

    assert failed(ctx) == %{
             1 => "no",
             2 => "unknown",
             3 => "unknown",
             4 => "unknown",
             5 => "no",
             6 => "unknown"
           },
           out

    assert out =~ "interaction #2 failed (Substack answered 502, posted: unknown)"
  end

  test "every failed settle carries this run's claim token", ctx do
    api(ctx, "reader/presence", [%{number: 7, action: "like", target: "post", id: 7}])
    sender_answers(ctx, [%{number: 7, status: 500, ok: false, posted: "unknown", reason: "x"}])

    {_out, 0} = run(ctx, ["presence"])

    [{_, _, %{"token" => claimed}}, {_, _, %{"token" => settled, "posted" => "unknown"}}] =
      bodies(ctx)

    assert claimed == settled and byte_size(claimed) == 32
  end
end
