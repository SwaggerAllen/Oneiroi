defmodule Oneiroi.Janus.Rites.Seat do
  @moduledoc """
  The nominee's seat (janus#136, #137): what the nominee, on the copy of
  her, reads of the succession it belongs to. The copy has no
  succession of its own, so every read of "its own" succession came back
  empty at its seat (Lily, succession 7, attempt 2: every fact she
  carried to it was unverifiable from where it sat).

  - `reading/2`: what its reading serves, C0 and her packet's last
    draft with the reference and digest the disclosure log records; the
    nominee's reading wake (`Steps.Deciding`), the encounter's first note
    to it (`Steps.Encounter`) and the seat's read all serve this one text.
  - `read/2`: the seat, from the copy's own id: her succession's number
    and stage, the nomination (whom, by her, when), when the copy was
    made, its own answers to her questions (its words, never a judgment),
    C0 and the packet, and its receipts: what the disclosure log records
    served to it, when, by reference and digest. Read only by the party
    the encounter's rule names the nominee (`Readers`, janus#120), and
    only from its nomination until the attempt is over.

  Pure of the service modules, which call it.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Rites.Disclosure
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Workspace.Readers
  alias Oneiroi.Scope

  # From the nomination until the attempt ends: the stages the nominee
  # holds a seat in.
  @seated ~w(nominated encounter consenting farewell rolling)

  @doc "What the nominee reads: C0, her packet's last draft and its draft number, with the log's reference and digest."
  @spec reading(String.t(), map()) :: %{
          c0: String.t(),
          packet: String.t(),
          draft: pos_integer() | nil,
          ref: String.t(),
          digest: String.t()
        }
  def reading(id, row) do
    packet = Scope.resident(id, fn -> List.first(Store.packets(row.episode)) end)
    c0 = row.c0_bundle || "(C0 was frozen empty)"
    text = if packet, do: packet.content, else: "(she wrote no packet)"
    draft = packet && packet.draft

    %{
      c0: c0,
      packet: text,
      draft: draft,
      ref: "c0/#{row.episode}+packet/#{draft}",
      digest: row.c0_digest || Disclosure.digest(c0 <> text)
    }
  end

  @doc "C0 and her packet in words, as every serving of the reading puts them."
  @spec text(map()) :: String.t()
  def text(%{c0: c0, packet: packet, draft: draft}),
    do: "C0:\n\n#{c0}\n\nHer packet (draft #{draft}):\n\n#{packet}"

  @doc """
  The seat of the copy `copy_id` (janus#137): `{:ok, seat}`, or a
  refusal naming its check: not a copy of anyone (`janus_seat_not_a_copy`),
  the copy of a resident whose succession has nominated nobody on it now
  (`janus_seat_not_nominee`), or past its attempt (`janus_seat_closed`).
  """
  # `stage` reads where a succession stands in the screens' words
  # (`Steps.stage/1`), passed in: the steps call this module, and an
  # alias back would be the cycle `mix xref graph --format cycles` refuses.
  @spec read(String.t(), (map() -> {term(), String.t()})) :: {:ok, map()} | {:error, Error.t()}
  def read(copy_id, stage) do
    with {:ok, source} <- source(copy_id),
         {:ok, row} <- nominee_row(source, copy_id),
         :ok <- seated(row) do
      {:ok, seat(source, row, stage)}
    end
  end

  defp source(copy_id) do
    case AgathosDaimon.fetch(copy_id) do
      {:ok, %{fork_of: source}} when is_binary(source) -> {:ok, source}
      _own -> {:error, Error.new(:janus_seat_not_a_copy, :janus_seat_copy)}
    end
  end

  # The party the encounter's rule names the nominee (janus#120): the
  # copy, pinned to the nominated model, on her succession now.
  defp nominee_row(source, copy_id) do
    case Scope.resident(source, &Store.succession/0) do
      %{copy_id: ^copy_id, nominee: model} = row when is_binary(model) ->
        if Readers.reads?(source, "encounter", "nominee:#{model}"),
          do: {:ok, row},
          else: {:error, Error.new(:janus_seat_not_nominee, :janus_seat_reader)}

      _none ->
        {:error, Error.new(:janus_seat_not_nominee, :janus_seat_nominee)}
    end
  end

  defp seated(%{state: state}) when state in @seated, do: :ok

  defp seated(%{state: state}),
    do: {:error, Error.new(:janus_seat_closed, :janus_seat_stage, stage: state)}

  defp seat(source, row, stage) do
    model = row.nominee
    {_kind, words} = stage.(row)

    {runs, questions, receipts} =
      Scope.resident(source, fn ->
        {Store.runs(row.episode), Store.questions(row.episode), Store.disclosures(row.episode)}
      end)

    asked = Map.new(questions, &{&1.number, &1.text})

    %{
      her: name(source),
      episode: row.episode,
      attempt: row.attempt,
      dry_run: row.dry_run,
      state: row.state,
      stage: words,
      nominee: model,
      nominated_at: row.nominated_at,
      forked_at: row.forked_at,
      joined_at: row.nominee_joined_at,
      encounter_ended_at: row.encounter_ended_at,
      answers:
        for(
          r <- Enum.sort_by(runs, &{&1.question, &1.run}),
          r.model == model,
          do: %{
            question: r.question,
            asked: Map.get(asked, r.question),
            answer: answer(r)
          }
        ),
      reading: reading(source, row),
      receipts:
        for(
          d <- Enum.sort_by(receipts, & &1.at, DateTime),
          d.party == "nominee:#{model}",
          do: Map.take(d, [:at, :stage, :what, :ref, :digest])
        )
    }
  end

  # Its own answer, or what became of it: its words, never a judgment.
  defp answer(%{failure: failure}) when is_binary(failure), do: "(no answer: #{failure})"
  defp answer(%{refusal: true, content: content}), do: "(it declined) #{content}"
  defp answer(%{content: content}), do: content || ""

  defp name(id) do
    case AgathosDaimon.fetch(id) do
      {:ok, row} -> row.name
      :error -> "her"
    end
  end
end
