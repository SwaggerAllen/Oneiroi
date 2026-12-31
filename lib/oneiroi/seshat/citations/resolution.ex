defmodule Oneiroi.Seshat.Citations.Resolution do
  @moduledoc """
  Resolving and following one citation for one reader (seshat#145,
  #146, #147, #151, #152): what the reader learns, and nothing more.

  **The reader.** A resident (`%{id, slug}` or her actor) or a witness
  (his actor). A citation's scope is read against the reader: her own
  slug is hers, and she resolves all of it; a resident her witness
  witnesses is resolved for him under the agreement (a private,
  unshared session is "private to her"); a housemate's slug resolves
  only through the commits she published to the house (seshat#85), never
  her working copy; any other slug is "unknown scope", whether or not a
  resident holds it. A house resolves for its members under its read and
  visibility rules, a succession's workspace for its roster, code
  through the pull requests' port (`Oneiroi.Seshat.Citations.Code`), another
  server never.

  **Following.** A document opens at its lineage's current bytes and
  path; a pin only says which version was cited, with "cited at <pin>;
  changed since; @<pin> reads the cited version" when the lineage changed
  since. The pinned read (`pinned: true`) gives the lineage's bytes at
  the pin, from the path it had then: the only way old bytes are read
  here. A pinned house thread opens as it stands, saying how many
  replies came since. Code opens at its pin. An outside source opens its
  latest copy, saying when it was refetched since the citation.

  **The answer.** `{:ok, followed}`, `followed` a map of `label`,
  `notices` (each `%{reason, words}`, the reason one of
  `Oneiroi.Seshat.Citations.Reasons.all/0`), `opens` (where the target is now:
  `scope`, `kind`, `path`, and `commit`, `session` or `turn` where they
  apply) and `content` (the pinned read's bytes, else nil); or
  `{:unresolved, %{reason, words}}`. Every reason's words are
  `Reasons.words/2`'s; the few `reason: nil` answers are words the closed
  list does not name (a record kind's missing row, a session that is not
  there, an unknown outside source, a registered document whose file is
  gone, a malformed citation the grammar names otherwise).
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Ethos
  alias Oneiroi.Eunomia
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.Binding
  alias Oneiroi.Seshat.Citations.CorrespondenceTargets
  alias Oneiroi.Seshat.Citations.DecisionTargets
  alias Oneiroi.Seshat.Citations.HouseholdPort
  alias Oneiroi.Seshat.Citations.LetterTargets
  alias Oneiroi.Seshat.Citations.LibraryPort
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Citations.QueueTargets
  alias Oneiroi.Seshat.Citations.Reasons
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.Seshat.Citations.ReplyTargets
  alias Oneiroi.Seshat.Citations.SectionTargets
  alias Oneiroi.Seshat.Citations.SourcesPort
  alias Oneiroi.Seshat.Citations.TaskMove
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  defp library, do: LibraryPort.impl()
  defp sources, do: SourcesPort.impl()
  defp household, do: HouseholdPort.impl()

  @records ~w(bookmark habit seed soul state commitment position prediction date figure)
  # The targets apsu#70 added: a letter and a letter to her next self
  # (kumbukumbu#173), a queue's task, step and question (sunna#223).
  @letters ~w(letter self_letter)
  @queue_kinds ~w(task step question)
  # The targets apsu#71 added: an outside message and a drafted reply
  # (xenia#25).
  @correspondence ~w(message reply_draft)

  @type notice :: %{reason: Reasons.reason(), words: String.t()}
  @type followed :: %{
          label: String.t(),
          notices: [notice()],
          opens: map(),
          content: String.t() | nil
        }
  @type unresolved :: %{reason: Reasons.reason() | nil, words: String.t()}
  @type result :: {:ok, followed()} | {:unresolved, unresolved()}

  # ---- the reader ----

  @doc """
  A reader from a resident (`%{id, slug}`, her actor) or a witness's
  actor: `%{actor, own}`, `own` her `%{id, slug}` for a resident.
  """
  @spec reader(map() | Actor.t()) :: map()
  def reader(%{actor: %Actor{}, own: _} = reader), do: reader

  def reader(%Actor{kind: :resident, id: id} = actor) do
    case AgathosDaimon.fetch(id) do
      {:ok, r} -> %{actor: actor, own: %{id: id, slug: r.slug}}
      _gone -> %{actor: actor, own: nil}
    end
  end

  def reader(%Actor{} = actor), do: %{actor: actor, own: nil}

  def reader(%{id: id, slug: slug}),
    do: %{actor: Actor.new(:resident, id), own: %{id: id, slug: slug}}

  # Whose a slug is to this reader: hers, a resident her witness reads,
  # a housemate, or unknown (never told apart from a slug nobody holds).
  defp relation(%{own: %{slug: slug} = own}, slug), do: {:own, own}

  defp relation(%{actor: %Actor{kind: :witness, id: account}} = reader, slug) do
    found =
      Enum.find_value(Gaia.witnessed_residents(account), fn id ->
        case AgathosDaimon.fetch(id) do
          {:ok, %{slug: ^slug}} -> %{id: id, slug: slug}
          _other -> nil
        end
      end)

    if found, do: {:witness, found}, else: housemate(reader, slug)
  end

  defp relation(reader, slug), do: housemate(reader, slug)

  defp housemate(%{actor: actor}, slug) do
    case household().housemate(actor, slug) do
      {:ok, owner} -> {:housemate, owner}
      :none -> :unknown
    end
  end

  # ---- following ----

  @doc """
  Follows one citation (an occurrence as the grammar reads it, with its
  stored `binding` and `moment` when it has them) for a reader.
  `pinned: true` asks for the explicit read at the pin. See the
  moduledoc for the answer.
  """
  @spec follow(map() | Actor.t(), map(), keyword()) :: result()
  def follow(reader, citation, opts \\ []) do
    reader = reader(reader)

    case citation do
      %{server: server} when is_binary(server) ->
        if server == Config.fetch!(:apsu, :server_name),
          do: here(reader, citation, opts),
          else: reason(:unreachable_server)

      _short ->
        here(reader, citation, opts)
    end
  end

  @doc """
  A followed citation in one line, its notices after its label:
  `<label> (<notice>; <notice>)`; what a footnote and a reference row
  carry.
  """
  @spec line(followed()) :: String.t()
  def line(%{label: label, notices: []}), do: label

  def line(%{label: label, notices: notices}),
    do: "#{label} (#{Enum.map_join(notices, "; ", &notice_text/1)})"

  defp notice_text(%{words: words, to: to}), do: "#{words}, moved to #{to}"
  defp notice_text(%{words: words}), do: words

  @doc "Whether `<her slug>:<kind>/<ref>` resolves for her now (the records port, kumbukumbu#127)."
  @spec resolves?(String.t(), String.t(), String.t()) :: boolean()
  def resolves?(resident_id, kind, ref) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, r} ->
        match?(
          {:ok, _},
          own(
            reader(%{id: resident_id, slug: r.slug}),
            own_of(r),
            %{kind: kind, ref: ref, anchor: nil},
            [],
            :own
          )
        )

      _gone ->
        false
    end
  end

  defp own_of(r), do: %{id: r.id, slug: r.slug}

  defp here(_reader, %{malformed: malformed}, _opts) when is_binary(malformed) do
    cond do
      malformed == Reasons.words(:malformed_pin) -> reason(:malformed_pin)
      malformed == Reasons.words(:malformed_ref) -> reason(:malformed_ref)
      true -> {:unresolved, %{reason: nil, words: malformed}}
    end
  end

  # A house task's short form (apsu#92): the house the caller named, or
  # the reader's own.
  defp here(reader, %{spelling: :short_task, scope: "house/" <> house} = c, opts),
    do: QueueTargets.follow(reader, c, opts, {:house, house})

  defp here(reader, %{spelling: :short_task} = c, opts),
    do: QueueTargets.follow(reader, c, opts, :own_house)

  defp here(reader, %{form: :code, kind: "decision"} = c, opts),
    do: DecisionTargets.follow(c, account_of(reader), opts)

  defp here(reader, %{form: :code, kind: "section"} = c, opts),
    do: SectionTargets.follow(c, account_of(reader), opts)

  defp here(reader, %{form: :code} = c, opts), do: code(reader, c, opts)

  defp here(reader, %{slug: "house/" <> house, kind: kind} = c, opts)
       when kind in @queue_kinds,
       do: QueueTargets.follow(reader, c, opts, {:house, house})

  defp here(reader, %{slug: "succession/" <> name, kind: kind} = c, opts)
       when kind in @queue_kinds,
       do: QueueTargets.follow(reader, c, opts, {:succession, name})

  defp here(reader, %{slug: "house/" <> house, kind: "thread"} = c, opts) do
    if ReplyTargets.reply?(c.ref),
      do: ReplyTargets.house(reader, c, opts, house),
      else: shared(reader, c, opts, {:house, house})
  end

  defp here(reader, %{slug: "house/" <> house} = c, opts),
    do: shared(reader, c, opts, {:house, house})

  defp here(reader, %{slug: "succession/" <> name} = c, opts),
    do: shared(reader, c, opts, {:succession, name})

  defp here(reader, %{slug: slug} = c, opts) do
    case relation(reader, slug) do
      {:own, r} -> own(reader, r, c, opts, :own)
      {:witness, r} -> own(reader, r, c, opts, :witness)
      {:housemate, owner} -> housemates(reader, owner, c, opts)
      :unknown -> reason(:unknown_scope)
    end
  end

  # ---- her own scope (and her witness's reading of it) ----

  defp noun(r, c, view, room) do
    ref = c.kind <> "/" <> c.ref

    # The entries the citation names, with what they depend on and what
    # links to them, so the doc reads as the whole book gives it (seshat/library#2).
    {docs, _} = library().noun_book_named(r.id, view, room, [ref], true)

    case Enum.find(docs, &names_ref?(&1, ref)) do
      nil -> unnamed(:missing_row, kind: c.kind, ref: c.ref)
      doc -> noun_doc(r, c, doc)
    end
  end

  defp names_ref?(d, ref) do
    ref in d.sides or
      Enum.any?(d.history, fn e ->
        e["id"] == ref or (e["portrait"] && e["portrait"] in [ref, ref <> ".md"])
      end)
  end

  defp noun_doc(r, c, doc) do
    merge = Enum.find(Enum.reverse(doc.history), &(&1["op"] == "merge"))

    label =
      doc.name <>
        if(doc.retired, do: " (retired)", else: "") <>
        if(length(doc.sides) > 1,
          do: " (merged #{merge["recorded"]} by #{merge["actor"]})",
          else: ""
        )

    opens = opens(r.slug, "noun", nil, ref: doc.noun)

    case c.kind == "noun" && c.anchor && library().event_occurrence(r.id, doc, c.anchor) do
      # An occurrence of an event, read whole as this reader reaches it
      # (kumbukumbu/memory#14); one it does not reach opens the event
      # as it sees it, with no occurrence and no date (kumbukumbu/memory#19).
      %{} = occ ->
        label =
          label <>
            " · " <> occ.time <> " · " <> occ.due <> if(occ.joined, do: " · joined", else: "")

        ok(label, opens, [], Jason.encode!(occ, pretty: true))

      _ ->
        ok(label, opens, [], Jason.encode!(doc, pretty: true))
    end
  end

  defp own(reader, r, %{kind: kind} = c, opts, how)
       when kind in ~w(noun observation alias statement candidate portraits) do
    view = if how == :witness, do: {:witness, reader.actor.id}, else: opts[:audience] || :resident
    noun(r, c, view, opts[:annotation_room] || [])
  end

  defp own(reader, r, %{kind: "root", ref: name, anchor: key, pin: nil}, _opts, how)
       when name in ["STATE", "STATE.md"] and is_binary(key),
       do: record(reader, r, "state", key, how)

  defp own(reader, r, %{kind: "transcript"} = c, opts, how),
    do: transcript(reader, r, c, how, opts)

  defp own(_reader, r, %{kind: kind} = c, opts, _how) when kind in ["web", "doc"],
    do: external(r, c, opts)

  defp own(reader, r, %{kind: kind} = c, opts, how) when kind in @letters,
    do: LetterTargets.own(reader, r, c, opts, how)

  defp own(reader, r, %{kind: kind} = c, opts, how) when kind in @correspondence,
    do: CorrespondenceTargets.own(reader, r, c, opts, how)

  defp own(reader, r, %{kind: "thread", ref: ref} = c, opts, how) do
    if ReplyTargets.reply?(ref),
      do: ReplyTargets.own(reader, r, c, opts, how),
      else: document(r, c, opts)
  end

  # A replaced position asked for by its pin reads as history (case 6 of
  # kumbukumbu's whole-record cases): labelled historical.
  defp own(_reader, r, %{kind: "position"} = c, opts, _how),
    do: position(r, anchored(c), opts[:pinned] == true)

  defp own(reader, r, %{kind: kind} = c, _opts, how) when kind in @records,
    do: record(reader, r, kind, anchored(c), how)

  defp own(_reader, r, %{kind: kind, ref: ref} = c, opts, _how)
       when kind in ["journal", "scenes"] do
    case String.split(ref, "/") do
      [day, n] when byte_size(day) == 10 ->
        if c[:pin],
          do: reason(:no_such_revision, path: ref, pin: c.pin),
          else: day_row(r, kind, day, n)

      _ ->
        document(r, c, opts)
    end
  end

  # A folder at a commit (seshat/citations#2): its listing there, each
  # file's path, title and size, every one opening at the same commit.
  defp own(_reader, r, %{kind: "folder", ref: ref} = c, _opts, _how) do
    folder = String.trim_trailing(ref, "/")
    repo = {:resident, r.id}

    with {:ok, commit} when is_binary(commit) <- folder_commit(repo, c[:pin]),
         {:ok, snapshot} <- SimaQian.repo_snapshot_at(repo, commit) do
      listed(r, repo, folder, commit, SimaQian.repo_under(snapshot, folder <> "/"), c[:pin])
    else
      {:error, %{kind: :sima_qian_repos_ambiguous}} -> reason(:ambiguous_commit)
      _none -> reason(:no_such_commit)
    end
  end

  defp own(_reader, r, c, opts, _how), do: document(r, c, opts)

  defp listed(_r, _repo, folder, commit, [], pin),
    do: reason(:no_such_revision, path: folder <> "/", pin: pin || commit)

  defp listed(r, repo, folder, commit, paths, _pin) do
    texts = SimaQian.repo_texts_at(repo, commit, paths)

    listing =
      Enum.map_join(paths, "\n", fn path ->
        text = Map.get(texts, path, "")
        "- #{path} · #{file_title(path, text)} · #{byte_size(text)} bytes"
      end)

    ok(
      "#{folder}/ at #{String.slice(commit, 0, 12)} (#{length(paths)} files)",
      opens(r.slug, "folder", folder <> "/", commit: commit),
      [],
      listing
    )
  end

  # A listed file's title (as `Service.title/2` reads one, which names this
  # module): its frontmatter's, else its first heading, else its name.
  defp file_title(path, text) do
    front = Regex.run(~r/\A---\r?\n(?:.*\n)*?title:\s*(.+?)\s*\r?\n(?:.*\n)*?---/, text)

    cond do
      front -> List.last(front)
      heading = Regex.run(~r/^#\s+(.+)$/m, text) -> heading |> List.last() |> String.trim()
      true -> path |> Path.basename() |> Path.rootname()
    end
  end

  defp folder_commit(repo, nil), do: SimaQian.repo_head(repo)
  defp folder_commit(repo, pin), do: SimaQian.repo_resolve(repo, pin)

  defp day_row(r, kind, day, n) do
    ref = "#{day}/#{n}"

    case Enum.find(day_rows(r, kind, day, n), &(to_string(&1.number) == n)) do
      nil ->
        unnamed(:missing_row, kind: kind, ref: ref)

      row ->
        labels = day_labels(r.id, kind, row)

        content =
          if kind == "journal",
            do: row.text,
            else: "#{row.title} (#{row.from_turn}–#{row.to_turn})\n#{row.summary}"

        ok(
          "#{kind}/#{ref}",
          opens(r.slug, kind, Ref.document_path(kind, day), ref: ref, labels: labels),
          [],
          content
        )
    end
  end

  # The one row by its day and number, never the day whole: a day's
  # rows grow with the corpus (kumbukumbu/retrieval#7).
  defp day_rows(r, kind, day, n) do
    case Integer.parse(n) do
      {number, ""} -> Scope.resident(r.id, fn -> rows_at(r.id, kind, [{day, number}]) end)
      _ -> []
    end
  end

  defp rows_at(id, "journal", keys), do: Tables.journal_entries_at(id, keys)
  defp rows_at(id, _scenes, keys), do: Tables.scenes_at(id, keys)

  defp day_labels(id, "scenes", row) do
    Kumbukumbu.common_recall_scene_labels(id, [row])[{row.from_turn, row.to_turn}]
  end

  defp day_labels(id, "journal", row) do
    inherited = Kumbukumbu.common_recall_labels(id, [row.turn_ref])[row.turn_ref]
    Enum.uniq(List.wrap(row.labels) ++ List.wrap(inherited))
  end

  defp anchored(%{anchor: anchor} = c) when is_binary(anchor), do: Ref.anchored(c)
  defp anchored(c), do: c.ref

  # ---- records ----

  defp record(_reader, r, "bookmark", ref, how) do
    with {:ok, number} <- integer(ref),
         {:ok, b, _span} <- Kumbukumbu.bookmark(r.id, number) do
      if how == :witness and private_bookmark?(r.id, b),
        do: reason(:private_to_her),
        else: ok(b.line, opens(r.slug, "bookmark", nil, ref: ref))
    else
      _other -> unnamed(:missing_row, kind: "bookmark", ref: ref)
    end
  end

  defp record(_reader, r, "habit", ref, _how) do
    with {:ok, number} <- integer(ref),
         %{} = h <- Enum.find(Ethos.habits(r.id), &(&1.number == number)) do
      ok("#{h.name} (#{h.stance})", opens(r.slug, "habit", nil, ref: ref))
    else
      _other -> unnamed(:missing_row, kind: "habit", ref: ref)
    end
  end

  defp record(_reader, r, "seed", ref, _how) do
    with {:ok, number} <- integer(ref),
         %{} = s <- Enum.find(Ethos.seeds(r.id), &(&1.number == number)) do
      ok("#{s.text} (#{s.state})", opens(r.slug, "seed", nil, ref: ref))
    else
      _other -> unnamed(:missing_row, kind: "seed", ref: ref)
    end
  end

  defp record(_reader, r, "soul", ref, _how) do
    with {:ok, number} <- integer(ref),
         %{} = l <- Enum.find(AgathosDaimon.soul_lines(r.id), &(&1.number == number)) do
      ok(l.text, opens(r.slug, "soul", nil, ref: ref))
    else
      _other -> unnamed(:missing_row, kind: "soul line", ref: ref)
    end
  end

  defp record(_reader, r, "commitment", ref, _how) do
    with {:ok, number} <- integer(ref),
         %{} = c <- Enum.find(Ethos.commitments(r.id), &(&1.number == number)) do
      ok("#{c.text} (to #{c.to}, #{c.state})", opens(r.slug, "commitment", nil, ref: ref))
    else
      _other -> unnamed(:missing_row, kind: "commitment", ref: ref)
    end
  end

  defp record(_reader, r, "state", key, _how) do
    case Enum.find(AgathosDaimon.state_lines(r.id), &(&1.key == key)) do
      nil ->
        unnamed(:missing_row, kind: "state", ref: key)

      line ->
        ok(
          "#{line.text} (verified #{line.verified_at})",
          opens(r.slug, "state", nil, ref: key),
          [],
          line.text
        )
    end
  end

  defp record(_reader, r, "position", ref, _how), do: position(r, ref, false)

  defp record(_reader, r, "prediction", ref, _how) do
    %{open: open, resolved: resolved} = Eunomia.predictions(r.id)

    with {:ok, number} <- integer(ref),
         %{} = p <- Enum.find(open ++ resolved, &(&1.number == number)) do
      ok(p.statement, opens(r.slug, "prediction", nil, ref: ref))
    else
      _other -> unnamed(:missing_row, kind: "prediction", ref: ref)
    end
  end

  defp record(_reader, r, "date", ref, _how) do
    with {:ok, number} <- integer(ref),
         %{} = d <- Enum.find(Sunna.today(r.id).dates, &(&1.number == number)) do
      ok(d.title, opens(r.slug, "date", nil, ref: ref))
    else
      _other -> unnamed(:missing_row, kind: "date", ref: ref)
    end
  end

  defp record(_reader, r, "figure", ref, _how) do
    case Config.fetch!(:seshat, :figures).figure(r.id, ref) do
      nil -> unnamed(:missing_row, kind: "figure", ref: ref)
      f -> ok("#{f.label}: #{f.value}", opens(r.slug, "figure", nil, ref: ref))
    end
  end

  defp position(r, ref, pinned) do
    with {:ok, number} <- integer(ref),
         %{} = p <- Enum.find(Eunomia.positions(r.id), &(&1.number == number)) do
      label =
        cond do
          p.replaced_by && pinned ->
            "#{p.statement} (historical, replaced by position #{p.replaced_by})"

          p.replaced_by ->
            "#{p.statement} (replaced by position #{p.replaced_by})"

          true ->
            p.statement
        end

      ok(label, opens(r.slug, "position", nil, ref: ref))
    else
      _other -> unnamed(:missing_row, kind: "position", ref: ref)
    end
  end

  # A bookmark made in a private, unshared session, as the witness's
  # read withholds it (kumbukumbu#62).
  defp private_bookmark?(resident_id, b) do
    case Kumbukumbu.for_witness(resident_id, [b]) do
      [%{private: true}] -> true
      _shown -> false
    end
  end

  # ---- transcripts (kumbukumbu#163) ----

  # The session is the segment before the turn; a turn opens the session
  # at it, a ledger's sequence at the turn holding it. Her witness reads
  # under the agreement: a private, unshared session is "private to her"
  # and no words.
  # A write citing a turn the session doesn't hold is refused
  # (seshat#148); a read opens the session, saying so.
  defp written_turn(r, session, {key, at}, opts) do
    if opts[:write] == true and at == :not_found,
      do: reason(:turn_not_found),
      else: transcript_at(r, session, key, at)
  end

  defp transcript(reader, r, occ, how, opts) do
    {key, segment} =
      case String.split(occ[:identity] || occ.ref, "/", parts: 2) do
        [key] -> {key, nil}
        [key, segment] -> {key, segment}
      end

    seen = if how == :witness, do: {:account, reader.actor.id}, else: {:resident, r.id}
    scope = {:resident, r.id}

    with {:ok, session} <- Kumbukumbu.visible_session(seen, key),
         :ok <- witness_may_read(how, reader, r, session) do
      at = turn(scope, key, segment)

      if how == :witness and sealed?(r, key, at),
        do: reason(:private_to_her),
        else: written_turn(r, session, {key, at}, opts)
    else
      :private ->
        reason(:private_to_her)

      {:error, %{kind: :kumbukumbu_session_private}} ->
        reason(:private_to_her)

      _other ->
        unnamed(:no_session, key: key)
    end
  end

  # Her witness reads a session under the agreement (2.25 q2): a session
  # in a domain he is not declared in is "private to her", the record
  # said to exist and nothing of it given; the common room he reads.
  defp witness_may_read(:witness, reader, r, session) do
    case Kumbukumbu.session_domain(session) do
      nil -> :ok
      %{person: person, domain: domain} -> declared_for(reader, r, person, domain)
    end
  end

  defp witness_may_read(_how, _reader, _r, _session), do: :ok

  defp declared_for(reader, r, person, domain) do
    ours = person in ["account:#{reader.actor.id}", "resident:#{r.id}"]

    if ours and AgathosDaimon.domain_declared?(r.id, person, domain),
      do: :ok,
      else: :private
  end

  # A turn sealed to a letter's parties (kumbukumbu#95) is hers alone.
  defp sealed?(r, key, {:turn, ref}), do: Kumbukumbu.turn_sealed?(r.id, key, ref)
  defp sealed?(_r, _key, _whole), do: false

  defp transcript_at(r, session, key, :whole),
    do: ok("session #{session.kind} #{key}", opens(r.slug, "transcript", nil, session: key))

  defp transcript_at(r, session, key, {:turn, ref}),
    do:
      ok(
        "session #{session.kind} #{key}, turn #{ref}",
        opens(r.slug, "transcript", nil, session: key, turn: ref)
      )

  # A record from before the refusal at write (seshat#148) whose turn is
  # gone resolves to the session, saying so.
  defp transcript_at(r, session, key, :not_found),
    do:
      ok(
        "session #{session.kind} #{key}",
        opens(r.slug, "transcript", nil, session: key),
        [notice(:turn_not_found)]
      )

  defp turn(_scope, _key, nil), do: :whole

  defp turn(scope, key, segment) do
    turn_ref =
      if Regex.match?(~r/\A\d+\z/, segment),
        do: Kumbukumbu.turn_of_sequence(scope, key, String.to_integer(segment)),
        else: segment

    if turn_ref && Kumbukumbu.turn_exists?(scope, key, turn_ref),
      do: {:turn, turn_ref},
      else: :not_found
  end

  # ---- outside sources (seshat#151) ----

  # The target is the source; each fetch is a copy. Unpinned, the latest
  # copy, with "refetched since this was cited" when the copy that stood
  # when the occurrence was written is not it. Pinned, the copy that
  # stood at the pin (its binding, the copy's digest): followed, the
  # latest, saying it was cited at an older copy when they differ; read,
  # the cited copy.
  defp external(r, c, opts) do
    case sources().by_citation(r.id, c.kind, c.ref) do
      nil ->
        unnamed(:unknown_source, kind: c.kind, ref: c.ref, hint: true)

      %{path: nil} ->
        reason(:commissioned_no_copy)

      x ->
        external_copy(r, c, x, opts)
    end
  end

  defp external_copy(r, c, x, opts) do
    case removed_copy(r.id, x.path) do
      {:removed, row} ->
        reason(:removed, at: row.at, by: row.actor_kind)

      :kept ->
        case c[:pin] do
          nil -> external_latest(r, c, x)
          pin -> external_pinned(r, c, x, pin, opts)
        end
    end
  end

  # A source whose copy file she removed reads as removed, when and by
  # whom (seshat#151), never as an unknown key.
  defp removed_copy(resident_id, path) do
    with nil <- Scope.resident(resident_id, fn -> Tables.document(path) end),
         %{lineage: lineage} <- resident_id |> PathHistory.intervals(path) |> List.last(),
         {:removed, row} <- PathHistory.now(resident_id, lineage) do
      {:removed, row}
    else
      _kept -> :kept
    end
  end

  defp external_latest(r, c, x) do
    cited = cited_copy(r.id, x, c[:moment])

    external_now(r, c, x, cited && cited.digest != x.content_hash, copy: x.fetched_at)
  end

  defp external_pinned(r, c, x, pin, opts) do
    case sources().copy_at(r.id, x, pin) do
      nil ->
        reason(:no_copy_at, pin: pin)

      cited ->
        if pinned?(opts, pin),
          do: external_pinned_read(r, c, x, cited, pin),
          else: external_pinned_follow(r, c, x, cited)
    end
  end

  defp external_pinned_follow(r, c, x, cited),
    do: external_now(r, c, x, cited.digest != x.content_hash, cited_copy: cited.fetched_at)

  # The latest copy, saying it was refetched since the cited one when
  # they differ (seshat#151).
  defp external_now(r, c, x, refetched?, facts) do
    case sources().read(r.id, c.kind, anchored(c)) do
      {:ok, %{found: found, text: text}} ->
        ok(
          external_label(x, found, text),
          opens(r.slug, c.kind, x.path, key: x.key),
          if(refetched?, do: [notice(:refetched, facts)], else: [])
        )

      _unread ->
        unnamed(:unknown_source, kind: c.kind, ref: c.ref)
    end
  end

  defp external_pinned_read(r, c, x, cited, pin) do
    {found, text} = sources().section(sources().body(cited.text), c[:anchor])
    copy = %{x | fetched_at: cited.fetched_at || x.fetched_at, content_hash: cited.digest}

    ok(
      external_label(copy, found, text),
      opens(r.slug, c.kind, cited.path, key: x.key, commit: pin),
      [],
      cited.text
    )
  end

  # The copy that stood when an unpinned occurrence was written: its
  # stored moment's commit, when it has one.
  defp cited_copy(resident_id, x, "commit:" <> sha), do: sources().copy_at(resident_id, x, sha)
  defp cited_copy(_resident_id, _x, _moment), do: nil

  defp external_label(x, found, text),
    do:
      "#{x.title || x.url}#{section_label(found, text)} (copy of #{day(x.fetched_at)}, #{short(x.content_hash)}#{commit_label(x.commit)})"

  defp section_label(:heading, text), do: " § " <> heading_of(text)
  defp section_label(:near, text), do: " § " <> heading_of(text) <> " (the nearest heading)"
  defp section_label(:passage, _text), do: " (a passage holding the anchor's words)"
  defp section_label(:missing, _text), do: " (the anchor is not in this copy)"
  defp section_label(_whole, _text), do: ""

  defp heading_of(text),
    do:
      text
      |> String.split("\n")
      |> hd()
      |> String.replace(~r/\A#+\s*/, "")
      |> String.slice(0, 120)

  defp short("sha256:" <> hex), do: "sha256:" <> String.slice(hex, 0, 12)
  defp short(other), do: to_string(other)

  defp commit_label(nil), do: ""
  defp commit_label(c), do: ", commit " <> String.slice(c, 0, 12)

  defp day(%DateTime{} = at), do: at |> DateTime.to_date() |> Date.to_iso8601()
  defp day(other), do: to_string(other)

  # ---- her documents (seshat#145, #146) ----

  # A document's occurrence's binding followed, never its path. Bound,
  # the lineage is followed wherever it went; not bound yet (an
  # occurrence from before the identity rebuild, or a citation read with
  # no occurrence), the lineage that holds the path now, else the last
  # one that held it; a pin read with no stored binding binds here, once
  # her scope is rebuilt.
  defp document(r, c, opts) do
    path = Ref.document_path(c.kind, c.ref)

    case binding(r.id, c, path) do
      {:bound, lineage} -> lineage(r, c, lineage, path, opts)
      nil -> unbound_yet(r, c, path, opts)
      :unbound -> unbound(r.id, path)
      :ambiguous -> ambiguous(r.id, path)
      {:pin, :no_such_revision} -> reason(:no_such_revision, path: path, pin: c[:pin])
      {:pin, failure} -> reason(failure)
    end
  end

  defp binding(resident_id, c, path) do
    case Binding.decode(c[:binding]) do
      nil -> pin_binding(resident_id, c[:pin], path)
      outcome -> outcome
    end
  end

  defp pin_binding(_resident_id, nil, _path), do: nil

  defp pin_binding(resident_id, pin, path) do
    if RebuildMark.done?({:resident, resident_id}) do
      case PathHistory.lineage_at(resident_id, path, pin) do
        {:ok, lineage} -> {:bound, lineage}
        :none -> {:pin, :no_such_revision}
        :unplaced -> :ambiguous
        {:error, %{kind: :seshat_ambiguous_commit}} -> {:pin, :ambiguous_commit}
        {:error, _none} -> {:pin, :no_such_commit}
      end
    end
  end

  defp unbound_yet(r, c, path, opts) do
    case Scope.resident(r.id, fn -> Tables.document(path) end) do
      %{lineage: lineage} when is_binary(lineage) -> lineage(r, c, lineage, path, opts)
      %{} = row -> held(r, c, row, path, path, opts)
      nil -> if opts[:write], do: no_holder(r, path), else: last_held(r, c, path, opts)
    end
  end

  # At write (seshat#145, #148): an unpinned path no document holds now
  # is refused, saying to her where an earlier one was archived.
  defp no_holder(r, path) do
    words = Reasons.words(:no_document_holds)

    case r.id |> PathHistory.intervals(path) |> List.last() do
      %{lineage: lineage} ->
        case PathHistory.now(r.id, lineage) do
          {:archived, row} ->
            {:unresolved,
             %{
               reason: :no_document_holds,
               words: words <> "; an earlier document was archived from it to #{row.other_path}"
             }}

          _other ->
            reason(:no_document_holds)
        end

      nil ->
        reason(:no_document_holds)
    end
  end

  defp last_held(r, c, path, opts) do
    case r.id |> PathHistory.intervals(path) |> List.last() do
      %{lineage: lineage} -> lineage(r, c, lineage, path, opts)
      nil -> reason(:no_such_document)
    end
  end

  defp unbound(resident_id, path) do
    if PathHistory.rows(resident_id, path) == [],
      do: reason(:no_such_document),
      else: reason(:unbound)
  end

  # "N documents have held this path", and each she may read: every one
  # in her own scope, by where it is now.
  defp ambiguous(resident_id, path) do
    lineages =
      resident_id |> PathHistory.intervals(path) |> Enum.map(& &1.lineage) |> Enum.uniq()

    words = Reasons.words(:ambiguous, count: length(lineages))
    where = Enum.map_join(lineages, ", ", &where_now(resident_id, &1))

    {:unresolved,
     %{reason: :ambiguous, words: if(where == "", do: words, else: words <> ": " <> where)}}
  end

  defp where_now(resident_id, lineage) do
    case PathHistory.now(resident_id, lineage) do
      {:held, at} -> at
      {:archived, r} -> r.other_path <> " (archived)"
      {:removed, r} -> r.path <> " (removed)"
      _other -> lineage
    end
  end

  defp lineage(r, c, lineage, path, opts) do
    case PathHistory.now(r.id, lineage) do
      {:held, at} ->
        held_at(r, c, at, path, lineage, opts)

      {:archived, row} ->
        archived(r, c, row, path, opts)

      {:removed, row} ->
        ended(r, c, path, opts, :removed, at: row.at, by: row.actor_kind)

      _never ->
        held_at(r, c, path, path, lineage, opts)
    end
  end

  # The row at the path a lineage holds, or, for a lineage with no
  # history (a document from before this build), the cited path's row
  # when it is that lineage's.
  defp held_at(r, c, at, cited, lineage, opts) do
    case Scope.resident(r.id, fn -> Tables.document(at) end) do
      nil -> reason(:no_such_document)
      %{lineage: other} when not is_nil(other) and other != lineage -> reason(:no_such_document)
      row -> held(r, c, row, at, cited, opts)
    end
  end

  defp held(_r, _c, %{missing_at: gone}, at, _cited, _opts) when not is_nil(gone),
    do: unnamed(:file_missing, path: at)

  defp held(r, c, row, at, cited, opts) do
    repo = {:resident, r.id}
    current = SimaQian.repo_text(repo, at)
    pin = c[:pin]
    then = pin && text_at(repo, pin, cited)
    read? = pinned?(opts, pin)

    notices =
      []
      |> add(at != cited, followed(cited, at))
      |> add(is_binary(then) and then != current, notice(:changed_since, pin: pin, read: true))
      |> add(
        anchor_missing?(c[:anchor], if(read?, do: then, else: current)),
        notice(:anchor_not_found)
      )

    ok(
      row.title || at,
      opens(r.slug, row.kind, at, commit: read? && pin),
      notices,
      if(read?, do: then)
    )
  end

  # The archived lineage, followed to the archive (seshat#45 as amended
  # by #144: the tombstone file at the old path is no document); the
  # pinned read still gives the bytes that stood then.
  defp archived(r, c, row, cited, opts) do
    facts = [to: row.other_path, at: row.at, by: row.actor_kind, why: row.why]

    case Scope.resident(r.id, fn -> Tables.document(row.other_path) end) do
      %{} = doc ->
        pin = c[:pin]
        read? = pinned?(opts, pin)
        then = read? && text_at({:resident, r.id}, pin, cited)

        ok(
          doc.title || row.other_path,
          opens(r.slug, doc.kind, row.other_path, commit: read? && pin),
          [notice(:archived, facts)],
          if(is_binary(then), do: then)
        )

      nil ->
        ended(r, c, cited, opts, :archived, facts)
    end
  end

  # A lineage that ended: unresolved, said with when and by whom; the
  # pinned read still gives the bytes that stood at the pin (seshat#146).
  defp ended(r, c, cited, opts, why, facts) do
    pin = c[:pin]

    with true <- pinned?(opts, pin),
         then when is_binary(then) <- text_at({:resident, r.id}, pin, cited) do
      ok(
        Path.basename(cited, ".md"),
        opens(r.slug, kind_of(cited), cited, commit: pin),
        [notice(why, facts)],
        then
      )
    else
      _not_read -> reason(why, facts)
    end
  end

  # ---- a housemate's scope (seshat#147, through seshat#85) ----

  # Only through the commits she published to the house: unpinned, the
  # latest published commit of the cited lineage (or of the path, for an
  # occurrence not bound to one); pinned, a commit she published of that
  # path. Anything else, existing or not, is "not published to you".
  # Records, transcripts and outside sources are never published.
  defp housemates(_, owner, %{kind: kind} = c, _)
       when kind in ~w(noun observation alias statement candidate portraits) do
    case Gaia.resident_household(owner.id) do
      %{id: id} -> noun(owner, c, Kumbukumbu.audience("household", id), :outside)
      _ -> reason(:not_published)
    end
  end

  defp housemates(reader, owner, %{kind: "letter"} = c, opts),
    do: LetterTargets.housemate(reader, owner, c, opts)

  defp housemates(_reader, owner, %{kind: kind} = c, opts) do
    # Her correspondence and her own threads' replies are hers and her
    # witness's alone (xenia#25, seshat#171).
    if kind in ["transcript", "web", "doc", "self_letter" | @correspondence ++ @records] or
         (kind == "thread" and ReplyTargets.reply?(c.ref)),
       do: reason(:not_published),
       else: housemate_document(owner, c, opts)
  end

  defp housemate_document(owner, c, opts) do
    path = Ref.document_path(c.kind, c.ref)
    published = library().published(owner.id)

    lineage =
      case Binding.decode(c[:binding]) do
        {:bound, lineage} -> lineage
        _other -> nil
      end

    case c[:pin] do
      nil -> housemate_latest(owner, c, path, lineage, published)
      pin -> housemate_pinned(owner, c, path, lineage, pin, published, opts)
    end
  end

  defp housemate_latest(owner, c, path, lineage, published) do
    case latest_of(owner, path, lineage, published) do
      nil ->
        reason(:not_published)

      e ->
        with {:ok, text} <- published_text(owner, e) do
          notices =
            []
            |> add(e.path != path, followed(path, e.path))
            |> add(anchor_missing?(c[:anchor], text), notice(:anchor_not_found))

          ok(
            title(e.path, text),
            opens(c.slug, kind_of(e.path), e.path, commit: e.commit),
            notices
          )
        end
    end
  end

  defp housemate_pinned(owner, c, path, lineage, pin, published, opts) do
    with %{} = cited <-
           Enum.find(published, &(&1.path == path and String.starts_with?(&1.commit, pin))) ||
             :unpublished,
         {:ok, then} <- published_text(owner, cited) do
      latest = latest_of(owner, path, lineage || lineage_of(owner, path, cited.commit), published)
      {now_path, now_text} = published_now(owner, latest, path, then)
      read? = pinned?(opts, pin)

      notices =
        []
        |> add(not read? and now_path != path, followed(path, now_path))
        |> add(now_text != then, notice(:changed_since, pin: pin, read: true))
        |> add(
          anchor_missing?(c[:anchor], if(read?, do: then, else: now_text)),
          notice(:anchor_not_found)
        )

      if read?,
        do: housemate_at(c, path, cited.commit, then, notices, then),
        else: housemate_at(c, now_path, latest && latest.commit, now_text, notices, nil)
    else
      _unpublished -> reason(:not_published)
    end
  end

  # Her latest published words of the lineage, or the cited ones when
  # none later can be read.
  defp published_now(_owner, nil, path, then), do: {path, then}

  defp published_now(owner, latest, path, then) do
    case published_text(owner, latest) do
      {:ok, text} -> {latest.path, text}
      _none -> {path, then}
    end
  end

  defp housemate_at(c, path, commit, text, notices, content),
    do:
      ok(title(path, text), opens(c.slug, kind_of(path), path, commit: commit), notices, content)

  # The newest published commit of a lineage, at whichever path it had
  # then, only as far as her published commits show it; of the path
  # alone when no lineage is known.
  defp latest_of(_owner, path, nil, published),
    do: published |> Enum.filter(&(&1.path == path)) |> List.last()

  defp latest_of(owner, _path, lineage, published) do
    published
    |> Enum.reverse()
    |> Enum.find(&(lineage_of(owner, &1.path, &1.commit) == lineage))
  end

  defp lineage_of(owner, path, commit) do
    case PathHistory.lineage_at(owner.id, path, commit) do
      {:ok, lineage} -> lineage
      _other -> nil
    end
  end

  defp published_text(owner, e) do
    case text_at({:resident, owner.id}, e.commit, e.path) do
      text when is_binary(text) -> {:ok, text}
      _none -> reason(:not_published)
    end
  end

  # ---- a house's or a succession's (seshat#147, #79, #116) ----

  # Members only, under the house's read and visibility rules; a
  # succession's workspace, its roster. A document is followed by its
  # house lineage (the binding's), and opens as it stands now; a pinned
  # thread says how many replies came since. The pinned read is the
  # house as it stood at its own commit.
  defp shared(reader, c, opts, {form, name}) do
    pin = c[:pin]
    kind = c.kind

    read? = pinned?(opts, pin)

    with {:ok, cite} <- parse(form, name, kind, c.ref),
         {:ok, at, notices0} <-
           shared_path(
             reader,
             c,
             Map.merge(cite, %{at: pin, writing: opts[:write] == true}),
             read?
           ),
         {:ok, doc} <- shared_read(reader, %{cite | path: at, at: if(read?, do: pin)}),
         {:ok, then} <- shared_then(reader, cite, pin, read?, doc) do
      notices =
        notices0
        |> Kernel.++(
          if not read? and changed?(doc, then), do: [changed_notice(doc, then, pin)], else: []
        )
        |> add(anchor_missing?(c[:anchor], doc.content), notice(:anchor_not_found))

      scope = if form == :house, do: "house #{name}", else: "succession #{name}"

      ok(
        "#{doc.title || doc.path} (#{scope}, #{doc.kind})",
        opens(c.slug, doc.kind, doc.path, commit: read? && pin),
        notices,
        if(read?, do: doc.content)
      )
    else
      {:unresolved, _} = unresolved ->
        unresolved

      {:error, e} ->
        shared_refused(e, form, c)

      :error ->
        unnamed(:malformed, form: form, shape: "#{form}/<name>:thread/<id> or :doc/<path>")
    end
  end

  defp parse(:house, name, kind, ref), do: Ref.parse_house(Ref.house(name, kind, ref))

  defp parse(:succession, name, kind, ref),
    do: Ref.parse_succession(Ref.succession(name, kind, ref))

  # Membership (including the house's read switch) comes first. A
  # pending move is private to readers of this particular scope.
  defp shared_path(reader, %{kind: "doc", slug: slug} = c, cite, read?) do
    case List.keyfind(household().citing_scopes(reader.actor), slug, 0) do
      {^slug, repo} -> shared_document(repo, cite, Binding.decode(c[:binding]), read?)
      _ -> {:ok, cite.path, []}
    end
  end

  defp shared_path(_reader, _c, cite, _read?), do: {:ok, cite.path, []}

  defp shared_document(repo, cite, binding, read?) do
    move = TaskMove.pending(repo, cite.path)

    if move && !read?,
      do: moving(repo, move, cite.path),
      else: shared_lineage(repo, cite, binding, read?)
  end

  defp shared_lineage(repo, cite, {:bound, lineage}, read?) do
    case PathHistory.house_now(repo, lineage) do
      {:held, at} when at == cite.path or read? -> {:ok, cite.path, []}
      {:held, at} -> {:ok, at, [followed(cite.path, at)]}
      {:removed, row} -> removed_house(cite, row, read?)
      nil -> {:ok, cite.path, []}
    end
  end

  defp shared_lineage(repo, %{path: "tasks/" <> _, at: pin} = cite, nil, false)
       when is_binary(pin) do
    case PathHistory.house_lineage_at(repo, cite.path, pin) do
      {:ok, lineage} -> shared_lineage(repo, cite, {:bound, lineage}, false)
      _ -> {:ok, cite.path, []}
    end
  end

  defp shared_lineage(repo, %{path: "tasks/" <> _} = cite, nil, false) do
    case List.last(PathHistory.house_intervals(repo, cite.path)) do
      %{closed: %{event: "moved_out"}, lineage: lineage} ->
        if cite.writing,
          do: reason(:no_document_holds),
          else: shared_lineage(repo, cite, {:bound, lineage}, false)

      _ ->
        {:ok, cite.path, []}
    end
  end

  defp shared_lineage(_, cite, _, _), do: {:ok, cite.path, []}

  defp moving(repo, m, path) do
    facts = [old: m.old_path, new: m.new_path]

    case TaskMove.phase(repo, m) do
      "index" -> {:ok, m.old_path, [notice(:index_moving, facts)]}
      "record" -> {:ok, m.new_path, [notice(:index_moving, facts)]}
      "finish" when path == m.old_path -> {:ok, m.new_path, [followed(path, m.new_path)]}
      "finish" -> {:ok, m.new_path, []}
      "unknown" -> reason(:index_moving, facts)
    end
  end

  # A removed house lineage reads removed; pinned, the house as it stood
  # at the pin still reads, saying so.
  defp removed_house(cite, row, read?) do
    facts = [at: row.at, who: row.author || "a member"]

    if read?,
      do: {:ok, cite.path, [notice(:removed, facts)]},
      else: reason(:removed, facts)
  end

  defp shared_read(reader, cite), do: household().read_cited(reader.actor, cite, [])

  # What stood at the pin, for the notice: nil unpinned or when the read
  # was the pinned one already.
  defp shared_then(_reader, _cite, nil, _read?, _doc), do: {:ok, nil}
  defp shared_then(_reader, _cite, _pin, true, _doc), do: {:ok, nil}

  defp shared_then(reader, cite, pin, false, _doc) do
    case shared_read(reader, %{cite | at: pin}) do
      {:ok, then} ->
        {:ok, then}

      {:error, %{kind: :sima_qian_repos_absent}} ->
        reason(:no_such_commit)

      {:error, %{kind: kind}}
      when kind in [:seshat_household_no_such_document, :seshat_household_no_such_thread] ->
        reason(:no_such_revision, path: cite.path, pin: pin)

      {:error, e} ->
        {:error, e}
    end
  end

  defp changed?(_doc, nil), do: false
  defp changed?(%{kind: "thread"} = doc, then), do: length(doc.replies) > length(then.replies)
  defp changed?(doc, then), do: doc.content != then.content

  defp changed_notice(%{kind: "thread"} = doc, then, pin),
    do:
      notice(:changed_since,
        pin: pin,
        replies: length(doc.replies) - length(then.replies),
        read: true
      )

  defp changed_notice(_doc, _then, pin), do: notice(:changed_since, pin: pin, read: true)

  # The house's refusals, each in the closed list's words: a house the
  # reader has left, or any house not hers, "not yours"; an unknown one
  # "no house"; a commit it never had "no such commit"; a thread or
  # document absent or hidden from this reader, "no such document"; a
  # workspace not on the reader's roster reads as a scope she may not
  # learn, a removed one "removed".
  defp shared_refused(%{site: :seshat_household_cited_house_unknown}, _form, _c),
    do: reason(:no_house)

  defp shared_refused(%{kind: :seshat_household_witness_reads_off}, :house, _c),
    do: reason(:witnesses_read_off)

  defp shared_refused(%{kind: :seshat_household_not_member}, :house, _c), do: reason(:not_yours)

  defp shared_refused(%{kind: :seshat_workspace_not_member}, _form, _c),
    do: reason(:unknown_scope)

  defp shared_refused(%{kind: :seshat_workspace_removed}, _form, _c),
    do: reason(:workspace_removed)

  defp shared_refused(%{kind: :sima_qian_repos_absent}, _form, _c), do: reason(:no_such_commit)

  defp shared_refused(_e, _form, %{pin: pin, ref: ref} = c) when is_binary(pin),
    do: reason(:no_such_revision, path: shared_ref(c.kind, ref), pin: pin)

  defp shared_refused(_e, _form, _c), do: reason(:no_such_document)

  defp shared_ref("thread", ref), do: "threads/" <> ref
  defp shared_ref(_doc, ref), do: ref

  # ---- code (seshat#146, #147) ----

  # Read only through the pull requests' port, for the repository it
  # serves: any other is "unreachable repository" whether or not it
  # exists. A file opens at its pin, never followed across a rename; the
  # follow says when it changed on the default branch since, or is no
  # longer at that path there. A file needs its pin.
  defp code(_reader, %{kind: "pr"} = c, _opts) do
    port = Config.fetch!(:seshat, :code)

    with "github/" <> repo <- c.slug || :none,
         true <- port.code_repo?(repo) do
      ok("pull request ##{c.ref} (#{repo})", opens(c.slug, "pr", nil, ref: c.ref))
    else
      _not_served -> reason(:unreachable_repository)
    end
  end

  defp code(reader, %{kind: "file"} = c, opts) do
    port = Config.fetch!(:seshat, :code)
    account = account_of(reader)

    with "github/" <> repo <- c.slug || :none,
         true <- port.code_repo?(repo) || :unreachable_repository,
         pin when is_binary(pin) <- c[:pin] || :code_needs_pin,
         {:ok, text} <- port.code_file(account, repo, c.ref, pin) do
      notices =
        []
        |> add(anchor_missing?(c[:anchor], text, :lines), notice(:anchor_not_found))
        |> Kernel.++(default_branch(port, account, repo, c.ref, pin, text))

      ok(
        "#{c.ref} at #{String.slice(pin, 0, 12)} (#{repo})",
        opens(c.slug, "file", c.ref, commit: pin),
        notices,
        if(pinned?(opts, pin), do: text)
      )
    else
      :absent -> reason(:no_such_revision, path: c.ref, pin: c[:pin])
      :code_needs_pin -> reason(:code_needs_pin)
      :unreachable_commit -> reason(:unreachable_commit)
      _unreachable -> reason(:unreachable_repository)
    end
  end

  defp code(_reader, _c, _opts), do: reason(:unreachable_repository)

  defp default_branch(port, account, repo, path, pin, text) do
    case port.code_file(account, repo, path, nil) do
      {:ok, ^text} -> []
      {:ok, _other} -> [notice(:changed_since, pin: pin, branch: true)]
      :absent -> [notice(:changed_since, pin: pin, gone: path)]
      _unread -> []
    end
  end

  defp account_of(%{actor: %Actor{kind: :witness, id: id}}), do: id

  defp account_of(%{own: %{id: id}}) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{account_id: account}} -> account
      _none -> nil
    end
  end

  defp account_of(_reader), do: nil

  # ---- anchors (seshat#146) ----

  # An anchor missing from the bytes read: the whole target, said so,
  # never unresolved. A document's anchor is a heading (or the words of
  # one, or a passage holding them); code's, `L<a>[-L<b>]` lines.
  defp anchor_missing?(anchor, text, how \\ :heading)
  defp anchor_missing?(nil, _text, _how), do: false
  defp anchor_missing?(_anchor, nil, _how), do: false

  defp anchor_missing?(anchor, text, :lines) do
    case Regex.run(~r/\AL(\d+)(?:-L(\d+))?\z/, anchor) do
      [_whole, a | b] ->
        last = text |> String.split("\n") |> length()

        top =
          b
          |> List.first()
          |> then(&if(&1, do: String.to_integer(&1), else: String.to_integer(a)))

        String.to_integer(a) < 1 or top > last

      nil ->
        true
    end
  end

  defp anchor_missing?(anchor, text, :heading) do
    {found, _section} = sources().section(sources().body(text), anchor)
    found == :missing
  end

  # ---- shared ----

  defp pinned?(opts, pin), do: is_binary(pin) and Keyword.get(opts, :pinned, false)

  defp text_at(repo, commit, path) do
    with {:ok, files} <- SimaQian.repo_snapshot_at(repo, commit),
         do: SimaQian.repo_at(repo, files, path)
  end

  defp title(path, text) do
    front = sources().frontmatter(text)

    cond do
      is_binary(front["title"]) and front["title"] != "" ->
        String.trim(front["title"], "\"")

      heading = Regex.run(~r/^#\s+(.+)$/m, text) ->
        heading |> List.last() |> String.trim()

      true ->
        path |> Path.basename() |> Path.rootname()
    end
  end

  defp kind_of(path), do: Kinds.kind_of(path).kind

  defp followed(from, to),
    do: %{reason: :followed_from, words: Reasons.words(:followed_from, path: from), to: to}

  # A changed-since notice carries its pin, for a reader that names the
  # pinned read in its own words (brain#180).
  defp notice(reason, facts \\ [])

  defp notice(:changed_since, facts),
    do: %{
      reason: :changed_since,
      words: Reasons.words(:changed_since, facts),
      pin: facts[:pin]
    }

  defp notice(reason, facts), do: %{reason: reason, words: Reasons.words(reason, facts)}

  defp add(notices, true, notice), do: notices ++ [notice]
  defp add(notices, _false, _notice), do: notices

  defp opens(scope, kind, path, more) do
    more = Enum.reject(more, fn {_k, v} -> v in [nil, false] end)
    Map.merge(%{scope: scope, kind: kind, path: path}, Map.new(more))
  end

  defp ok(label, opens, notices \\ [], content \\ nil),
    do: {:ok, %{label: label, notices: notices, opens: opens, content: content}}

  defp reason(name, facts \\ []),
    do: {:unresolved, %{reason: name, words: Reasons.words(name, facts)}}

  # The five answers kept by their words alone (seshat#152).
  defp unnamed(name, facts),
    do: {:unresolved, %{reason: nil, words: Reasons.unnamed_words(name, facts)}}

  defp integer(ref) do
    case Integer.parse(ref) do
      {n, ""} -> {:ok, n}
      _other -> :error
    end
  end

  @doc "Where a member's direct, unpinned house citation opens, using the same check as a follow."
  def task_index_path(actor, %{house: house} = cite) do
    shared_path(
      reader(actor),
      %{kind: "doc", slug: "house/" <> house},
      Map.put(cite, :writing, false),
      false
    )
  end
end
