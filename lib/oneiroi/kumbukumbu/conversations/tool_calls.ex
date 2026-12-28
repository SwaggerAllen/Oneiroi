defmodule Oneiroi.Kumbukumbu.Conversations.ToolCalls do
  @moduledoc """
  A turn's calls as one reader may open them (kumbukumbu#257, #258): the
  resident, every call of every turn of hers in any conversation,
  unscoped; her witness, the calls of a turn in a conversation he is a
  party to, unless it is private and she has not shared it, or the turn
  is sealed, when he is told which, with no contents and no count. Anyone
  else is told nothing. The server decides; the result of each call is
  given as it was returned to her.

  The words come back as stored: the call records with their texts, or,
  for a turn from before them, its transcript lines.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Kumbukumbu.ConversationStore

  alias Oneiroi.Kumbukumbu.ConversationStore.{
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

  # By her id and the key, since a rebuilt copy beside its source holds
  # the same keys.
  defp session({:account, _id} = scope, rid, key),
    do:
      found(
        Scope.run(scope, fn ->
          Repo.one(from(s in Session, where: s.resident_id == ^rid and s.key == ^key))
        end)
      )

  defp session(_reader, _rid, _key), do: :not_found

  defp found(nil), do: :not_found
  defp found(session), do: {:ok, session}

  defp open_to({:resident, _id}, _session, _rid, _turn_ref), do: :ok

  defp open_to(_witness, %{private: true, shared: false}, _rid, _ref),
    do: {:closed, :private, @private}

  # Sealed by a message of the turn, or by its failure when it failed
  # with none, its calls kept, missing or never run.
  defp open_to(_witness, _session, rid, turn_ref) do
    if Scope.resident(rid, fn ->
         ConversationStore.turn_sealed?(turn_ref) or ConversationStore.failure_sealed?(turn_ref)
       end),
       do: {:closed, :sealed, @sealed},
       else: :ok
  end

  defp gather(reader, rid, session, turn_ref) do
    Scope.resident(rid, fn ->
      records =
        Repo.all(
          from(c in ToolCall,
            where: c.resident_id == ^rid and c.turn_ref == ^turn_ref,
            order_by: c.number
          )
        )

      digests = records |> Enum.flat_map(&digests(&1.record)) |> Enum.uniq()

      texts =
        if digests == [], do: %{}, else: ConversationStore.context_texts_fetch(Repo, rid, digests)

      texts = witness_texts(reader, rid, records, texts)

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
          )
      }
    end)
  end

  # The splat tool's withheld line, as the witness reads the call
  # (kumbukumbu/traversal#6): what she was shown, less each entry whose
  # record is sealed from him (a turn sealed, or of a conversation private
  # and unshared), left out with nothing saying so; the count past the
  # room's limit, which may cover such records, is left out with them.
  defp witness_texts({:account, _id}, rid, records, texts) do
    splats =
      for %{record: %{"result" => d} = r} <- records,
          splat_call?(r),
          is_binary(texts[d]),
          do: d

    Enum.reduce(splats, texts, fn d, acc -> Map.update!(acc, d, &witness_result(rid, &1)) end)
  end

  defp witness_texts(_reader, _rid, _records, texts), do: texts

  # A splat's answer, and a splat run read back through the traversal
  # tool (`run`), both print the withheld line.
  defp splat_call?(%{"tool" => tool}) when tool in ["memory_splat", "memory_traverse"], do: true

  defp splat_call?(%{"tool" => "memory", "action" => action})
       when action in ["splat", "traverse"],
       do: true

  defp splat_call?(_record), do: false

  @withheld_head "Withheld for the audience, told to you alone (kumbukumbu/retrieval#15): "

  defp witness_result(rid, text) do
    text
    |> String.split("\n")
    |> Enum.flat_map(fn
      @withheld_head <> rest -> witness_withheld_line(rid, rest)
      line -> [line]
    end)
    |> Enum.join("\n")
  end

  defp witness_withheld_line(rid, rest) do
    entries =
      rest
      |> String.trim_trailing(".")
      |> String.replace(~r/; and \d+ more\z/, "")
      |> String.split("; ")
      |> Enum.chunk_while([], &entry_chunk/2, &{:cont, Enum.reverse(&1), []})
      |> Enum.map(&Enum.join(&1, "; "))
      |> Enum.reject(&(&1 == ""))

    sealed = sealed_turns(rid, entries)
    kept = Enum.reject(entries, &MapSet.member?(sealed, entry_citation(&1)))
    if kept == [], do: [], else: [@withheld_head <> Enum.join(kept, "; ") <> "."]
  end

  # An entry is "<citation> (<domains>; decision <id>)": its own "; "
  # sits inside the brackets.
  defp entry_chunk(part, acc) do
    acc = [part | acc]

    if String.ends_with?(part, ")"),
      do: {:cont, Enum.reverse(acc), []},
      else: {:cont, acc}
  end

  defp entry_citation(entry), do: entry |> String.split(" (", parts: 2) |> hd()

  defp sealed_turns(rid, entries) do
    turns =
      for e <- entries,
          c = entry_citation(e),
          [_, key, ref] <- [Regex.run(~r/:transcript\/([^\/]+)\/([^\/\s]+)\z/, c)],
          do: {c, key, ref}

    if turns == [] do
      MapSet.new()
    else
      keys = Enum.map(turns, &elem(&1, 1))
      refs = Enum.map(turns, &elem(&1, 2))

      private =
        Repo.all(
          from(s in Session,
            where: s.resident_id == ^rid and s.key in ^keys and s.private == true,
            where: s.shared == false,
            select: s.key
          )
        )
        |> MapSet.new()

      sealed =
        Repo.all(
          from(m in Message,
            where: m.resident_id == ^rid and m.turn_ref in ^refs and m.sealed == true,
            select: {m.session_key, m.turn_ref}
          )
        )
        |> MapSet.new()

      for {c, k, r} <- turns,
          MapSet.member?(private, k) or MapSet.member?(sealed, {k, r}),
          into: MapSet.new(),
          do: c
    end
  end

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
