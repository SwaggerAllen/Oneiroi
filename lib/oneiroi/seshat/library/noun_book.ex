defmodule Oneiroi.Seshat.Library.NounBook do
  @moduledoc """
  Repository-owned history. The history blob is the compare-and-swap
  condition for the whole edit, including both sides of a split. The
  readable copies and the history advance in one repository commit.
  """
  require Logger

  import Ecto.Query, only: [from: 2]
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.ContentCache
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Annotations
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Library.NounView
  alias Oneiroi.Seshat.Library.PortraitImport
  alias Oneiroi.Seshat.Store.MemoryFiling
  alias Oneiroi.Seshat.Store.NounEvent
  alias Oneiroi.Seshat.Store.NounHead
  alias Oneiroi.SimaQian

  @path "nouns/history.json"
  @once {__MODULE__, :once}

  # The router and the worker by name: they reach back into this module.
  @router :"Elixir.Oneiroi.Seshat.Library.NounHistoryRouter"
  @worker :"Elixir.Oneiroi.Seshat.Library.NounHistoryImportWorker"

  @doc """
  Runs `fun` with each resident's book read at most once in this process
  while it runs (a turn's assembly, rechecks and capture read the same
  book), unless a save in this process moves it on, which drops what was
  read.
  """
  def once(fun) do
    if Process.get(@once) do
      fun.()
    else
      Process.put(@once, %{})

      try do
        fun.()
      after
        Process.delete(@once)
      end
    end
  end

  @doc """
  The history as `load/1` reads it, from the head `files` names (`{:ok,
  %{path => blob sha}}`): its parse held under her and the blob's sha
  (apsu#79), so an unchanged book is neither read nor parsed again. Inside
  `once/1` the book this process holds at that sha is used first, and a
  miss reads through the cache and is held. A head without the file, or
  one not read, is `load/1`'s.
  """
  def load_at(id, {:ok, %{@path => sha}}) when is_binary(sha) do
    case Process.get(@once) do
      %{^id => {_, ^sha} = book} -> book
      _ -> cached(id, sha)
    end
  end

  def load_at(id, _files), do: load(id)

  defp cached(id, sha) do
    parsed =
      ContentCache.fetch(:noun_book, id, sha, fn ->
        with {:ok, body} <- SimaQian.repo_blob({:resident, id}, sha),
             do: {:ok, Jason.decode!(body)}
      end)

    case parsed do
      {:ok, events} -> hold(id, {events, sha})
      _unread -> load(id)
    end
  end

  def load(id) do
    case Process.get(@once) do
      %{^id => book} -> book
      _ -> hold(id, fetch(id))
    end
  end

  defp hold(id, book) do
    case Process.get(@once) do
      %{} = held -> Process.put(@once, Map.put(held, id, book))
      nil -> :ok
    end

    book
  end

  defp fetch(id) do
    case SimaQian.repo_read({:resident, id}, @path) do
      {:ok, body, sha} -> {Jason.decode!(body), sha}
      {:error, %{kind: :sima_qian_repos_absent}} -> migrate(id)
      {:error, error} -> raise "Cannot read noun history: #{inspect(error)}"
    end
  end

  defp migrate(id) do
    case PortraitImport.rows(id, &row/4) do
      [] ->
        {[], nil}

      rows ->
        case save(id, {[], nil}, rows, Oneiroi.Actor.platform()) do
          {:ok, _} -> load(id)
          {:error, %{kind: :sima_qian_repos_conflict}} -> load(id)
          {:error, e} -> raise "Portrait migration failed: #{inspect(e)}"
        end
    end
  end

  def save(id, {rows, base}, changes, actor, opts \\ []) do
    all = rows ++ changes
    before = if opts[:all_copies], do: %{}, else: copies(live(id, rows))

    # Only the side files the changes moved: rewriting every noun's on
    # each observation made a write cost the whole book.
    copies =
      for {path, text} <- copies(live(id, all)), Map.get(before, path) != text do
        {:put, path, text, :any}
      end

    text = Jason.encode!(all, pretty: true)
    log = if base, do: {:put, @path, text, base}, else: {:create, @path, text}

    forget(id)

    with {:ok, _} = written <-
           SimaQian.repo_write(
             {:resident, id},
             [log | copies],
             "Noun history: #{hd(changes)["op"]}",
             SimaQian.repo_author(actor)
           ) do
      # The history's rows follow the repository (seshat/library#2): a record
      # that does not land is mended by the next import, which a turn
      # queues when the blob it reads is not the rows'.
      record(id, length(rows), changes, length(all), blob(text), actor)
      written
    end
  end

  # The blob sha git gives `text`: what the tree names the history by.
  defp blob(text),
    do: :crypto.hash(:sha, "blob #{byte_size(text)}\0" <> text) |> Base.encode16(case: :lower)

  # The history's rows go as their JSON text (`Events.NounHistoryWritten`).
  defp record(id, from, rows, total, blob_sha, actor) do
    %Commands.RecordNounHistory{
      actor: actor,
      at: Clock.now(),
      id: id,
      from: from,
      rows: Jason.encode!(rows),
      total: total,
      blob_sha: blob_sha
    }
    |> @router.dispatch_sited()
    |> case do
      {:ok, _events} ->
        :ok

      # Recorded, its read copy late: the rows are recorded, and nothing
      # is said to have failed (seshat/library#7).
      {:error, %{cause: :consistency_timeout}} ->
        :ok

      {:error, e} = error ->
        Logger.warning(
          "seshat: a noun history save's rows were not recorded (Oneiroi.Seshat.Library.NounBook.record/6); the next import mends them (seshat/library#2)",
          [resident_id: id] ++ Oneiroi.Error.metadata(e)
        )

        error
    end
  end

  # How many entries one import event carries: the history goes in
  # chunks, so no event is the book's size. A bound, not measured.
  @chunk 200

  @doc """
  Her noun history recorded whole as rows (seshat/library#2), from the
  repository as it is now: the one-time import of a book written before
  the rows were, and the mend of rows that no longer match the
  repository's blob. Chunked, each chunk naming the history's total and
  blob, so the rows past a shorter history go.
  """
  def import_history(id, actor \\ Oneiroi.Actor.platform()) do
    {rows, sha} = fetch(id)
    chunks = if rows == [], do: [[]], else: Enum.chunk_every(rows, @chunk)

    chunks
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {chunk, i}, :ok ->
      case record(id, i * @chunk, chunk, length(rows), sha, actor) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp forget(id) do
    case Process.get(@once) do
      %{} = held -> Process.put(@once, Map.delete(held, id))
      nil -> :ok
    end
  end

  defp copies([]), do: %{}

  defp copies(rows) do
    for doc <- NounView.project(rows, fn _ -> true end),
        text = Jason.encode!(doc, pretty: true),
        side <- doc.sides,
        into: %{},
        do: {side_path(side), text}
  end

  defp side_path("noun/" <> ref), do: "nouns/" <> ref <> ".json"

  @doc """
  The rows a reader may see of `rows`: a GOALS.md migration's rows only
  once her GOALS.md is cut over to that migration (kumbukumbu/memory#11),
  so nothing an unfinished or superseded run made is visible anywhere.
  """
  def live(id, rows) do
    if Enum.any?(rows, &is_binary(&1["migration"])),
      do: live_as(rows, AgathosDaimon.goals_cut_over(id)),
      else: rows
  end

  @doc "`live/2` as if her GOALS.md were cut over to `cut`."
  def live_as(rows, cut),
    do: Enum.reject(rows, &(is_binary(&1["migration"]) and &1["migration"] != cut))

  @doc "Whether a row reaches `reader`: `:dyad` (her and him, every part), her witness's direct read, or an audience."
  def reach_predicate(_id, :dyad, _rows), do: fn _ -> true end

  # Past the dyad with no audience named: the common room's parts alone,
  # never a domain's, so it is narrower than any audience's own.
  def reach_predicate(id, :past_dyad, rows) do
    protected = protected_sources(id, rows)

    fn e ->
      e["labels"] in [[%{"kind" => "common_room"}], []] and not MapSet.member?(protected, e["id"])
    end
  end

  def reach_predicate(id, reader, rows), do: predicate(id, reader, rows)

  def row(op, noun, actor, fields) do
    prefix = if op in ~w(first observe), do: "observation", else: op

    Map.merge(
      %{
        "id" => new_id(prefix),
        "op" => op,
        "noun" => noun,
        "actor" => actor,
        "recorded" => DateTime.to_iso8601(Clock.now()),
        "labels" => []
      },
      fields
    )
  end

  def new_id(kind), do: kind <> "/" <> Ecto.UUID.generate()

  def read(id, reader, room \\ []) do
    {events, _} = load(id)
    events = live(id, events)
    filings = if reader == :resident and events != [], do: filings(id, room), else: []
    holds = for f <- filings, f.effect["state"] == "active", do: hold(f)
    visible = predicate(id, reader, events)
    # The shared ledger decides the current state and room on every read.
    rows = Enum.reject(events, &(&1["op"] == "report")) ++ reports(filings, events)
    {NounView.project(rows, visible, holds), filings}
  end

  # `book`, when given, is what `load/1` read: a caller inside a read
  # transaction loads it first, since the load reads the repository.
  def ambient(id, room, scope, book \\ nil) do
    {events, _} = book || load(id)
    events = live(id, events)
    inputs = for e <- events, do: %{citation: e["id"], labels: e["labels"]}
    admitted = Kumbukumbu.common_recall_admit(id, inputs, room)
    allowed = MapSet.new(admitted, & &1.citation)
    limits = for e <- events, e["op"] == "narrow", into: %{}, do: {e["part"], e["id"]}
    protected = protected_sources(id, events)

    reachable = fn e ->
      MapSet.member?(allowed, Map.get(limits, e["id"], e["id"])) and
        not MapSet.member?(protected, e["id"])
    end

    active =
      if events == [],
        do: [],
        else: Enum.filter(filings(id, scope), &(&1.effect["state"] == "active"))

    project = fn holds -> NounView.project(events, reachable, Enum.map(holds, &hold/1)) end
    {project.(active), for(f <- active, do: {f, project.(List.delete(active, f))})}
  end

  # ---- the entries some evidence names (seshat/library#2) ----

  @doc """
  Her noun history as a turn's recall reaches it (seshat/library#2): the
  entries her active holds name, with what they depend on, read from the
  history's rows and admitted in the statement that reads them by
  `admission`'s room, the turn's carried citations aside, as `ambient/4`
  admits the book whole. `grow/2` adds the entries some evidence names,
  and `docs/1` projects what is held, as `ambient/4` does. `files`,
  the tree the turn read, says whether the rows are the repository's
  history: when its blob is not theirs, an import is queued to mend
  them, and the turn reads the rows as they are.
  """
  def reach(id, admission, room, scope, files, book \\ nil) do
    case head(id) do
      nil ->
        # Rows never recorded: the book as the repository holds it, whole,
        # as before, until its import lands; `book`, read before the
        # turn's transaction (`unrecorded/2`).
        %{empty: true, stale: true, whole: ambient(id, room, scope, book || load_at(id, files))}

      head ->
        empty = head.total == 0

        active =
          if empty,
            do: [],
            else: Enum.filter(filings(id, scope), &(&1.effect["state"] == "active"))

        reach = %{
          id: id,
          room: room(admission),
          empty: empty,
          stale: stale?(head, files),
          whole: nil,
          active: active,
          rows: %{},
          asked: MapSet.new()
        }

        grow(reach, Enum.map(active, & &1.subject))
    end
  end

  @doc """
  The nouns whose history entries' words cite any of `citations`
  (`<slug>:<kind>/<ref>`), read by what the entries cite and never the
  book whole (kumbukumbu/retrieval#7), as `{:ok, names}`, each a name
  `read_named/5` reads; `:unfolded` while her rows do not yet keep what
  they cite (never recorded, or recorded before they did).
  """
  @spec citing(String.t(), [String.t()]) :: {:ok, [String.t()]} | :unfolded
  def citing(_id, []), do: {:ok, []}

  def citing(id, citations) do
    case head(id) do
      %{cites_folded: true} ->
        nouns =
          Scope.resident(id, fn ->
            Repo.all(
              from(n in NounEvent,
                where: n.resident_id == ^id and fragment("? && ?", n.cites, ^citations),
                where: not is_nil(n.noun),
                distinct: true,
                select: n.noun
              )
            )
          end)

        {:ok, nouns}

      _unfolded ->
        :unfolded
    end
  end

  @doc """
  Her book read whole from the tree `files` names when its rows were
  never recorded (seshat/library#2), for `reach/6` to read from until the
  import lands; nil when the rows are there. A repository read, so it is
  made before any transaction.
  """
  def unrecorded(id, files), do: if(is_nil(head(id)), do: load_at(id, files))

  # Her history's head: the rows' blob and total, nil before her import.
  defp head(id),
    do: Scope.resident(id, fn -> Repo.one(from(h in NounHead, where: h.resident_id == ^id)) end)

  defp room(nil), do: :all
  defp room(%{room: %{person: person, domain: domain}}), do: {person, domain}
  # Every domain of hers (kumbukumbu/retrieval#14), as the database's check names it.
  defp room(%{room: :all}), do: {"*", "*"}
  defp room(_common), do: {nil, nil}

  # Whether the tree the turn read names another blob of the history than
  # the rows are: the caller queues the import that mends them.
  defp stale?(head, {:ok, %{@path => sha}}) when is_binary(sha), do: head.blob_sha != sha
  defp stale?(_head, _files), do: false

  @doc "Queues an import for every resident whose history's rows were never recorded (seshat/library#2), or were recorded before the rows kept what their words cite; a fork's copy too, as hers is read."
  def queue_unimported do
    done =
      Scope.platform(fn ->
        # oneiroi:allow tenant_predicate: the sweep reads every resident's head under the platform scope
        Repo.all(from(h in NounHead, where: h.cites_folded, select: h.resident_id))
      end)
      |> MapSet.new()

    for r <- AgathosDaimon.residents(), not MapSet.member?(done, r.id), do: queue_import(r.id)
    :ok
  end

  @doc "Queues her history's import (`import_history/2`), one job while one waits."
  def queue_import(id) do
    Jobs.enqueue(@worker, %{"resident_id" => id},
      unique: [
        period: :infinity,
        keys: [:resident_id],
        states: [:available, :scheduled, :retryable]
      ]
    )

    :ok
  end

  @doc """
  `reach` with the entries `names` name (an entry's id, a noun's, or a
  portrait's path) and every entry those depend on: their nouns' every
  entry and the merges and splits joining them, their sources, what
  they require and link, and the entries that narrow, supersede or
  disagree with them, until nothing new is named.
  """
  def grow(%{empty: true} = reach, _names), do: reach

  def grow(reach, names) do
    asked = reach.asked
    names = names |> Enum.uniq() |> Enum.reject(&MapSet.member?(asked, &1))
    step(%{reach | asked: MapSet.union(asked, MapSet.new(names))}, names, [])
  end

  defp step(reach, [], []), do: reach

  defp step(reach, ids, nouns) do
    have = Map.keys(reach.rows)
    portraits = for "portraits/" <> _ = p <- ids, ref <- [p, p <> ".md"], do: ref

    query =
      from(n in NounEvent,
        where: n.resident_id == ^reach.id and n.position not in ^have,
        where:
          n.event_id in ^ids or n.part in ^ids or n.supersedes in ^ids or n.disagrees in ^ids or
            n.noun in ^(ids ++ nouns) or n.other in ^(ids ++ nouns) or n.portrait in ^portraits
      )

    found = Scope.resident(reach.id, fn -> Repo.all(select(query, reach.room)) end)
    rows = Map.merge(reach.rows, Map.new(found, &{&1.position, &1}))

    asked = reach.asked
    next = named_by(found, asked)

    step(%{reach | rows: rows, asked: MapSet.union(asked, MapSet.new(next))}, next, [])
  end

  # What the entries found name that is not yet asked for.
  defp named_by(found, asked) do
    for n <- found,
        name <- [n.event_id, n.noun, n.other, n.source | n.requires ++ n.links],
        is_binary(name),
        not MapSet.member?(asked, name),
        uniq: true,
        do: name
  end

  # Each entry with whether the room admits it, and its words only where
  # it does; a narrowing entry refused keeps what the projection's
  # reach reads of it. `:all` reads every entry whole.
  defp select(query, :all),
    do:
      from(n in query,
        select: %{
          position: n.position,
          event_id: n.event_id,
          noun: n.noun,
          other: n.other,
          source: n.source,
          requires: n.requires,
          links: n.links,
          admitted: true,
          row: n.row
        }
      )

  defp select(query, {person, domain}),
    do:
      from(n in query,
        select: %{
          position: n.position,
          event_id: n.event_id,
          noun: n.noun,
          other: n.other,
          source: n.source,
          requires: n.requires,
          links: n.links,
          admitted: fragment("kumbukumbu_recall_in_reach(?, ?, ?)", n.labels, ^person, ^domain),
          row:
            fragment(
              "CASE WHEN kumbukumbu_recall_in_reach(?, ?, ?) THEN ? ELSE jsonb_build_object('id', ?, 'op', ?, 'part', ?, 'noun', ?, 'labels', to_jsonb(?)) END",
              n.labels,
              ^person,
              ^domain,
              n.row,
              n.event_id,
              n.op,
              n.part,
              n.noun,
              n.labels
            )
        }
      )

  @doc """
  What `ambient/4` gives over the entries `reach` holds (seshat/library#2):
  the docs with her active holds, and each hold's alternative without it.
  """
  def docs(%{whole: {_docs, _alternatives} = whole}), do: whole
  def docs(%{empty: true}), do: {[], []}

  def docs(reach) do
    entries = reach.rows |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))
    events = live(reach.id, Enum.map(entries, & &1.row))
    allowed = for e <- entries, e.admitted, into: MapSet.new(), do: e.row["id"]
    limits = for e <- events, e["op"] == "narrow", into: %{}, do: {e["part"], e["id"]}
    protected = protected_sources(reach.id, events)

    reachable = fn e ->
      MapSet.member?(allowed, Map.get(limits, e["id"], e["id"])) and
        not MapSet.member?(protected, e["id"])
    end

    active = reach.active
    project = fn holds -> NounView.project(events, reachable, Enum.map(holds, &hold/1)) end
    {project.(active), for(f <- active, do: {f, project.(List.delete(active, f))})}
  end

  @doc """
  Her event nouns' ids, read from the recorded entries alone, never the
  book whole (kumbukumbu/memory#20): a noun created as an event or given
  the kind since. `:unrecorded` before her import lands.
  """
  def event_nouns(id) do
    case head(id) do
      nil ->
        :unrecorded

      %{total: 0} ->
        []

      _ ->
        query =
          from(n in NounEvent,
            where: n.resident_id == ^id and n.op in ["create", "kind"],
            where: fragment("?->>'kind'", n.row) == "event",
            distinct: true,
            select: n.noun
          )

        Scope.resident(id, fn -> Repo.all(query) end)
    end
  end

  @doc """
  `read/3` over the entries `names` name and what they depend on
  (seshat/library#2), never the book whole; with `backlinks`, the entries
  that link to any noun among them too, so each doc's backlinks are the
  whole book's.
  """
  def read_named(id, reader, room, names, backlinks \\ false) do
    case head(id) do
      nil ->
        # Rows never recorded: the book whole, as before, until its import.
        read(id, reader, room)

      head ->
        named(id, reader, room, names, backlinks and head.total > 0, head.total == 0)
    end
  end

  defp named(id, reader, room, names, backlinks, empty) do
    reach =
      grow(%{id: id, room: :all, empty: empty, active: [], rows: %{}, asked: MapSet.new()}, names)

    reach = if backlinks, do: linking(reach), else: reach
    events = reach.rows |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1).row)
    events = live(id, events)
    filings = if reader == :resident and events != [], do: filings(id, room), else: []
    holds = for f <- filings, f.effect["state"] == "active", do: hold(f)
    visible = predicate(id, reader, events)
    rows = Enum.reject(events, &(&1["op"] == "report")) ++ reports(filings, events)
    {NounView.project(rows, visible, holds), filings}
  end

  # The entries linking to a noun `reach` holds, with what they depend on.
  defp linking(reach) do
    nouns = for {_, e} <- reach.rows, n <- [e.noun, e.other], is_binary(n), uniq: true, do: n
    have = Map.keys(reach.rows)

    linked =
      Scope.resident(reach.id, fn ->
        Repo.all(
          from(n in NounEvent,
            where: n.resident_id == ^reach.id and n.position not in ^have,
            where: fragment("? && ?", n.links, ^nouns),
            select: n.event_id
          )
        )
      end)

    grow(reach, Enum.filter(linked, &is_binary/1))
  end

  @doc """
  Every noun part recall by meaning may embed (kumbukumbu/retrieval#4),
  projected with no hold: classified or not, none private and none drawn
  from a private turn. The selection still admits each part per turn by
  its room, and a hold still keeps it out (`ambient/5`).
  """
  def embeddable(id) do
    {events, _} = load(id)
    events = live(id, events)
    protected = protected_sources(id, events)

    NounView.project(events, fn e ->
      Kumbukumbu.common_recall_embeddable?(e["labels"]) and
        not MapSet.member?(protected, e["id"])
    end)
  end

  defp filings(_, :outside), do: []

  defp filings(id, room) do
    Scope.resident(id, fn ->
      Repo.all(
        from(f in MemoryFiling,
          where: f.resident_id == ^id and f.kind == "handling",
          order_by: f.number
        )
      )
    end)
    |> Enum.filter(&Annotations.effect_visible?(&1.effect, room))
  end

  # Keep the resident's export complete without replaying a second effect
  # lifecycle. The filing number and move ordinal make retries idempotent.
  def archive_report(%{kind: "handling"} = filing, actor) do
    {events, _} = book = load(filing.resident_id)
    [event] = reports([filing], events)
    key = event["id"] <> "/" <> to_string(length(event["moves"]))
    change = Map.merge(event, %{"id" => key, "recorded" => filing.effect["since"]})

    if Enum.any?(events, &(&1["id"] == key)) do
      :ok
    else
      with {:ok, _} <- save(filing.resident_id, book, [change], actor), do: :ok
    end
  end

  def archive_report(_, _), do: :ok

  defp reports(filings, events) do
    for f <- filings, target = Enum.find(events, &(&1["id"] == f.subject)), target do
      %{
        "id" => "filing/#{f.number}",
        "op" => "report",
        "noun" => target["noun"],
        "recorded" => DateTime.to_iso8601(f.filed_at),
        "actor" => f.filed_by,
        "reason" => f.reason,
        "part" => f.subject,
        "state" => f.effect["state"],
        "moves" => Enum.map(f.effect["moves"], &Map.take(&1, ~w(at move state))),
        "labels" => target["labels"] ++ f.effect["domains"],
        "source" => target["source"]
      }
    end
  end

  @event_reasons ~w(occurrence_miscomputed observation_misplaced)

  # What a filing's effect holds out: a part by its id, or for an event's
  # reason what its own fold holds (seshat/memory_reports#5).
  defp hold(%{reason: reason, effect: e, number: n}) when reason in @event_reasons,
    do: %{reason: reason, target: e["target"], number: n}

  defp hold(f), do: f.subject

  defp predicate(_, :resident, _), do: fn _ -> true end
  defp predicate(id, {:witness, account}, _), do: fn e -> witness?(id, account, e) end

  defp predicate(id, %{} = audience, events) do
    protected = protected_sources(id, events)

    fn e ->
      input = %{id: e["id"], labels: labels(e["labels"])}

      # A link to her witness's dates reaches her and him alone
      # (kumbukumbu/memory#21): a date carries no domain of its own.
      not MapSet.member?(protected, e["id"]) and e["dates"] in [nil, []] and
        Kumbukumbu.noun_reach(id, [input], audience).allowed != []
    end
  end

  # A source can be sealed after the observation was recorded.
  defp protected_sources(id, events) do
    sources =
      for e <- events,
          "transcript/" <> ref <- [e["source"] | e["sources"] || []],
          [_, turn] <- [String.split(ref, "/", parts: 2)],
          do: {e["id"], turn}

    labels = Kumbukumbu.common_recall_labels(id, Enum.map(sources, &elem(&1, 1)))

    for {part, turn} <- sources,
        %{"kind" => "private"} in Map.get(labels, turn, []),
        into: MapSet.new(),
        do: part
  end

  defp labels([]), do: :unclassified

  defp labels(rows) do
    if Enum.all?(rows, &(&1["domain"] || &1["kind"] == "common_room")) do
      Enum.map(rows, fn
        %{"kind" => "common_room"} -> %{person: "*", domain: "common-room"}
        l -> %{person: l["person"], domain: l["domain"]}
      end)
    else
      :private
    end
  end

  defp witness?(id, account, e) do
    Enum.all?(e["labels"], fn
      %{"domain" => d, "person" => p} ->
        p in ["account:#{account}", "resident:#{id}"] and AgathosDaimon.domain_declared?(id, p, d)

      %{"kind" => "private"} ->
        false

      _ ->
        true
    end) and Enum.all?([e["source"] | e["sources"] || []], &direct?(id, account, &1))
  end

  defp direct?(id, account, "transcript/" <> ref) do
    with [key, turn] <- String.split(ref, "/", parts: 2),
         {:ok, _} <- Kumbukumbu.visible_session({:account, account}, key) do
      not Kumbukumbu.turn_sealed?(id, key, turn)
    else
      _ -> false
    end
  end

  defp direct?(id, _, "journal/" <> _), do: AgathosDaimon.switch_on?(id, "witness_reads")
  defp direct?(_, _, _), do: true
end
