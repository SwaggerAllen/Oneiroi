defmodule Oneiroi.Brain.Turn.OracleWorker do
  @moduledoc """
  One oracle question, run in the background (brain#49): each question
  of a dispatch is its own job, so a batch reads in parallel on the
  `brain_oracle` queue. Replay-safe: a question already answered or
  failed is left as it is (`Oracle.run/2` reads its status first), and
  the unique key keeps two jobs for one question rare.
  """
  use Oneiroi.Worker, queue: :brain_oracle, max_attempts: 1

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Brain.Turn.Oracle

  def run(%{"resident_id" => resident_id, "number" => number} = args) do
    Oracle.run(resident_id, number, args["ledger"], args["audience"])
  end

  @doc "Enqueues question `number` of `resident_id`."
  def enqueue(resident_id, number), do: enqueue(resident_id, number, nil)

  @doc """
  Enqueues question `number` with the asking turn's ledger (kumbukumbu
  #84): ids, refs, turns and labels, never words, which its answer
  inherits; and the audience it is composed for, `%{"kind", "id"}` or
  nil (kumbukumbu/audience#10).
  """
  def enqueue(resident_id, number, ledger, audience \\ nil) do
    Jobs.enqueue(
      __MODULE__,
      %{
        "resident_id" => resident_id,
        "number" => number,
        "ledger" => ledger,
        "audience" => audience
      },
      unique: [period: :infinity, keys: [:resident_id, :number]]
    )
  end
end
