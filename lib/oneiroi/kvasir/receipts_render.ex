defmodule Oneiroi.Kvasir.ReceiptsRender do
  @moduledoc """
  Her custody receipts in her repository (kvasir#32; Andrew's q7 ruling:
  rendered by a writer other than custody, on write, as the journal is).
  A receipt written queues one render a resident, a few seconds out, so
  one submission's receipts land as one commit.

  The render reads the feed as the gate, which holds no content, and
  writes `receipts/custody.md` through Sima Qian's repository as the
  application. Custody's own reach still excludes her repository (§4.2b).
  What it renders is content-free: ids, kinds, outcomes, causes,
  instants and the writer, and each request's canonical form exactly as
  it was signed.
  """
  use Oneiroi.Worker, queue: :kvasir_render, max_attempts: 5

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.SimaQian

  @path "receipts/custody.md"
  @delay 5

  @doc "Queues her render: one pending at a time."
  @spec queue(String.t()) :: :ok
  def queue(resident) do
    Independence.as(:app, fn ->
      _ =
        Jobs.enqueue(__MODULE__, %{"resident_id" => resident},
          schedule_in: @delay,
          unique: [period: @delay * 2, keys: [:resident_id], states: [:available, :scheduled]]
        )
    end)

    :ok
  end

  def run(%{"resident_id" => resident}) do
    body = render(Receipts.feed(resident))

    case Independence.as(:app, fn ->
           SimaQian.repo_write(
             {:resident, resident},
             [{:put, @path, body, :any}],
             "Custody receipts",
             SimaQian.repo_platform()
           )
         end) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  @doc "The feed as her repository holds it."
  @spec render([map()]) :: String.t()
  def render(rows) do
    lines =
      for r <- rows do
        "- #{DateTime.to_iso8601(r.at)} · #{r.kind} #{r.phase}" <>
          suffix(r.outcome) <>
          suffix(r.reason || r.cause) <>
          " · buffer #{r.buffer_id || "-"} · by #{r.actor}" <>
          request(r[:request])
      end

    "---\nkind: receipts\n---\n\n# Custody receipts\n\nEvery request made of your records, oldest first: " <>
      "ids and outcomes only. The request is shown as it was signed.\n\n" <>
      Enum.join(lines, "\n") <> "\n"
  end

  defp suffix(nil), do: ""
  defp suffix(v), do: " · #{v}"

  defp request({:verified, bytes}), do: "\n  - the request, as signed: `#{bytes}`"
  defp request({:fault, why}), do: "\n  - the request: a fault (#{why}), not shown"
  defp request(_none), do: ""
end
