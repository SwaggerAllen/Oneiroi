defmodule Oneiroi.Brain.Bookmarks.FreeTime do
  @moduledoc """
  Her free time, remembered (brain#53, sunna/free_time#4): each run the schedule
  recorded, with the conversation it opened and what it did there. What
  a pass did is in its transcript already, as the tool calls it made;
  the writes among them (a document written, a bookmark added, a letter
  sent, a journal row) are the receipts, each in the platform's words of
  what was made, never hers. The resident reads the pass itself through
  `transcript_read`; the witness sees the receipts, since free time is
  private as to its words (spec §6.3, v0.2 P2).
  """

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna

  @receipt_chars 160

  @doc """
  The latest `limit` runs, newest first: day, slot, outcome, the
  conversation, its turns, and its write receipts. The classifier
  resolves captured calls across the cutover without running them.
  """
  @spec history(
          String.t(),
          pos_integer(),
          (String.t(), String.t() -> String.t() | nil) | [String.t()]
        ) :: [map()]
  def history(resident_id, limit, writes) do
    writes = classify(writes)

    resident_id
    |> Sunna.free_time_history(limit)
    |> Enum.map(&run(resident_id, &1, writes))
  end

  @doc """
  The missed slots (sunna/free_time#3) whose day is one of the last seven
  local days, today included, latest due first, with no other limit: in
  the shape of a run, with no conversation and nothing done.
  """
  @spec missed(String.t()) :: [map()]
  def missed(resident_id),
    do:
      resident_id
      |> Sunna.free_time_missed(7)
      |> Enum.map(&Map.merge(base(&1), %{turns: 0, did: []}))

  @doc """
  Her rounds, remembered (sunna#39): the latest `limit`, newest first,
  each with its day, slot, outcome, conversation and turns, and what left
  it, read from its tool calls as free time's receipts are; a round that
  ran and made nothing says so by an empty `did`.
  """
  @spec rounds(
          String.t(),
          pos_integer(),
          (String.t(), String.t() -> String.t() | nil) | [String.t()]
        ) :: [map()]
  def rounds(resident_id, limit, writes),
    do: resident_id |> Sunna.rounds(limit) |> remember(resident_id, writes)

  @doc "The rounds claimed since an instant, oldest first, remembered the same way."
  @spec rounds_since(
          String.t(),
          DateTime.t(),
          (String.t(), String.t() -> String.t() | nil) | [String.t()]
        ) :: [map()]
  def rounds_since(resident_id, since, writes),
    do: resident_id |> Sunna.rounds_since(since) |> remember(resident_id, writes)

  defp remember(rows, resident_id, writes) do
    writes = classify(writes)
    Enum.map(rows, &run(resident_id, &1, writes))
  end

  defp classify(receipt) when is_function(receipt, 2), do: receipt

  defp classify(writes) do
    names = writes |> MapSet.new() |> MapSet.delete("memory_feedback")
    fn name, _raw -> if MapSet.member?(names, name), do: name end
  end

  defp run(resident_id, %{session_key: key} = r, writes) when is_binary(key) do
    case Kumbukumbu.transcript({:resident, resident_id}, key) do
      {:ok, _session, messages} ->
        Map.merge(base(r), %{
          turns: messages |> Enum.map(& &1.turn_ref) |> Enum.uniq() |> length(),
          did: receipts(messages, writes) ++ planning(r)
        })

      _absent ->
        Map.merge(base(r), %{turns: 0, did: []})
    end
  end

  defp run(_resident_id, r, _writes), do: Map.merge(base(r), %{turns: 0, did: []})

  # The turn that closed the slot (sunna#32), on its own line with its
  # cost, past the free-time line and never folded into it.
  defp planning(%{planning_nanos: nanos}) when is_integer(nanos),
    do: [
      %{
        tool: "planning turn",
        result:
          "the closing turn, $" <>
            :erlang.float_to_binary(nanos / 1_000_000_000, decimals: 4) <>
            " on its own line, past the free-time budget"
      }
    ]

  defp planning(_run), do: []

  # A miss carries `due` (its `at`) and `noticed_at`; every other row,
  # rounds included, carries them null (sunna/free_time#3).
  defp base(r) do
    noticed = Map.get(r, :noticed_at)

    %{
      day: r.day,
      slot: r.slot,
      outcome: r.outcome,
      session_key: r.session_key,
      at: r.at,
      due: if(noticed, do: r.at),
      noticed_at: noticed
    }
  end

  # A captured tool call reads `name(arguments) -> output`; a write's
  # output is the platform's line saying what it made.
  defp receipts(messages, writes) do
    for %{role: "tool", content: content} <- messages,
        [_, name, raw, output] <- [
          Regex.run(~r/\A([a-z][a-z_0-9]*)\((.*?)\) -> (.*)\z/s, content || "")
        ],
        label = writes.(name, raw),
        is_binary(label) do
      %{
        tool: label,
        result: output |> String.split("\n") |> hd() |> String.slice(0, @receipt_chars)
      }
    end
  end
end
