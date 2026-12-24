defmodule Oneiroi.Kumbukumbu.ToolCalls do
  @moduledoc """
  A turn's calls as one reader may open them (kumbukumbu#257, #258): the
  resident, every call of every turn of hers in any conversation,
  unscoped; her witness, the calls of a turn in a conversation he is a
  party to, unless it is private and she has not shared it, or the turn
  is sealed, when he is told which, with no contents and no count. Anyone
  else is told nothing. The server decides; the result of each call is
  given as the finding rule gives it to that reader (kumbukumbu#254).

  The words come back as stored: the call records with their texts, or,
  for a turn from before them, its transcript lines.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Kumbukumbu.ContextTexts
  alias Oneiroi.Kumbukumbu.Findings
  alias Oneiroi.Kumbukumbu.Store

  alias Oneiroi.Kumbukumbu.Store.{
    CaptureFailure,
    Message,
    Session,
    ToolCall,
    ToolCallMissing,
    TurnSurface
  }

  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @sealed "This turn is sealed."
  @private "This conversation is private: she hasn't shared it."

  @type reader :: {:resident, String.t()} | {:account, String.t()}

  @doc """
  A turn's calls for `reader`: `{:ok, turn}` with its records, texts and
  lines, `{:closed, state, message}` when the witness may not open it, or
  `:not_found` when it is not the reader's to open, or there is none.
  """
  @spec turn(reader(), String.t(), String.t()) ::
          {:ok, map()} | {:closed, :sealed | :private, String.t()} | :not_found
  def turn(reader, resident_id, turn_ref) when is_binary(turn_ref) do
    with {:ok, key} <- session_key(resident_id, turn_ref),
         {:ok, session} <- session(reader, resident_id, key),
         :ok <- open_to(reader, session, resident_id, turn_ref) do
      {:ok, gather(reader, resident_id, session, turn_ref)}
    end
  end

  def turn(_reader, _resident_id, _turn_ref), do: :not_found

  defp session_key(rid, turn_ref) do
    Scope.resident(rid, fn ->
      Enum.find_value(
        [
          from(m in Message,
            where: m.resident_id == ^rid and m.turn_ref == ^turn_ref,
            select: m.session_key,
            limit: 1
          ),
          from(c in ToolCall,
            where: c.resident_id == ^rid and c.turn_ref == ^turn_ref,
            select: c.session_key,
            limit: 1
          ),
          from(f in CaptureFailure,
            where: f.resident_id == ^rid and f.turn_ref == ^turn_ref,
            select: f.session_key,
            limit: 1
          ),
          from(t in ToolCallMissing,
            where: t.resident_id == ^rid and t.turn_ref == ^turn_ref,
            select: t.session_key,
            limit: 1
          )
        ],
        &Repo.one/1
      )
    end)
    |> case do
      nil -> :not_found
      key -> {:ok, key}
    end
  end

  # The resident reads hers unscoped; the witness reads only a session he
  # is a party to, as the row policy has it.
  defp session({:resident, id}, rid, key) when id == rid,
    do:
      found(
        Scope.resident(rid, fn ->
          Repo.one(from(s in Session, where: s.resident_id == ^rid and s.key == ^key))
        end)
      )

  defp session({:account, _id} = scope, rid, key) do
    case Scope.run(scope, fn -> Store.session(key) end) do
      %Session{resident_id: ^rid} = session -> {:ok, session}
      _other -> :not_found
    end
  end

  defp session(_reader, _rid, _key), do: :not_found

  defp found(nil), do: :not_found
  defp found(session), do: {:ok, session}

  defp open_to({:resident, _id}, _session, _rid, _turn_ref), do: :ok

  defp open_to(_witness, %{private: true, shared: false}, _rid, _ref),
    do: {:closed, :private, @private}

  defp open_to(_witness, _session, rid, turn_ref) do
    if Scope.resident(rid, fn -> Store.turn_sealed?(turn_ref) end),
      do: {:closed, :sealed, @sealed},
      else: :ok
  end

  defp gather(reader, rid, session, turn_ref) do
    finding_reader = finding_reader(reader)

    Scope.resident(rid, fn ->
      records =
        Repo.all(
          from(c in ToolCall,
            where: c.resident_id == ^rid and c.turn_ref == ^turn_ref,
            order_by: c.number
          )
        )

      digests = records |> Enum.flat_map(&digests(&1.record)) |> Enum.uniq()
      texts = if digests == [], do: %{}, else: ContextTexts.fetch(Repo, rid, digests)

      lines =
        Repo.all(
          from(m in Message,
            where: m.resident_id == ^rid and m.turn_ref == ^turn_ref and m.role == "tool",
            order_by: [asc: m.sequence, asc: m.position],
            select: %{content: m.content, sent_at: m.sent_at, model: m.model}
          )
        )

      %{
        resident_id: rid,
        session_key: session.key,
        adapter: session.adapter,
        turn_ref: turn_ref,
        records: records,
        texts: texts,
        lines: lines,
        missing?:
          Repo.exists?(
            from(t in ToolCallMissing, where: t.resident_id == ^rid and t.turn_ref == ^turn_ref)
          ),
        failed?:
          Repo.exists?(
            from(f in CaptureFailure, where: f.resident_id == ^rid and f.turn_ref == ^turn_ref)
          ),
        surface:
          Repo.one(
            from(t in TurnSurface,
              where: t.resident_id == ^rid and t.turn_ref == ^turn_ref,
              select: %{presentations: t.presentations, model: t.capture_model}
            )
          ),
        seen: fn text -> Findings.seen(finding_reader, rid, session.key, text) end
      }
    end)
  end

  defp finding_reader({:resident, _id}), do: :resident
  defp finding_reader({:account, id}), do: {:witness, id}

  defp digests(record) do
    emitted = Map.get(record, "emitted") || %{}

    [
      record["received"],
      record["result"],
      record["shown_back"],
      record["schema"],
      emitted["joined"],
      emitted["raw"] | List.wrap(emitted["pieces"])
    ]
    |> Enum.filter(&is_binary/1)
  end
end
