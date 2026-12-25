defmodule Oneiroi.Seshat.Library.Projectors.Library do
  @moduledoc "Folds the library streams into the document rows' identity and provenance, the publications, the discussions."
  use Oneiroi.Projection, name: "seshat_library"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Kumbukumbu.Events.Memory.DomainRecategorized
  alias Oneiroi.Kumbukumbu.Events.Memory.UndeclaredDomainsCleared
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Kinds

  alias Oneiroi.Seshat.Store.Book

  alias Oneiroi.Seshat.Store.BookRead

  alias Oneiroi.Seshat.Store.Chunk

  alias Oneiroi.Seshat.Store.Digest

  alias Oneiroi.Seshat.Store.Discussion

  alias Oneiroi.Seshat.Store.Document

  alias Oneiroi.Seshat.Store.DocumentMove

  alias Oneiroi.Seshat.Store.External

  alias Oneiroi.Seshat.Store.Oracle

  alias Oneiroi.Seshat.Store.PathHistory

  alias Oneiroi.Seshat.Store.Reference

  alias Oneiroi.Seshat.Store.Research

  # A write sets the provenance columns and leaves the index's own
  # (hash, title, status, embedded_with, indexed_at, chunks) to the next
  # run: `on_conflict` names exactly what the stream knows. The hash in
  # particular is what the index last read, not what was last written:
  # the first version set it here, so a rewrite's run found the row's
  # hash already equal to the file's and embedded nothing, and the suite
  # read a stale status off a file it had just changed.
  # A classification in a domain the agreement does not declare goes back
  # to the common room (kumbukumbu#106), and so does a proposal of one.
  fold(%UndeclaredDomainsCleared{} = e, _metadata, fn multi ->
    declared = MapSet.new(e.declared || [], &{&1["person"], &1["domain"]})

    Multi.run(multi, :undeclared, fn repo, _changes ->
      classified =
        repo.all(
          from(d in Document,
            where: d.resident_id == ^e.id and not is_nil(d.class_domain),
            distinct: true,
            select: {d.class_person, d.class_domain}
          )
        )

      proposed =
        repo.all(
          from(d in Document,
            where: d.resident_id == ^e.id and not is_nil(d.proposed_domain),
            distinct: true,
            select: {d.proposed_person, d.proposed_domain}
          )
        )

      for {person, domain} <- classified, {person, domain} not in declared do
        repo.update_all(
          from(d in Document,
            where:
              d.resident_id == ^e.id and d.class_person == ^person and
                d.class_domain == ^domain
          ),
          set: [class_person: nil, class_domain: nil]
        )
      end

      for {person, domain} <- proposed, {person, domain} not in declared do
        repo.update_all(
          from(d in Document,
            where:
              d.resident_id == ^e.id and d.proposed_person == ^person and
                d.proposed_domain == ^domain
          ),
          set: [proposed_person: nil, proposed_domain: nil, proposed_note: nil, proposed_at: nil]
        )
      end

      {:ok, :cleared}
    end)
  end)

  # One undeclared domain moved whole (kumbukumbu#110): the documents she
  # classified into it, and his proposals of it, now name hers.
  fold(%DomainRecategorized{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :recategorized_classified,
      from(d in Document,
        where:
          d.resident_id == ^e.id and d.class_person == ^e.from_person and
            d.class_domain == ^e.from_domain
      ),
      set: [class_person: e.to_person, class_domain: e.to_domain]
    )
    |> Multi.update_all(
      :recategorized_proposed,
      from(d in Document,
        where:
          d.resident_id == ^e.id and d.proposed_person == ^e.from_person and
            d.proposed_domain == ^e.from_domain
      ),
      set: [proposed_person: e.to_person, proposed_domain: e.to_domain]
    )
  end)

  fold(%Events.DocumentWritten{} = e, metadata, fn multi ->
    multi
    |> Multi.insert(
      :document,
      %Document{
        resident_id: e.id,
        path: e.path,
        kind: Kinds.released(e.kind),
        origin: "written",
        bytes: e.bytes,
        versions: 1,
        registered_at: e.at,
        written_at: e.at,
        written_by_kind: actor_kind(e.actor),
        lineage: e.lineage
      },
      on_conflict: [
        set:
          [
            bytes: e.bytes,
            written_at: e.at,
            written_by_kind: actor_kind(e.actor),
            missing_at: nil
          ] ++ if(e.lineage, do: [lineage: e.lineage], else: []),
        inc: [versions: 1]
      ],
      conflict_target: [:resident_id, :path]
    )
    |> history(e, metadata, if(e.registers == true, do: [opening(e, "written")], else: []))
  end)

  # Its classification (seshat#102): the latest wins.
  fold(%Events.DocumentClassified{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :classified,
      from(d in Document, where: d.resident_id == ^e.id and d.path == ^e.path),
      set: [class_person: e.person, class_domain: e.domain, classified_at: e.at]
    )
  end)

  # His proposal (seshat#103): the latest waits on the row.
  fold(%Events.ClassificationProposed{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :proposed,
      from(d in Document, where: d.resident_id == ^e.id and d.path == ^e.path),
      set: [
        proposed_person: e.person,
        proposed_domain: e.domain,
        proposed_note: e.note,
        proposed_at: e.at
      ]
    )
  end)

  # Her answer settles it; an accept's classification folds on its own.
  fold(%Events.ClassificationAnswered{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :answered,
      from(d in Document, where: d.resident_id == ^e.id and d.path == ^e.path),
      set: [proposed_person: nil, proposed_domain: nil, proposed_note: nil, proposed_at: nil]
    )
  end)

  # Archived (seshat#45, as amended by #144): a row for the archived
  # copy, its lineage the archived document's; the old row, its chunks
  # and its edges gone, since the tombstone file left at the old path is
  # no document. The index reads neither again; the path history says
  # where the lineage went, and a citation of the old path follows it.
  fold(%Events.DocumentArchived{} = e, metadata, fn multi ->
    multi
    |> Multi.insert(
      :archived,
      %Document{
        resident_id: e.id,
        path: e.to,
        kind: "archive",
        origin: "archived",
        bytes: e.archived_bytes,
        versions: 1,
        registered_at: e.at,
        written_at: e.at,
        written_by_kind: actor_kind(e.actor),
        lineage: e.lineage
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :path]
    )
    |> Multi.delete_all(
      :tombstone,
      from(d in Document, where: d.resident_id == ^e.id and d.path == ^e.path)
    )
    |> Multi.delete_all(
      :chunks,
      from(c in Chunk, where: c.resident_id == ^e.id and c.path == ^e.path)
    )
    |> Multi.delete_all(
      :references,
      from(r in Reference, where: r.resident_id == ^e.id and r.from_path == ^e.path)
    )
    |> history(e, metadata, [
      %{row(e, e.path, "archived", e.to, e.tombstone_hash) | why: e.why},
      %{row(e, e.to, "archived_in", e.path, e.archived_hash) | why: e.why}
    ])
  end)

  # Moved (seshat#39): the row, its chunks and its edges are re-keyed to
  # the new path, so the move costs no embedding (the bytes are the
  # same); the edges stay only if the new kind mints them. The move
  # itself is a row, which a citation of the old path follows.
  fold(%Events.DocumentMoved{} = e, metadata, fn multi ->
    cites? = match?(%{cites: true}, Kinds.named(e.id, e.to_kind))
    refs = from(r in Reference, where: r.resident_id == ^e.id and r.from_path == ^e.from)

    multi
    |> Multi.update_all(
      :document,
      from(d in Document, where: d.resident_id == ^e.id and d.path == ^e.from),
      set: [path: e.to, kind: Kinds.released(e.to_kind)]
    )
    # An external source's copy moved under its name (seshat#74): the
    # source's row reads the path its citation resolves to.
    |> Multi.update_all(
      :external_path,
      from(x in External, where: x.resident_id == ^e.id and x.path == ^e.from),
      set: [path: e.to]
    )
    |> Multi.update_all(
      :chunks,
      from(c in Chunk, where: c.resident_id == ^e.id and c.path == ^e.from),
      set: [path: e.to]
    )
    |> then(fn m ->
      if cites?,
        do: Multi.update_all(m, :references, refs, set: [from_path: e.to, from_kind: e.to_kind]),
        else: Multi.delete_all(m, :references, refs)
    end)
    |> Multi.insert(
      :move,
      %DocumentMove{
        resident_id: e.id,
        from_path: e.from,
        to_path: e.to,
        moved_at: e.at,
        moved_by_kind: actor_kind(e.actor)
      },
      on_conflict: {:replace, [:to_path, :moved_at, :moved_by_kind]},
      conflict_target: [:resident_id, :from_path]
    )
    |> history(e, metadata, [
      row(e, e.from, "moved_out", e.to, nil),
      row(e, e.to, "moved_in", e.from, e.hash)
    ])
  end)

  # Removed (seshat#33): the row, its chunks and the edges it minted go;
  # the stream keeps that it was, by whom.
  fold(%Events.DocumentRemoved{} = e, metadata, fn multi ->
    multi
    |> history(e, metadata, [row(e, e.path, "removed", nil, nil)])
    |> Multi.delete_all(
      :document,
      from(d in Document, where: d.resident_id == ^e.id and d.path == ^e.path)
    )
    |> Multi.delete_all(
      :chunks,
      from(c in Chunk, where: c.resident_id == ^e.id and c.path == ^e.path)
    )
    |> Multi.delete_all(
      :references,
      from(r in Reference, where: r.resident_id == ^e.id and r.from_path == ^e.path)
    )
  end)

  fold(%Events.DocumentAdopted{} = e, metadata, fn multi ->
    multi
    |> Multi.insert(
      :document,
      %Document{
        resident_id: e.id,
        path: e.path,
        kind: Kinds.released(e.kind),
        origin: "adopted",
        bytes: e.bytes,
        versions: 1,
        registered_at: e.at,
        written_at: e.at,
        written_by_kind: actor_kind(e.actor),
        source_repo: provenance(e, "source"),
        source_commit: provenance(e, "commit"),
        source_path: provenance(e, "path"),
        source_blob: provenance(e, "blob"),
        lineage: e.lineage
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :path]
    )
    |> history(e, metadata, [opening(e, if(e.provenance, do: "imported", else: "adopted"))])
  end)

  fold(%Events.PiecePublished{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :published,
      from(d in Document, where: d.resident_id == ^e.id and d.path == ^e.path),
      set: [published_url: e.url, published_at: e.at]
    )
  end)

  fold(%Events.KeepsakeRegistered{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :registered,
      from(d in Document, where: d.resident_id == ^e.id and d.path == ^e.path),
      set: [kind: "keepsake"]
    )
  end)

  fold(%Events.KeepsakeNoted{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :noted,
      from(d in Document, where: d.resident_id == ^e.id and d.path == ^e.path),
      set: [note: e.note, noted_at: e.at]
    )
  end)

  fold(%Events.DiscussionOpened{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :discussion,
      %Discussion{resident_id: e.id, path: e.path, session_key: e.session_key, opened_at: e.at},
      on_conflict: :nothing,
      conflict_target: [:resident_id, :path, :session_key]
    )
  end)

  # ---- the oracle (seshat#34) ----

  fold(%Events.OracleDispatched{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      {:oracle, e.number},
      %Oracle{
        resident_id: e.id,
        number: e.number,
        question: e.question,
        sources: e.sources || [],
        session_key: e.session_key,
        asked_by: actor_kind(e.actor) || "platform",
        status: "open",
        dispatched_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :number]
    )
  end)

  fold(%Events.OracleAnswered{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      {:oracle, e.number},
      from(o in Oracle, where: o.resident_id == ^e.id and o.number == ^e.number),
      set: [
        status: "answered",
        path: e.path,
        confidence: e.confidence,
        read: e.read || [],
        used: e.used || [],
        model: e.model,
        settled_at: e.at
      ]
    )
  end)

  fold(%Events.OracleFailed{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      {:oracle, e.number},
      from(o in Oracle, where: o.resident_id == ^e.id and o.number == ^e.number),
      set: [status: "failed", reason: e.reason, settled_at: e.at]
    )
  end)

  # ---- external sources (seshat#46) ----

  fold(%Events.ExternalCommissioned{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      {:external, e.number},
      %External{
        resident_id: e.id,
        number: e.number,
        kind: e.kind,
        key: e.key,
        url: e.url,
        ref: e.ref,
        status: "asked",
        session_key: e.session_key,
        commissioned_by: actor_kind(e.actor) || "platform",
        commissioned_at: e.at,
        asked_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :number]
    )
  end)

  fold(%Events.ExternalFetchAsked{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      {:external, e.number},
      from(x in External, where: x.resident_id == ^e.id and x.number == ^e.number),
      set: [status: "asked", asked_at: e.at, session_key: e.session_key, reason: nil]
    )
  end)

  # The copy before this one is kept by its digest and instant, so the
  # resident is told whether the new copy differs and since when.
  fold(%Events.ExternalFetched{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      {:external, e.number},
      from(x in External,
        where: x.resident_id == ^e.id and x.number == ^e.number,
        update: [
          set: [
            previous_hash: x.content_hash,
            previous_fetched_at: x.fetched_at,
            status: "fetched",
            path: ^e.path,
            title: ^e.title,
            content_hash: ^e.content_hash,
            commit: ^e.commit,
            bytes: ^e.bytes,
            fetched_at: ^e.at,
            reason: nil
          ],
          inc: [fetches: 1]
        ]
      ),
      []
    )
  end)

  fold(%Events.ExternalFetchFailed{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      {:external, e.number},
      from(x in External, where: x.resident_id == ^e.id and x.number == ^e.number),
      set: [status: "failed", reason: e.reason]
    )
  end)

  # ---- research (seshat#38) ----

  fold(%Events.ResearchAsked{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      {:research, e.number},
      %Research{
        resident_id: e.id,
        number: e.number,
        question: e.question,
        urls: e.urls || [],
        session_key: e.session_key,
        ledger: Map.get(e, :ledger),
        asked_by: actor_kind(e.actor) || "platform",
        status: "open",
        asked_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :number]
    )
  end)

  fold(%Events.ResearchAnswered{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      {:research, e.number},
      from(r in Research, where: r.resident_id == ^e.id and r.number == ^e.number),
      set: [status: "answered", path: e.path, sources: e.sources || [], settled_at: e.at]
    )
  end)

  fold(%Events.ResearchFailed{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      {:research, e.number},
      from(r in Research, where: r.resident_id == ^e.id and r.number == ^e.number),
      set: [status: "failed", reason: e.reason, settled_at: e.at]
    )
  end)

  fold(%Events.BookImported{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      {:book, e.slug},
      %Book{
        resident_id: e.id,
        slug: e.slug,
        title: e.title,
        author: e.author,
        identifier: e.identifier,
        rights: e.rights,
        caveat: e.caveat,
        units: e.units,
        titles: e.titles || [],
        imported_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :slug]
    )
  end)

  # A chapter reached (seshat#98): a history row; her place moves only
  # when the read advanced it.
  fold(%Events.BookUnitRead{} = e, metadata, fn multi ->
    multi =
      Multi.insert(
        multi,
        {:book_read, e.slug},
        %BookRead{
          resident_id: e.id,
          sequence: Map.get(metadata, :event_number, 0),
          slug: e.slug,
          unit: e.unit,
          mode: e.mode,
          advanced: e.advanced == true,
          via: e.via,
          at: e.at
        },
        on_conflict: :nothing,
        conflict_target: [:resident_id, :sequence]
      )

    if e.advanced == true,
      do:
        Multi.update_all(
          multi,
          {:book_place, e.slug},
          from(b in Book, where: b.resident_id == ^e.id and b.slug == ^e.slug),
          set: [current: e.unit, read_at: e.at]
        ),
      else: multi
  end)

  # A chapter marked unread again (seshat#127): a history row of its own,
  # the read it takes back kept; her place untouched.
  fold(%Events.BookUnitUnread{} = e, metadata, fn multi ->
    Multi.insert(
      multi,
      {:book_unread, e.slug},
      %BookRead{
        resident_id: e.id,
        sequence: Map.get(metadata, :event_number, 0),
        slug: e.slug,
        unit: e.unit,
        mode: "unread",
        advanced: false,
        via: e.via,
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :sequence]
    )
  end)

  fold(%Events.DigestAsked{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      {:digest, e.number},
      %Digest{
        resident_id: e.id,
        number: e.number,
        session_key: e.session_key,
        since: e.since,
        asked_by: actor_kind(e.actor) || "platform",
        status: "open",
        asked_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :number]
    )
  end)

  fold(%Events.DigestAnswered{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      {:digest, e.number},
      from(d in Digest, where: d.resident_id == ^e.id and d.number == ^e.number),
      set: [status: "answered", path: e.path, items: e.items || 0, settled_at: e.at]
    )
  end)

  fold(%Events.DigestFailed{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      {:digest, e.number},
      from(d in Digest, where: d.resident_id == ^e.id and d.number == ^e.number),
      set: [status: "failed", reason: e.reason, settled_at: e.at]
    )
  end)

  defp actor_kind(%{kind: kind}), do: Atom.to_string(kind)
  defp actor_kind(_other), do: nil

  # ---- the path history (seshat#144) ----

  # An event that carries its lineage records its rows; one from before
  # this build carries none, and its rows are the identity rebuild's
  # (`Lineages.derive/2`), whose rows land on the same keys, so neither
  # writes a row twice. Rows are inserted only, never updated.
  defp history(multi, %{lineage: nil}, _metadata, _rows), do: multi

  defp history(multi, e, metadata, rows) do
    # Its version on her library stream: the order the rebuild's
    # derivation keeps too, and what a fork's copied stream keeps.
    position = Map.get(metadata, :stream_version, 0)

    Enum.reduce(rows, multi, fn r, m ->
      Multi.insert(
        m,
        {:path_history, r.path},
        %PathHistory{
          resident_id: e.id,
          position: position,
          path: r.path,
          lineage: e.lineage,
          event: r.event,
          other_path: r.other_path,
          hash: r.hash,
          actor_kind: actor_kind(e.actor),
          why: r.why,
          at: e.at
        },
        on_conflict: :nothing,
        conflict_target: [:resident_id, :position, :path]
      )
    end)
  end

  defp opening(e, event), do: row(e, e.path, event, nil, e.hash)

  # The rows are `Lineages.step/2`'s, event for event: what it folds for
  # the aggregate and the rebuild, this records.
  defp row(_e, path, event, other, hash),
    do: %{path: path, event: event, other_path: other, hash: hash, why: nil}

  # An original's provenance (seshat#28): built with atom keys, read back
  # from the log with string keys; nil on every other adoption.
  defp provenance(%{provenance: %{} = p}, key),
    do: Map.get(p, key) || Map.get(p, String.to_existing_atom(key))

  defp provenance(_event, _key), do: nil
end
