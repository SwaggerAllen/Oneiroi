defmodule Oneiroi.Brain.Turn.Assembly do
  @moduledoc """
  A turn's context, assembled (spec §5): the stable prefix, the turn's
  sections, the history's window, each recorded as an injection with
  its reason. An ordinary turn is assembled whole whatever its answer's
  audience; a composition made for a named audience on purpose (the
  oracle's, the redo's) is assembled for it (kumbukumbu/domains#16).
  """

  import Oneiroi.Brain.Plugins, only: [section: 3, section: 4, trial_reads: 1]
  require Logger

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Bookmarks
  alias Oneiroi.Brain.Plugins
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Tools

  alias Oneiroi.Brain.Turn.History
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Seshat

  @refreshed ~w(timeline journal pins madeleine)

  @summary_header "# Compaction summary: machine-state in the machinery's register, not your words\n\n"

  # The runtime's note (brain#42): how the platform's words read where
  # the runtime is not the platform's own loop, from its prompt file.
  #
  # A coder's prefix (brain#191) also carries her identity lines, fenced
  # by the kit's identity marker, so they reach only a runtime holding
  # her coder's token and never the folder a secondary reads; and every
  # runtime note carries the delegation paragraph, which a turn with a
  # lease (her primary's) acts on.
  def adapter_sections(row, %{note: note, coder: coder?}),
    do: in_grammar(identity_section(row, coder?) ++ runtime_section(row, note), %{})

  defp identity_section(row, true),
    do:
      section(
        "coder_identity",
        Nisaba.render_prompt!("coder_identity", %{name: row.name}),
        "her identity as her coder carries it, in the session prefix alone behind the identity marker (brain#191), estimated at four bytes a token"
      )

  defp identity_section(_row, _false), do: []

  defp runtime_section(_row, nil), do: []

  defp runtime_section(row, note) do
    section(
      "runtime",
      Nisaba.render_prompt!(note, %{
        name: row.name,
        delegation: Nisaba.render_prompt!("runtime_delegation")
      }),
      "how the platform's context reads under this adapter's runtime (spec §8): the tools' names there, and where the per-turn parts arrive"
    )
  end

  # The one assembly (spec §5): the sections in order, the injections the
  # turn records, the messages the model is sent. A real turn, a trial
  # and the witness's preview all come through here (brain#41).
  def build(row, turn, text) do
    count = Config.fetch!(:brain, :transcript_messages)
    {rest, index} = turn_sections(row, turn, text)
    sections = prefix_sections(row, turn) ++ rest ++ c0_section(turn)
    keep_sections(turn, sections)

    # The inline stamps (brain#58) only under BRAIN_HISTORY_STAMPS (#59).
    zone = History.zone(turn.resident_id)

    {rows, earlier, reason} = window(turn, count)
    {sections, rows, withheld} = for_audience(turn, sections, rows)
    note_labelled(turn, sections)
    history = earlier ++ History.messages(rows, zone)

    transcript = %{
      label: "transcript",
      tokens: history |> Enum.map(&Plugins.tokens(&1.content)) |> Enum.sum(),
      reason: reason
    }

    transcript =
      if Map.get(turn, :mode) == :preview do
        transcript
      else
        Map.merge(transcript, %{
          text: messages_text(history),
          cites:
            Enum.uniq(
              for %{turn_ref: ref} <- rows,
                  is_binary(ref),
                  do: "#{row.slug}:transcript/#{turn.session_key}##{ref}"
            )
        })
      end

    injections =
      Enum.map(sections, &record_injection(&1, row.slug, Map.get(turn, :mode))) ++
        Plugins.near_misses(index, row.slug) ++ capacity_alarm(sections) ++ [transcript]

    # The opening carries its own time, as the history does (brain#58):
    # the turn's start, which is when it is captured as said. A trial's
    # prompt is no message said at a time, and goes bare, the same for
    # every model it is put to.
    said =
      if Map.get(turn, :mode) == :trial,
        do: %{},
        else: %{sent_at: Map.get(turn, :started_at) || Clock.now()}

    role = opening_role(Map.get(turn, :as, :user))

    # A wake's note is the platform's own words (brain/tools#10); her
    # witness's message is his, and goes as he wrote it.
    opening = %{
      role: role,
      content:
        History.stamp(said, zone) <>
          if(role == :system, do: words(turn, text, recalled(turn)), else: text)
    }

    # The turn's notices (a lapse, a model change, the letters from the
    # instance before, an import) are captured ahead of the opening and
    # shown to the model on this same turn, after the history: a letter
    # to the incoming instance read a turn late is read by the instance
    # after the one it was for.
    notices =
      Enum.map(
        Map.get(turn, :notices, []),
        &%{role: :system, content: words(turn, &1.content, Map.get(&1, :stored, []))}
      )

    notices =
      case surface_notice(turn) do
        nil -> notices
        notice -> notices ++ [%{role: :system, content: notice}]
      end

    # A batch's earlier messages (brain#66), each with its own time.
    batched =
      for m <- Map.get(turn, :earlier, []),
          do: %{role: :user, content: History.stamp(%{sent_at: m.sent_at}, zone) <> m.content}

    messages =
      (sections |> Enum.map(& &1.message) |> Enum.reject(&is_nil/1)) ++
        history ++
        notices ++ withheld ++ feedback_invitation(turn, injections) ++ batched ++ [opening]

    # What sat between the sections and the history, and the whole of
    # what the model was sent, fingerprinted as the sections are
    # (kumbukumbu#120).
    injections =
      injections ++
        [
          digest_of(
            "withheld",
            notices ++ withheld,
            "the withheld markers and the turn's notices, as sent"
          ),
          digest_of("context", messages, "everything the model was sent for this turn, in order")
        ]

    %{
      sections: sections,
      injections: injections,
      messages: messages,
      reach_context: reach_context(row, turn, injections, index),
      common_us: index.common_us
    }
  end

  defp reach_context(row, turn, injections, index) do
    if Map.get(turn, :mode) not in [:preview, :trial, :oracle] and
         is_binary(Map.get(turn, :turn_ref)),
       do: Toolkit.reach_context_build(row.id, row.slug, injections, index)
  end

  defp feedback_invitation(%{mode: mode, resident_id: resident_id} = turn, injections)
       when mode in [:chat, :housekeeping] do
    if Toolkit.uses_memory?(injections) and
         Oneiroi.AgathosDaimon.switch_on?(resident_id, "memory_learning"),
       do: [%{role: :system, content: words(turn, Nisaba.render_prompt!("turn_memory_feedback"))}],
       else: []
  end

  defp feedback_invitation(_turn, _injections), do: []

  # The platform's words name calls in the turn's grammar (brain/tools#10):
  # under verbs each noun call in the sections the platform writes (its
  # prompt, the build-owned AGENTS file, a runtime's notes) is written as
  # its verb call. Her identity files, past transcripts and every record
  # keep the words they were written in.
  @platform_words ["prompt", "AGENTS.md", "coder_identity", "runtime"]
  # Sections whose head is the platform's and whose lines are hers (the
  # pins, the index, the state store): the head respelled, each of her
  # lines kept as written.
  @platform_led ["pins", "index", "state"]

  defp in_grammar(sections, turn) do
    if Tools.grammar(turn) == :verbs do
      Enum.map(sections, fn
        %{label: label, message: %{content: c} = m} = s
        when label in @platform_words and is_binary(c) ->
          %{s | message: %{m | content: Tools.respell(c)}}

        %{label: label, message: %{content: c} = m} = s
        when label in @platform_led and is_binary(c) ->
          %{s | message: %{m | content: Tools.respell(c, section_records(s))}}

        s ->
          s
      end)
    else
      sections
    end
  end

  defp section_records(s) do
    pieces = for %{text: t} <- Map.get(s, :pieces) || [], is_binary(t), do: t
    pieces ++ Map.get(s, :stored, [])
  end

  # A record the words carry (a letter, a question, a post the wake
  # forwards, her letters to her next self) is left as it was written.
  defp words(turn, text, kept \\ [])

  defp words(turn, text, kept) when is_binary(text),
    do: if(Tools.grammar(turn) == :verbs, do: Tools.respell(text, kept), else: text)

  defp words(_turn, text, _kept), do: text

  # The others' words a platform-written opening carries are its recall
  # text (kumbukumbu#249), each line of them kept as written.
  defp recalled(turn) do
    case Map.get(turn, :recall) do
      text when is_binary(text) -> String.split(text, "\n")
      _none -> []
    end
  end

  @doc false
  def surface_notice(turn) do
    case Tools.surface_opened_of(turn) do
      %{notice: notice} when notice != "" -> notice
      _empty -> nil
    end
  end

  @doc false
  def surface_injection(turn) do
    case surface_notice(turn) do
      nil ->
        []

      text ->
        [
          %{
            label: "tool_surface",
            tokens: Plugins.tokens(text),
            reason: "The opened tool family surface",
            text: text,
            run: true
          }
        ]
    end
  end

  # Each piece's length and the SHA-256 of the exact words handed to the
  # model (kumbukumbu#120, #174).
  defp fingerprint(%{label: label} = section) do
    text =
      case section do
        %{message: %{content: content}} when is_binary(content) -> content
        _no_message -> ""
      end

    %{label: label, chars: String.length(text), digest: sha256(text)}
  end

  @doc false
  def record_injection(section, slug, mode \\ nil)

  def record_injection(section, _slug, :preview),
    do: Map.merge(section.injection, fingerprint(section))

  def record_injection(%{message: %{content: text}} = section, slug, _mode) do
    section.injection
    |> Map.merge(fingerprint(section))
    |> Map.merge(%{text: text, cites: Bookmarks.section_citations(section, slug)})
  end

  def record_injection(section, _slug, _mode),
    do: Map.merge(section.injection, fingerprint(section))

  defp digest_of(label, messages, reason) do
    text = messages_text(messages)
    %{label: label, tokens: 0, reason: reason, chars: String.length(text), digest: sha256(text)}
  end

  defp messages_text(messages),
    do: Enum.map_join(messages, "\n", &"#{&1.role}: #{plain(&1.content)}")

  defp sha256(text), do: :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)

  # A message's content as text: a string as itself, anything richer (an
  # attachment's parts) as its term, so the digest is stable either way.
  defp plain(content) when is_binary(content), do: content

  defp plain(content), do: inspect(content)

  # A section of pieces (kumbukumbu/domains#12: the journal by its rows, the
  # timeline and the bookmark lanes by their lines) is decided piece by
  # piece; one that carries its own labels (kumbukumbu#84) by them.
  defp assembled_name(%{pieces: pieces, label: label, message: %{content: text}})
       when is_list(pieces),
       do: {label, {:pieces, pieces}, text}

  defp assembled_name(%{labels: labels, label: label, message: %{content: text}})
       when is_list(labels),
       do: {label, labels, text}

  defp assembled_name(section), do: section.label

  # Such a section, once in her context, is in the turn's ledger by its
  # labels (kumbukumbu#84). A trial keeps nothing.
  defp note_labelled(%{mode: :trial}, _sections), do: :ok

  defp note_labelled(turn, sections) do
    for %{pieces: pieces, label: label} <- sections,
        is_list(pieces),
        do: Kumbukumbu.note_pieces(turn.resident_id, Map.get(turn, :turn_ref), label, pieces)

    for %{labels: labels, label: label, message: %{content: text}} = s <- sections,
        not is_list(Map.get(s, :pieces)),
        is_list(labels),
        do:
          Kumbukumbu.note_read_labelled(
            turn.resident_id,
            Map.get(turn, :turn_ref),
            "section/" <> label,
            label,
            labels,
            text
          )
  end

  # The words of the sections that may hold restricted material, kept for
  # the turn's disclosure review (kumbukumbu#82): a delivery its ledger
  # holds back is judged against what the turn was actually given. A
  # trial delivers nothing and keeps nothing.
  defp keep_sections(%{mode: :trial}, _sections), do: :ok

  defp keep_sections(turn, sections) do
    names = Kumbukumbu.restricted_sections()

    texts =
      for %{label: label, message: %{content: text}} <- sections,
          label in names,
          is_binary(text),
          into: %{},
          do: {label, text}

    Kumbukumbu.note_sections(turn.resident_id, Map.get(turn, :turn_ref), texts)
  end

  # A composition made for a named audience on purpose (kumbukumbu/domains
  # #10, the soft path): the oracle asked with an audience, a redo of a
  # withheld delivery. What that audience may not hear is left out of her
  # context before she composes, and one line tells her what, by citation
  # and domain, so she knows what she is not holding.
  defp for_audience(%{composed_for: %{kind: _} = audience} = turn, sections, rows) do
    kept =
      Kumbukumbu.assemble_for(
        turn.resident_id,
        turn.session_key,
        turn.turn_ref,
        audience,
        Enum.map(sections, &assembled_name/1),
        rows
      )

    note =
      case kept.withheld do
        [] ->
          []

        lines ->
          [
            %{
              role: :system,
              content:
                Nisaba.render_prompt!("audience_withheld", %{
                  audience: "#{audience.kind}:#{audience.id}",
                  lines: Enum.map_join(lines, "\n", &("- " <> &1)),
                  decision: kept.decision
                })
            }
          ]
      end

    sections =
      for s <- sections, s.label in kept.sections, do: cut(s, Map.get(kept.cut, s.label, []))

    {sections, kept.rows, note ++ guidance(audience, kept.soul_guidance)}
  end

  # An ordinary turn whose answer goes past the dyad (a house wake, a
  # succession's wake) is assembled whole (kumbukumbu/domains#16): nothing
  # is cut for its audience and no line names a withheld input. Her soul's
  # note for that audience still comes (kumbukumbu/domains#15).
  defp for_audience(%{audience: %{kind: _} = audience} = turn, sections, rows) do
    lines =
      if Enum.any?(sections, &(&1.label == "SOUL.md")),
        do: Kumbukumbu.soul_guidance(turn.resident_id, audience),
        else: []

    {sections, rows, guidance(audience, lines)}
  end

  defp for_audience(_turn, sections, rows), do: {sections, rows, []}

  # Her soul is given whole; what her annotations keep from this audience
  # is guidance, never a withhold (kumbukumbu/domains#15).
  defp guidance(_audience, []), do: []

  defp guidance(audience, lines),
    do: [
      %{
        role: :system,
        content:
          Nisaba.render_prompt!("soul_guidance", %{
            audience: "#{audience.kind}:#{audience.id}",
            lines: Enum.map_join(lines, "\n", &("- " <> &1))
          })
      }
    ]

  # The pieces this audience may not hear, cut out of their section's
  # words (kumbukumbu/domains#12): the rest of the section stays.
  defp cut(section, []), do: section

  defp cut(%{pieces: pieces, message: %{content: text} = message} = section, refs) do
    {held, kept} = Enum.split_with(pieces, &(&1.ref in refs))
    text = Enum.reduce(held, text, &String.replace(&2, &1.text <> "\n", "", global: false))
    text = Enum.reduce(held, text, &String.replace(&2, &1.text, "", global: false))
    injection = cut_injection(section.injection, refs, text)
    %{section | pieces: kept, injection: injection, message: %{message | content: text}}
  end

  defp cut_injection(inj, refs, text) do
    held = for "bookmark/" <> number <- refs, do: String.to_integer(number)
    inj = if inj[:reports], do: Map.update!(inj, :reports, &Map.drop(&1, refs)), else: inj
    inj = Map.put(inj, :tokens, Plugins.tokens(text))
    inj = if inj[:text], do: Map.put(inj, :text, text), else: inj

    inj =
      if inj[:common],
        do: Map.update!(inj, :common, &Enum.reject(&1, fn row -> row.target in refs end)),
        else: inj

    inj = if inj[:source_refs], do: Map.update!(inj, :source_refs, &(&1 -- refs)), else: inj
    if inj[:refs], do: Map.update!(inj, :refs, &(&1 -- held)), else: inj
  end

  # The transcript's window. Compacted (brain#60's `on`): the messages
  # since the session's compaction, under its summary. Truncated (`off`,
  # the default): the last `count` messages whole, and when earlier ones
  # exist, a line before them saying how many and where to read them.
  defp window(turn, count) do
    if Config.fetch!(:brain, :compaction) do
      rows = Kumbukumbu.recent(turn.resident_id, turn.session_key, count)

      {rows, [],
       "the last #{length(rows)} messages of this session since its compaction, of at most #{count}, estimated at four bytes a token"}
    else
      {rows, total} = Kumbukumbu.latest(turn.resident_id, turn.session_key, count)
      before = total - length(rows)

      earlier =
        if before > 0,
          do: [
            %{
              role: :system,
              content:
                Nisaba.render_prompt!("transcript_earlier", %{
                  before: before,
                  session: turn.session_key,
                  from: max(before - 30, 0)
                })
            }
          ],
          else: []

      {rows, earlier,
       "the last #{length(rows)} of this session's #{total} messages, whole (truncated, brain#60; no summary), estimated at four bytes a token"}
    end
  end

  # The always-loaded prefix (brain#12, #27): the prompt, the identity
  # files and the contract, the same for every turn of a session until a
  # file or the contract changes. An adapter's session gives it once, at
  # its start (`adapter_prefix/3`), so the turn's assembly is this and
  # `turn_sections/3`, in that order, and nothing else.
  def prefix_sections(row, turn) do
    # Which plugins are on is read first and outside any transaction: a
    # resident's first read records her carried-over plugins, a command
    # whose projection needs a connection of its own, so a transaction
    # held across it waited out the dispatch and read no plugins at all.
    # The database's reads then share one transaction (apsu#69); the
    # identity files' backup pins are read from the repository over HTTP
    # after it ends, never with a connection held.
    active = Plugins.active(Plugins.prefix(), turn)

    {{prompt, files}, contract, plugins} =
      Oneiroi.Scope.batch(fn ->
        {prefix(row, turn), Oneiroi.AgathosDaimon.contract_text(turn.resident_id),
         Enum.flat_map(active, & &1.sections(turn, %{}))}
      end)

    provenance = Bookmarks.identity_citations(row, turn, files)

    (section(
       "prompt",
       prompt.content,
       "the brain's prompt file with the resident's name, estimated at four bytes a token"
     ) ++
       Enum.flat_map(files, fn {name, content} ->
         section(
           name,
           "# " <> name <> "\n\n" <> content,
           "the identity file as last written (spec §6.2), estimated at four bytes a token",
           %{cites: Map.get(provenance, name, [])}
         )
       end) ++
       section(
         "contract",
         contract,
         "the dyad contract and its limits (spec §6.12, §5 P2): in the always-loaded prefix, never scored, budgeted, decayed or compacted, read fresh on this turn so a renegotiation lands on the next turn"
       ) ++ plugins)
    |> in_grammar(turn)
  end

  # What is assembled against this turn's words in this session's room:
  # where this conversation is, the index and every section after the
  # prefix, with the index itself for its near-misses.
  def turn_sections(row, turn, text) do
    # Every lane that reads the turn's words for memory (the paragraphs,
    # the madeleine, the character lane) reads its recall text alone
    # (kumbukumbu#251); the opening itself is sent whole.
    text = recall_text(turn, text)
    ranked = Oneiroi.AgathosDaimon.switch_on?(turn.resident_id, "ranked_memory")
    active = Plugins.active(Plugins.layout(), turn)
    enabled = common_enabled?(ranked, active)
    opening = memory_query(turn, text, enabled)
    vector = opening.whole
    # The timeline only reads: its reads share one transaction (apsu#69).
    timeline =
      if Plugins.Timeline in active,
        do: Oneiroi.Scope.batch(fn -> Plugins.timeline_sections(turn, %{}) end),
        else: []

    {us, index} =
      :timer.tc(fn ->
        memory_index(turn, row.slug, text, opening, ranked, active, timeline)
      end)

    {session, _count} = session_of(turn)
    summary = session && session.summary
    ctx = %{text: text, vector: vector, index: index, session: session}

    # The slots in their order (brain#68): each a plugin, save the two
    # sealed sections that sit among them, where this conversation is
    # and a compaction summary.
    sections =
      active
      |> Enum.flat_map(fn
        Plugins.Timeline ->
          timeline

        :where ->
          where_section(turn, session) ++ domain_section(turn, session)

        :summary ->
          section(
            "summary",
            summary && Config.fetch!(:brain, :compaction) && @summary_header <> summary,
            "the compaction summary, machine-state in the machinery's register and never the resident's words (spec §5, §1.13), covering this session through store sequence #{session && session.compacted_through}"
          )

        plugin ->
          Plugins.sections(plugin, turn, ctx)
      end)

    timing =
      if match?(%{private: false}, session) and Map.get(turn, :sealed) in [nil, []] and
           Map.has_key?(index, :common),
         do: us

    {sections, index} = recheck(turn, sections, index)
    sections = in_grammar(sections, turn)
    index = Map.put(index, :common_us, timing)
    citation_sections(turn, sections, index)
  end

  # A face is not a traversal source. Only the bookmarks shown are read
  # for their citations (kumbukumbu/retrieval#7), and with none among
  # them there are no endpoints or pins to check.
  defp citation_sections(turn, sections, index),
    do: {with_citation_arrivals(turn, sections, Map.get(index, :reports, %{})), index}

  # A plugin may have run between selection and rendering. Drop a stale
  # allocation whole so reasons, traversal and spending cannot describe a
  # record the receiving turn no longer gets.
  def recheck(turn, sections, index) do
    id = turn.resident_id
    {house, index} = Map.pop(index, :house_turn)

    rows =
      if Map.has_key?(index, :common),
        do: index.common ++ index.draws ++ index.near_misses,
        else: []

    # Every record the rows and carried pieces name, and every endpoint of
    # their routes, read in one batch and decided in one audience decision
    # (kumbukumbu#198's budget): never a read or a decision per record.
    pieces =
      for %{label: l, pieces: [_ | _] = ps} <- sections, l in @refreshed, p <- ps, do: p.ref

    keys =
      Enum.flat_map(rows, &[row_key(&1) | Kumbukumbu.common_recall_route_endpoints(&1.origins)])

    # The metadata reads batch their own database reads and make their
    # repository reads with no connection held; the decision's reads
    # share one transaction (apsu#69).
    # House targets come from the turn's one load of the house, read again
    # only if the house's head has moved since (seshat/household#4).
    {houses, others} = Enum.split_with(keys ++ pieces, &String.starts_with?(&1, "house/"))

    metas =
      Map.merge(
        Kumbukumbu.common_recall_metadata_many(id, others),
        house_metas(id, house, houses)
      )

    allowed =
      Oneiroi.Scope.batch(fn ->
        room = Kumbukumbu.domain_now(id, turn.session_key)
        Kumbukumbu.common_recall_permitted_keys(id, metas, room)
      end)

    sections = Enum.map(sections, &refresh_pieces(&1, metas, allowed))

    if Enum.all?(rows, &fresh?(&1, metas, allowed)) do
      {sections, index}
    else
      {Enum.reject(sections, &(&1.label in ~w(index exploration))),
       Map.merge(index, %{
         common: [],
         draws: [],
         near_misses: [],
         scored: [],
         semantic: false,
         reports: %{}
       })}
    end
  end

  defp house_metas(_id, _house, []), do: %{}
  defp house_metas(id, nil, houses), do: Kumbukumbu.common_recall_metadata_many(id, houses)

  defp house_metas(_id, house, houses),
    do: Seshat.house_metadata(Seshat.house_recheck(house), houses)

  defp row_key(row), do: if(row.lineage, do: "lineage:" <> row.lineage, else: row.target)

  defp fresh?(row, metas, allowed) do
    key = row_key(row)
    meta = metas[key]

    meta != nil and Map.get(meta, :target, row.target) == row.target and
      MapSet.member?(allowed, key) and
      Enum.all?(
        Kumbukumbu.common_recall_route_endpoints(row.origins),
        &MapSet.member?(allowed, &1)
      )
  end

  defp refresh_pieces(%{label: label, pieces: pieces} = section, metas, allowed)
       when label in @refreshed and is_list(pieces) do
    pieces = Enum.map(pieces, &refresh_piece(&1, metas, allowed))

    denied = for p <- pieces, p[:revoked] || %{"kind" => "private"} in p.labels, do: p.ref
    cut(%{section | pieces: pieces}, denied)
  end

  defp refresh_pieces(section, _, _), do: section

  defp refresh_piece(piece, metas, allowed) do
    case metas[piece.ref] do
      %{labels: current} when current != piece.labels ->
        if MapSet.member?(allowed, piece.ref),
          do: %{piece | labels: Enum.uniq(current ++ piece.labels)},
          else: Map.put(piece, :revoked, true)

      _ ->
        piece
    end
  end

  defp common_enabled?(ranked, active),
    do: ranked and Plugins.Index in active and Kumbukumbu.common_recall_limits().ranked.lines > 0

  defp memory_index(turn, slug, text, opening, ranked, active, timeline) do
    carried = for section <- timeline, p <- section.pieces, do: p.ref

    cond do
      Plugins.Index not in active or Kumbukumbu.common_recall_limits().ranked.lines == 0 ->
        base =
          Kumbukumbu.ranked_index(
            turn.resident_id,
            turn.session_key,
            if(ranked, do: opening.whole),
            # Faces work in her own context, and only a composition made
            # for a named audience is not (kumbukumbu/domains#16).
            Map.get(turn, :composed_for),
            Map.get(turn, :mode),
            # The exploration's draw is sampled in the query by this seed
            # (kumbukumbu/retrieval#7); a turn may name its own.
            Map.get(turn, :recall_seed)
          )

        if Plugins.Index in active, do: base, else: %{base | near_misses: []}

      Enum.any?(opening.queries, &elem(&1, 1)) ->
        Plugins.recall(turn, slug, text, opening, carried)

      true ->
        Oneiroi.Scope.batch(fn -> Plugins.recency(turn, carried) end)
    end
  end

  # Follow the common-memory lines that survived plugin selection.
  @citation_sources ["index", "exploration"]
  @carried_bookmarks ["timeline", "madeleine"]

  defp with_citation_arrivals(%{mode: mode}, sections, _reports) when mode in [:trial, :oracle],
    do: sections

  defp with_citation_arrivals(turn, sections, reports) do
    {before, rest} = Enum.split_while(sections, &(&1.label not in @citation_sources))
    {retrieved, after_retrieval} = Enum.split_while(rest, &(&1.label in @citation_sources))

    case retrieved do
      [] ->
        sections

      [first | others] ->
        carried = fn -> bookmark_refs(sections, @carried_bookmarks) ++ citation_pins(turn) end

        sources =
          bookmark_refs(retrieved, @citation_sources)
          |> Enum.reject(&Map.has_key?(reports, "bookmark/#{&1}"))

        # Cut only for a composition made for a named audience on
        # purpose (kumbukumbu/domains#16), never for an ordinary turn's.
        audience = Map.get(turn, :composed_for)

        case Kumbukumbu.citation_arrivals(
               turn.resident_id,
               turn.session_key,
               sources,
               carried,
               audience
             ) do
          nil ->
            sections

          arrivals ->
            first = with_citation_evidence(first, arrivals, turn.mode)

            before ++ [first | others] ++ citation_section(turn, arrivals) ++ after_retrieval
        end
    end
  end

  defp with_citation_evidence(first, _arrivals, :preview), do: first

  defp with_citation_evidence(first, arrivals, _mode) do
    update_in(
      first.injection,
      &Map.merge(&1, %{citation_run: arrivals.run, citation_paths: arrivals.citation_paths})
    )
  end

  defp bookmark_refs(sections, labels) do
    for %{label: label, injection: injection} <- sections,
        label in labels,
        number <- Map.get(injection, :refs, []),
        uniq: true,
        do: number
  end

  defp citation_pins(turn) do
    if Plugins.Pins in Plugins.active(Plugins.prefix(), turn) do
      turn.resident_id
      |> Kumbukumbu.pins(turn.session_key)
      |> Enum.map(& &1.number)
    else
      []
    end
  end

  defp citation_section(turn, arrivals) do
    arrivals.label
    |> section(arrivals.text, arrivals.reason, %{refs: arrivals.refs})
    |> Plugins.put_pieces(
      Plugins.piece_bookmarks(turn.resident_id, Plugins.numbered_lines(arrivals.text))
    )
  end

  # The domain this conversation is in now (P23-R1, kumbukumbu#72), so
  # she never answers inside a line she cannot see: named while it is
  # one, silent in the common room.
  defp domain_section(%{mode: :trial}, _session), do: []

  defp domain_section(%{mode: :oracle}, _session), do: []

  defp domain_section(_turn, nil), do: []

  defp domain_section(turn, session) do
    case Kumbukumbu.domain_now(turn.resident_id, session.key) do
      nil ->
        []

      %{person: person, domain: domain} ->
        section(
          "domain",
          Nisaba.render_prompt!("domain_now", %{
            domain: domain,
            whose: whose(turn, person),
            covers: covers(turn.resident_id, person, domain)
          }),
          "the domain this conversation is in now (kumbukumbu#72): #{domain}, as last named"
        )
    end
  end

  # What the domain covers, where its agreement says (agathos-daimon#62).
  defp covers(resident_id, person, domain) do
    case Oneiroi.AgathosDaimon.domain_descriptions(resident_id)[{person, domain}] do
      nil -> ""
      text -> " It covers: #{text}"
    end
  end

  defp whose(turn, "resident:" <> id) when id == turn.resident_id, do: "your own life"

  defp whose(turn, "account:" <> id) do
    case Oneiroi.AgathosDaimon.fetch(turn.resident_id) do
      {:ok, %{account_id: ^id}} -> "your witness's life"
      _other -> "another person's life"
    end
  end

  defp whose(_turn, _person), do: "another's life"

  # C0, rendered at her freeze, for a succession's trial (janus#13): the
  # fork's memory holds her life, never her choosing.
  defp c0_section(%{mode: :trial, c0: bundle}) when is_binary(bundle) and bundle != "",
    do:
      section(
        "c0",
        Nisaba.render_prompt!("succession_c0", %{bundle: bundle}),
        "C0 (janus#13): what she chose as what matters, frozen before any candidate was asked, rendered whole"
      )

  defp c0_section(_turn), do: []

  defp where_section(%{mode: :trial}, _session), do: []

  defp where_section(%{mode: :oracle}, _session), do: []

  defp where_section(turn, %{kind: "adapter"} = session) do
    others = Enum.reject(Kumbukumbu.open_now(turn.resident_id), &(&1.key == session.key))
    runtime = Kumbukumbu.runtime_name(session.runtime, session.adapter)

    section(
      "where",
      Nisaba.render_prompt!("where_adapter", %{
        runtime: runtime,
        folder: folder_phrase(session.label),
        open: open_line(others, session),
        turn: turn.turn_ref
      }),
      "where this conversation is (kumbukumbu#42): #{runtime}, the folder by its base name, #{length(others)} other conversations open now by name alone, and this turn's ref for the memory tools"
    )
  end

  defp where_section(turn, %{kind: "main"} = session) do
    others =
      turn.resident_id
      |> Kumbukumbu.open_now()
      |> Enum.reject(&(&1.key == session.key or &1.kind == "main"))

    if others == [],
      do: [],
      else:
        section(
          "where",
          Nisaba.render_prompt!("where_chat", %{open: open_list(others, session)}),
          "the other conversations open now (kumbukumbu#42): #{length(others)}, by runtime and folder base name alone, none of their words"
        )
  end

  defp where_section(_turn, _session), do: []

  defp folder_phrase(nil), do: "in a folder it did not name"

  defp folder_phrase(label), do: "in the folder #{label}"

  defp open_line([], _session), do: "Nothing else is open right now."

  defp open_line(others, session),
    do: "Open right now besides this one: #{open_list(others, session)}."

  defp open_list(others, session) do
    now = Clock.now()

    Enum.map_join(others, "; ", fn o ->
      name =
        if o.kind == "main",
          do: "your Oneiroi chat",
          else: "#{Kumbukumbu.runtime_name(o.runtime, o.adapter)} #{folder_phrase(o.label)}"

      same =
        if o.kind != "main" and o.label != nil and o.label == session.label,
          do: ", another conversation in this same folder",
          else: ""

      "#{name}#{same} (#{when_line(o, now)})"
    end)
  end

  defp when_line(%{in_flight: true}, _now), do: "a turn in flight"

  defp when_line(%{last_at: at}, now) do
    case div(max(DateTime.diff(now, at, :second), 0), 60) do
      0 -> "last spoken in under a minute ago"
      1 -> "last spoken in a minute ago"
      n -> "last spoken in #{n} minutes ago"
    end
  end

  # The capacity alarm (spec §5, P9): the always-loaded prefix (the
  # prompt, the identity files, the contract) against the model's window,
  # flagged on the turn at the configured share. A successful write is
  # not an arrival, and a tail the model never loads tells nobody.
  # The file names are read at the call: a module attribute would make
  # the resident system a compile-time dependency of the brain, which
  # the compile-connected ratchet refuses.
  def capacity_alarm(sections) do
    limit = Config.fetch!(:brain, :context_tokens)
    percent = Config.fetch!(:brain, :capacity_alarm_percent)
    prefix = ["prompt", "contract", "AGENTS.md" | Oneiroi.AgathosDaimon.identity_files()]

    used =
      sections
      |> Enum.filter(&(&1.label in prefix))
      |> Enum.map(& &1.injection.tokens)
      |> Enum.sum()

    if used * 100 >= percent * limit do
      Logger.warning("brain prefix at #{used} of #{limit} tokens, over the #{percent}% alarm")

      [
        %{
          label: "capacity",
          tokens: used,
          reason:
            "the always-loaded prefix is #{used} tokens of a #{limit}-token window, at or over the #{percent}% alarm (spec §5, P9): the identity files or the contract need trimming before the tail stops arriving"
        }
      ]
    else
      []
    end
  end

  @doc """
  The words a turn's recall reads (kumbukumbu#251): the text its opening
  named, its parts joined when it named them in parts (each read as a
  batch of its own), nothing for an opening that named none, or the
  opening's words whole.
  """
  def recall_text(turn, text) do
    case Map.get(turn, :recall) do
      nil -> text
      :none -> ""
      words when is_binary(words) -> words
      parts when is_list(parts) -> Enum.join(parts, "\n\n")
    end
  end

  @doc false

  def opening_role(:note), do: :system

  def opening_role(_as), do: :user

  # The madeleine (spec §6.3, P10): one adjacent, unheard bookmark for
  # the turn's words, with the resident's actor for the embedding; a
  # turn without one (the assembly read in a test) asks nothing.
  # The turn's words as a vector (kumbukumbu#46): none in a preview,
  # which calls no model; a trial's bills as the trial's reads do.
  defp memory_query(%{mode: :preview}, _text, _enabled), do: %{whole: nil, queries: []}

  defp memory_query(%{mode: :trial} = turn, text, enabled) do
    {actor, opts} = Map.pop!(trial_reads(turn), :actor)
    opening(turn, text, actor, enabled, Map.to_list(opts))
  end

  defp memory_query(%{resident: %Oneiroi.Actor{} = actor} = turn, text, enabled),
    do: opening(turn, text, actor, enabled, [])

  defp memory_query(_turn, _text, _enabled), do: %{whole: nil, queries: []}

  defp opening(turn, text, actor, enabled, opts) do
    case Kumbukumbu.memory_query(turn.resident_id, text, actor, [paragraphs: enabled] ++ opts) do
      %{queries: _} = result -> result
      vector -> %{whole: vector, queries: []}
    end
  end

  # The month after first contact (spec §6.2): the resident is told its
  # seed is still settling and proposals are presumed welcome; a line in
  # the prompt and never a gate.
  defp formation(%{formation_until: %DateTime{} = until} = row) do
    if DateTime.compare(Clock.now(), until) == :lt,
      do:
        " Your seed is still settling: until #{AgathosDaimon.local_day(row_zone(row), until)} your witness's proposals are presumed welcome unless they cross what your seed itself holds; you still decide each one.",
      else: ""
  end

  defp formation(_row), do: ""

  defp row_zone(%{timezone: zone}) when is_binary(zone), do: zone

  defp row_zone(_row), do: "Etc/UTC"

  # A fixture (spec §12, P40; brain#36) is machinery: its own short
  # prompt with no person-first lines, no formation month and no
  # identity files, AGENTS.md included, because each of those addresses
  # a person and a fixture is not one.
  defp prefix(%{kind: "fixture"} = row, _turn),
    do: {Nisaba.prompt_message("fixture_brain", %{name: row.name}), []}

  defp prefix(row, turn) do
    {Nisaba.prompt_message("brain", %{
       name: row.name,
       formation: formation(row),
       stamps: History.stamps_line()
     }), Oneiroi.AgathosDaimon.identity_context(turn.resident_id)}
  end

  defp session_of(turn) do
    case Kumbukumbu.uncompacted(turn.resident_id, turn.session_key) do
      {:ok, session, count} -> {session, count}
      _other -> {nil, 0}
    end
  end
end
