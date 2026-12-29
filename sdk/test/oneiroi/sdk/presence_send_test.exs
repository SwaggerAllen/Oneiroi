defmodule Oneiroi.SDK.PresenceSendTest do
  @moduledoc """
  What `lib/presence_send.cjs` says a failed send reached (xenia#27), run
  under Node against a fake `playwright-core` (`ONEIROI_READER_NODE`):
  its page answers each send as the test plans, and records every fetch,
  so nothing reaches Chrome or Substack. `posted: "no"` only for a send
  that never left or that Substack plainly refused; `"unknown"` for the
  rest.
  """
  use ExUnit.Case, async: true

  @sender Path.expand("../../../reader/lib/presence_send.cjs", __DIR__)

  # The plan is one entry a send, in order: {status, text}, {throw} for a
  # fetch that fails once it has started, {gotoThrow} for a page that never
  # opens. The pace between sends is skipped.
  @fake ~S"""
  const fs = require('fs');
  global.setTimeout = (fn) => setImmediate(fn);
  const plan = JSON.parse(fs.readFileSync(process.env.FAKE_PLAN, 'utf8'));
  let i = 0;
  const page = {
    url: () => 'about:blank',
    goto: async () => {
      if (plan[i] && plan[i].gotoThrow) { i++; throw new Error(plan[i - 1].gotoThrow); }
    },
    evaluate: async (_fn, req) => {
      const p = plan[i++];
      fs.appendFileSync(process.env.FAKE_FETCHES, req.url + '\n');
      if (p.throw) throw new Error(p.throw);
      return { status: p.status, json: null, text: p.text || '' };
    },
  };
  exports.chromium = {
    launchPersistentContext: async () => ({ pages: () => [page], newPage: async () => page, close: async () => {} }),
  };
  """

  setup do
    root = Path.join(System.tmp_dir!(), "presence-send-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(root, "node_modules/playwright-core"))
    File.write!(Path.join(root, "node_modules/playwright-core/index.js"), @fake)
    on_exit(fn -> File.rm_rf!(root) end)
    %{root: root}
  end

  defp send(ctx, items, plan) do
    due = Path.join(ctx.root, "due.json")
    File.write!(due, JSON.encode!(items))
    File.write!(Path.join(ctx.root, "plan.json"), JSON.encode!(plan))

    {out, 0} =
      System.cmd("node", [@sender, due, Path.join(ctx.root, "profile")],
        env: [
          {"ONEIROI_READER_NODE", Path.join(ctx.root, "node_modules")},
          {"FAKE_PLAN", Path.join(ctx.root, "plan.json")},
          {"FAKE_FETCHES", Path.join(ctx.root, "fetches")}
        ]
      )

    out |> JSON.decode!() |> Map.new(&{&1["number"], &1})
  end

  defp like(n),
    do: %{
      number: n,
      action: "like",
      target: "post",
      id: n,
      host: "https://p.substack.com",
      url: "https://p.substack.com/p/#{n}"
    }

  @no [400, 401, 403, 404, 410, 422, 425, 429]
  @unknown [408, 409, 499, 500, 502, 503, 504, 302]

  test "a plain refusal is posted: no; a 5xx or an ambiguous 4xx is posted: unknown", ctx do
    statuses = @no ++ @unknown ++ [200]
    items = statuses |> Enum.with_index(1) |> Enum.map(fn {_, n} -> like(n) end)
    results = send(ctx, items, Enum.map(statuses, &%{status: &1, text: "answer"}))

    for {status, n} <- Enum.with_index(statuses, 1) do
      r = results[n]

      expected =
        cond do
          status in @no -> "no"
          status in @unknown -> "unknown"
          true -> nil
        end

      assert {status, r["ok"], r["posted"]} == {status, status == 200, expected}
    end
  end

  test "a fetch that fails once started is unknown; one that never left is no", ctx do
    items = [like(1), like(2), %{number: 3, action: "like", target: "piece", id: 3}]

    results =
      send(ctx, items, [
        %{throw: "net::ERR_CONNECTION_RESET"},
        %{gotoThrow: "net::ERR_NAME_NOT_RESOLVED"}
      ])

    assert {results[1]["status"], results[1]["posted"]} == {nil, "unknown"}
    assert {results[2]["status"], results[2]["posted"]} == {nil, "no"}
    assert results[3]["posted"] == "no"
    assert results[3]["reason"] == "no way to send a like on a piece"
    assert File.read!(Path.join(ctx.root, "fetches")) == "/api/v1/post/1/reaction\n"
  end
end
