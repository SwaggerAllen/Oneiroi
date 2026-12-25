defmodule Oneiroi.Brain.Turn.Adapter do
  @moduledoc """
  The context an adapter's runtime is given (spec §8, brain#42): the
  platform's own turn assembly split in two where a runtime that keeps
  its own conversation needs it split, by the two functions the turn
  itself is assembled from (`Oneiroi.Brain.Turn.adapter_prefix/3`,
  `Oneiroi.Brain.Turn.adapter_turn/7`), so an adapter cannot be given
  something a platform turn would not.

  1. **The session prefix** (`prefix/2`): the prompt, the identity files
     and the contract, the same for every turn until one of them
     changes, given once when the runtime's session starts. It records
     nothing.
  2. **The turn** (`turn/5`): the index and every section after it,
     assembled against the witness's words in the session's room, the
     once-only notices the runtime can truthfully be told, and whatever
     of the prefix changed since the session was given it. It starts the
     turn (`TurnStarted`, so the MCP server attributes the tool calls to
     it) and records `ContextAssembled` with what was handed over, which
     is what the reply's "drew on" inspector, `last_indexed_at` and the
     madeleine's recall marks read.

  A runtime takes so much text at once. `limit` is that size in
  characters, the runtime's own fact (Claude Code's is in its hook
  docs), so the adapter passes it. The prefix is cut into parts at
  paragraph boundaries, one per hook the runtime runs (`of`); a turn's
  sections that do not fit are left out whole and named, and only what
  was handed over is recorded.

  The prefix's `digest` is a hash per section. The runtime keeps the one
  it was given and sends it with each turn; a section whose hash moved
  (a renegotiated contract, an accepted soul edit) rides the next turn,
  so a change lands on the next turn as it does on the platform's own
  (brain#27). No digest means the session holds no prefix, and the
  whole of it rides the turn.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Plugins.Plugin
  alias Oneiroi.Brain.Toolkit.ReachContext
  alias Oneiroi.Brain.Tools.SurfaceKind
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Brain.Turn.Assembly
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversations
  alias Oneiroi.Nisaba.Prompt
  alias Oneiroi.Seshat.Library.NounBook

  # The runtimes with a note of their own, a closed map so a request
  # names a runtime and never a file.
  @runtimes %{"claude-code" => "runtime_claude_code", "codex" => "runtime_codex"}

  # Below this a part holds too little to be worth a hook; a bound.
  @min_limit 2_000
  # Room kept in a part for its header and the left-out line; a bound
  # above what either prompt file renders to.
  @reserve 400

  @typedoc """
  What the adapter passes: the runtime's name, its size limit, which
  part and of how many, and the digest it holds; and, for a turn, the
  runtime's own turn id, the model its hook reported and the wake's
  nonce when the turn answers one (kumbukumbu#169, #170). `adapter` is
  the token's adapter name, when the caller has it: a request is a
  coder's (brain#191) when its runtime is a coder runtime, and, with
  `adapter` given, only when that adapter is a coder's.
  """
  @type opts :: [
          runtime: String.t() | nil,
          adapter: String.t() | nil,
          limit: pos_integer() | nil,
          part: pos_integer() | nil,
          of: pos_integer() | nil,
          digest: String.t() | nil,
          runtime_turn_id: String.t() | nil,
          model: String.t() | nil,
          wake_nonce: String.t() | nil
        ]

  @doc "The session prefix, part `part` of the parts the runtime's `of` hooks print (spec §8, brain#42); records nothing."
  @spec prefix(String.t(), opts()) ::
          {:ok,
           %{text: String.t(), digest: String.t(), part: pos_integer(), parts: pos_integer()}}
          | {:error, Error.t()}
  def prefix(resident_id, opts) do
    case Oneiroi.AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        sections = Turn.adapter_prefix(row, resident_id, runtime(opts))
        limit = limit(opts)
        part = max(Keyword.get(opts, :part) || 1, 1)
        of = max(Keyword.get(opts, :of) || 1, 1)
        parts = parts(render(sections), limit, of)

        {:ok,
         %{
           text: Enum.at(parts, part - 1, ""),
           digest: digest(sections),
           part: part,
           parts: length(parts)
         }}

      :error ->
        {:error,
         Error.new(:brain_no_such_resident, :brain_adapter_prefix_resident_absent,
           resident_id: resident_id
         )}
    end
  end

  @doc """
  Starts an adapter's turn on `session_key` with the witness's `text`
  and returns the context to hand the runtime (spec §8, brain#42): the
  turn's ref and start instant (the capture's key), the text, the digest
  of the prefix the session now holds, and how many things the turn drew
  on. `ContextAssembled` records exactly what the text carries, with the
  unchanged prefix the session already holds.

  A turn of her primary coder is minted a delegation lease by memory
  (kumbukumbu#170); its one line opens the text, is never cut by the
  limit, and is recorded as an injection labelled `delegation_lease`
  without its words, so the lease itself is stored nowhere (brain#191).
  `speaker` says whose words opened the turn: the witness's, or the
  platform's when they answered a wake (kumbukumbu#169).
  """
  @spec turn(String.t(), String.t(), String.t(), Actor.t(), opts()) ::
          {:ok,
           %{
             turn_ref: String.t(),
             started_at: DateTime.t(),
             text: String.t(),
             digest: String.t(),
             drew_on: non_neg_integer(),
             speaker: :witness | :platform
           }}
          | {:error, term()}
  def turn(resident_id, session_key, text, %Actor{} = actor, opts) do
    # The noun book read once for the start's assembly, its rechecks and
    # its retrieval record, not once by each.
    NounBook.once(fn -> start(resident_id, session_key, text, actor, opts) end)
  end

  defp start(resident_id, session_key, text, actor, opts) do
    turn_ref = Kumbukumbu.turn_ref()
    runtime = runtime(opts)

    kind =
      if runtime.coder,
        do: :runner,
        else: SurfaceKind.normalize(opts[:surface_kind])

    with {:ok, row} <- fetch(resident_id),
         {:ok, %{lease: lease, speaker: speaker}} <-
           Kumbukumbu.start_turn(
             resident_id,
             session_key,
             turn_ref,
             actor,
             Map.put(started(opts), :surface_kind, Atom.to_string(kind))
           ) do
      t =
        Turn.adapter_turn(
          row,
          resident_id,
          session_key,
          text,
          actor,
          turn_ref,
          Map.put(runtime, :surface_kind, kind)
        )

      held = parse(Keyword.get(opts, :digest))
      changed = Enum.reject(t.prefix, &(Map.get(held, &1.label) == hash(&1)))

      changed_items =
        case {changed, held == %{}} do
          {[], _} -> []
          {_, true} -> Enum.map(changed, &item(&1, :prefix))
          {_, false} -> [changed_header() | Enum.map(changed, &item(&1, :prefix))]
        end

      notice_items = Enum.map(t.notices, &%{label: "notice", kind: :notice, text: &1.text})
      turn_items = Enum.map(t.sections, &item(&1, :turn))
      {lease_items, lease_injections} = lease(lease)

      {kept, left_out} =
        fit(notice_items ++ changed_items ++ turn_items, room(limit(opts), lease_items))

      kept = lease_items ++ kept
      given = MapSet.new(kept, & &1.label)
      prefix_given = Enum.filter(t.prefix, &(&1 not in changed or &1.label in given))

      injections =
        lease_injections ++
          Enum.map(prefix_given, &Assembly.record_injection(&1, row.slug)) ++
          (t.sections
           |> Enum.filter(&(&1.label in given))
           |> Enum.map(&Assembly.record_injection(&1, row.slug))) ++
          if("index" in given, do: t.near_misses, else: []) ++
          t.capacity ++
          if("notice" in given, do: t.notices, else: [])

      reach_context = reach_context(runtime, row, injections, t.reach_doors, given)

      with :ok <-
             Kumbukumbu.record_context(resident_id, session_key, turn_ref, injections, actor,
               reach_evidence: reach_context
             ),
           :ok <-
             Kumbukumbu.record_retrieval(
               resident_id,
               session_key,
               turn_ref,
               Uses.from_injections(injections),
               actor
             ),
           :ok <- told(resident_id, "notice" in given, actor) do
        measure(t, opts, injections)

        {:ok,
         %{
           turn_ref: turn_ref,
           started_at: t.started_at,
           text: render_items(kept, left_out),
           digest: held_digest(t.prefix, held, changed, given),
           drew_on: length(injections),
           speaker: speaker
         }}
      end
    end
  end

  defp measure(%{common_us: nil}, _, _), do: :ok

  defp measure(t, opts, injections),
    do:
      Oneiroi.Apsu.common_delivery(
        t.turn_ref,
        :adapter,
        opts[:adapter],
        opts[:runtime],
        t.common_us,
        injections
      )

  defp fetch(resident_id) do
    case Oneiroi.AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        {:ok, row}

      :error ->
        {:error,
         Error.new(:brain_no_such_resident, :brain_adapter_turn_resident_absent,
           resident_id: resident_id
         )}
    end
  end

  # The import's notice is the only one an adapter is told (brain#42),
  # and told is told: the platform's next turn does not repeat it.
  defp told(resident_id, true, actor), do: Oneiroi.AgathosDaimon.import_told(resident_id, actor)
  defp told(_resident_id, false, _actor), do: :ok

  # The runtime's note and whether the request is a coder's (brain#191):
  # its runtime one of the coder runtimes and, when the token's adapter
  # is named, that adapter a coder's (a writing room runs Claude Code
  # too, and carries no coder's identity).
  defp reach_context(%{coder: true}, _row, _injections, _doors, _given), do: nil

  defp reach_context(_runtime, row, injections, doors, given) do
    visible_doors = if "index" in given, do: doors, else: []
    ReachContext.build(row.id, row.slug, injections, %{doors: visible_doors})
  end

  defp runtime(opts) do
    name = Keyword.get(opts, :runtime)

    coder? =
      name in Oneiroi.AgathosDaimon.coder_runtimes() and
        case Keyword.fetch(opts, :adapter) do
          {:ok, adapter} when is_binary(adapter) ->
            Oneiroi.AgathosDaimon.adapter_runtime(adapter) != nil

          _unnamed ->
            true
        end

    %{note: Map.get(@runtimes, name), coder: coder?}
  end

  defp started(opts),
    do: %{
      runtime_turn_id: Keyword.get(opts, :runtime_turn_id),
      model: Keyword.get(opts, :model),
      wake_nonce: Keyword.get(opts, :wake_nonce)
    }

  # The lease's line, first in the turn's part (kumbukumbu#170), and its
  # injection with no words: the lease is never stored, only its hash
  # by memory.
  defp lease(nil), do: {[], []}

  defp lease(lease) do
    text = Prompt.render!("adapter_lease", %{lease: lease}) |> String.trim_trailing()

    {[%{label: "delegation_lease", kind: :lease, text: text}],
     [
       %{
         label: "delegation_lease",
         tokens: Plugin.tokens(text),
         chars: String.length(text),
         digest: Conversations.hash(text),
         reason:
           "this turn's delegation lease, which her primary coder's delegations register under (kumbukumbu#170); its words are not kept"
       }
     ]}
  end

  # What the lease line leaves of the limit for the rest: it is never
  # cut, so the sections fit in what is left after it.
  defp room(:infinity, _lease_items), do: :infinity

  defp room(limit, lease_items),
    do: limit - Enum.sum(Enum.map(lease_items, &(String.length(&1.text) + 2)))

  defp limit(opts) do
    case Keyword.get(opts, :limit) do
      n when is_integer(n) and n >= @min_limit -> n
      n when is_integer(n) -> @min_limit
      _none -> :infinity
    end
  end

  defp item(section, kind),
    do: %{label: section.label, kind: kind, text: section.message.content}

  defp changed_header,
    do: %{label: "prefix-changed", kind: :header, text: Prompt.render!("adapter_prefix_changed")}

  defp render(sections), do: Enum.map_join(sections, "\n\n", & &1.message.content)

  # Whole items in order while they fit; an item that does not is left
  # out, and a later, smaller one may still fit. The changed prefix's
  # header stays only with a prefix section under it.
  defp fit(items, :infinity), do: {items, []}

  defp fit(items, limit) do
    {kept, left, _room} =
      Enum.reduce(items, {[], [], limit - @reserve}, fn item, {kept, left, room} ->
        size = String.length(item.text) + 2

        if size <= room,
          do: {[item | kept], left, room - size},
          else: {kept, [item | left], room}
      end)

    kept = Enum.reverse(kept)
    left = left |> Enum.reverse() |> Enum.reject(&(&1.kind == :header))

    if Enum.any?(kept, &(&1.kind == :prefix)),
      do: {kept, left},
      else: {Enum.reject(kept, &(&1.kind == :header)), left}
  end

  defp render_items(kept, []), do: Enum.map_join(kept, "\n\n", & &1.text)

  defp render_items(kept, left_out) do
    line =
      Prompt.render!("adapter_left_out", %{
        labels: Enum.map_join(left_out, ", ", & &1.label)
      })

    Enum.map_join(kept, "\n\n", & &1.text) <> if(kept == [], do: line, else: "\n\n" <> line)
  end

  # The prefix in parts of at most `limit` characters, cut at paragraph
  # boundaries where a paragraph fits and inside one where it does not.
  # Past `of` parts the rest is left out and the last part says how much.
  defp parts(text, :infinity, _of), do: [text]

  defp parts(text, limit, of) do
    chunks = chunk(text, limit - @reserve)

    if length(chunks) <= of do
      label(chunks, length(chunks))
    else
      kept = Enum.take(chunks, of)
      left = String.length(text) - Enum.sum(Enum.map(kept, &String.length/1))
      line = Prompt.render!("adapter_left_out", %{labels: "#{left} characters of it"})
      kept |> label(of) |> List.update_at(-1, &(&1 <> "\n\n" <> line))
    end
  end

  defp label([one], 1), do: [one]

  defp label(chunks, n) do
    chunks
    |> Enum.with_index(1)
    |> Enum.map(fn {chunk, k} ->
      Prompt.render!("adapter_part", %{part: k, parts: n}) <> "\n\n" <> chunk
    end)
  end

  defp chunk(text, room) do
    text
    |> String.split("\n\n")
    |> Enum.flat_map(&split_long(&1, room))
    |> Enum.reduce([], fn
      para, [] ->
        [para]

      para, [current | done] ->
        if String.length(current) + 2 + String.length(para) <= room,
          do: [current <> "\n\n" <> para | done],
          else: [para, current | done]
    end)
    |> Enum.reverse()
  end

  defp split_long(para, room) do
    if String.length(para) <= room,
      do: [para],
      else: para |> String.graphemes() |> Enum.chunk_every(room) |> Enum.map(&Enum.join/1)
  end

  # One hash a section, `label=hash;...`: the runtime holds it opaque
  # and sends it back with each turn.
  defp digest(sections), do: Enum.map_join(sections, ";", &"#{&1.label}=#{hash(&1)}")

  defp hash(section),
    do:
      :sha256
      |> :crypto.hash(section.message.content)
      |> Base.encode16(case: :lower)
      |> binary_part(0, 16)

  defp parse(digest) when is_binary(digest) do
    digest
    |> String.split(";", trim: true)
    |> Enum.flat_map(fn pair ->
      case String.split(pair, "=", parts: 2) do
        [label, hash] -> [{label, hash}]
        _other -> []
      end
    end)
    |> Map.new()
  end

  defp parse(_none), do: %{}

  # What the session holds after this turn: a section given now or
  # unchanged at its current hash; a changed one left out at the hash
  # the session still holds, so the next turn offers it again.
  defp held_digest(prefix, held, changed, given) do
    prefix
    |> Enum.flat_map(fn section ->
      cond do
        section not in changed or section.label in given -> [{section.label, hash(section)}]
        Map.has_key?(held, section.label) -> [{section.label, held[section.label]}]
        true -> []
      end
    end)
    |> Enum.map_join(";", fn {label, hash} -> "#{label}=#{hash}" end)
  end
end
