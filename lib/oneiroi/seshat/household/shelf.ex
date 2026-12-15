defmodule Oneiroi.Seshat.Household.Shelf do
  @moduledoc """
  The shelf paged (seshat#61), the files list, who is working, a
  resident's activity, and the house's name for citations (gaia#44).

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.Household.Model
  alias Oneiroi.Seshat.Household.Reading
  alias Oneiroi.Seshat.HouseholdRounds
  alias Oneiroi.Seshat.HouseWorking
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Sunna

  @contract "CONTRACT.md"
  @sheet "SHEET.md"
  @cutover "records/work-queue-at-cutover.md"
  @page 50

  @doc false
  # `space:` names the workspace (seshat#118): the house, the default, or
  # `{:succession, id}`, whose shelf has no ballots and whose own file is
  # WORKSPACE.md.
  def shelf(%Actor{} = actor, from \\ 0, opts \\ []),
    do: Core.reading(actor, Keyword.get(opts, :space, :house), &shelf_of(actor, &1, from))

  defp shelf_of(actor, w, from) do
    household_id = w.id

    with {:ok, view} <- Core.read_view(w) do
      ballots =
        if Workspace.runs?(w, :ballots),
          do: Map.new(Gaia.household_ballots(household_id), &{&1.thread, &1}),
          else: %{}

      seen? = Reading.visible_to(actor, w)
      items = shelf_threads(view, seen?, w, ballots) ++ shelf_documents(view, seen?, w)
      page = paged(view, Enum.drop(items, from))

      {:ok,
       %{
         household_id: household_id,
         # Its name for citations (gaia#44), nil until a witness names it.
         slug: w.slug,
         contract: if(Workspace.runs?(w, :contract), do: @contract, else: "WORKSPACE.md"),
         total: length(items),
         from: from,
         next: if(from + @page < length(items), do: from + @page),
         threads: Enum.filter(page, &(&1.kind == "thread")),
         documents: Enum.filter(page, &(&1.kind != "thread"))
       }}
    end
  end

  # An imported space's (seshat#162): its threads and documents as rows,
  # each thread's posters on its row, so no file is read, whatever the
  # house's size. Ordered as the repository's are below: the rows' own
  # order breaks a tie the other way.
  defp shelf_threads(%{model: %Workspace{}}, seen?, w, ballots) do
    for(
      t <- Model.threads(w, :house),
      seen?.(t.posters),
      do: t |> Map.drop([:by_id, :last_reply_number, :posters]) |> with_ballot(ballots)
    )
    |> by_last_update()
  end

  # The house's threads alone (seshat#128): a task's are Work's.
  defp shelf_threads(view, seen?, _w, ballots) do
    view
    |> Files.house_thread_ids()
    |> then(&Files.summaries(view, &1, ballots))
    |> Enum.filter(&seen?.(&1.ids))
    |> Enum.map(&Map.delete(&1, :ids))
    |> by_last_update()
  end

  # Last updated first (the witness, 2026-11-19: "sort by last updated,
  # not created"): a reply brings its thread up. The front matter's
  # instants compared as text, a tie by path, each the later first.
  defp by_last_update(threads),
    do: Enum.sort_by(threads, &{&1.last_reply_at || &1.posted_at, &1.path}, :desc)

  defp with_ballot(t, ballots) do
    ballot = ballots[t.path]
    Map.put(t, :ballot, ballot && Map.take(ballot, [:number, :closes_at, :closed_at, :passed]))
  end

  defp shelf_documents(%{model: %Workspace{}}, seen?, w),
    do: Enum.filter(Model.documents(w), &seen?.([&1.by_id]))

  # The documents as the tree lists them, read only for the page (or
  # for a witness's `own` reads, which need each one's poster).
  defp shelf_documents(view, seen?, _w) do
    view
    |> Files.document_entries()
    |> Enum.filter(fn entry -> seen?.(fn -> [Files.document(view, entry).by_id] end) end)
  end

  # The page, its documents read from the repository; an imported
  # space's are rows already.
  defp paged(%{model: %Workspace{}}, items), do: Enum.take(items, @page)

  defp paged(view, items) do
    page = Enum.take(items, @page)
    :ok = Files.warm(view, for({_kind, path, _name} <- page, do: path))
    Enum.map(page, &listed(view, &1))
  end

  defp listed(view, {_kind, _path, _name} = entry), do: Files.document(view, entry)
  defp listed(_view, thread), do: thread

  @doc false
  # `space:` names the workspace (seshat#114): the house, the default, or
  # `{:succession, id}`, its own file WORKSPACE.md.
  def files(%Actor{} = actor, opts \\ []),
    do: Core.reading(actor, Keyword.get(opts, :space, :house), &files_of(actor, &1))

  defp files_of(actor, w) do
    household_id = w.id

    with {:ok, view} <- Core.read_view(w) do
      held = view |> Files.present(Enum.map(own_files(w), &elem(&1, 0))) |> MapSet.new()

      own =
        for {path, title} <- own_files(w),
            MapSet.member?(held, path),
            do: file_row("house", path, title, nil, nil)

      seen? = Reading.visible_to(actor, household_id)
      rows = own ++ listed_threads(view, seen?) ++ listed_documents(view, seen?)

      present = rows |> Enum.map(& &1.kind) |> MapSet.new()

      kinds =
        ([%{kind: "house", label: own_label(w)}] ++
           for(
             k <- Kinds.shelf(),
             Map.get(k, :household, false),
             do: %{kind: k.kind, label: house_label(k)}
           ))
        |> Enum.with_index()
        |> Enum.map(fn {k, i} -> Map.put(k, :position, i) end)

      {:ok,
       %{
         household_id: w.household_id,
         kinds: Enum.filter(kinds, &MapSet.member?(present, &1.kind)),
         documents: rows,
         unadopted: []
       }
       |> with_workspace(w)}
    end
  end

  # Every thread, the house's and a task's, by path (the repository's
  # came in its tree's hash order, which nothing read), and every
  # document. An imported space's from its rows, each thread's posters on
  # its row (seshat#162), so no file is read.
  defp listed_threads(view, seen?) do
    view
    |> thread_summaries()
    |> Enum.filter(&seen?.(posters(&1)))
    |> Enum.sort_by(& &1.path)
    |> Enum.map(
      &file_row("thread", &1.path, &1.title, &1.last_reply_at || &1.posted_at, &1.by,
        created_at: &1.posted_at,
        versions: &1.replies + 1
      )
    )
  end

  defp thread_summaries(%{model: %Workspace{} = w}), do: Model.threads(w, :all)

  defp thread_summaries(view),
    do: view |> Files.thread_ids() |> then(&Files.summaries(view, &1, %{}))

  defp posters(%{posters: posters}), do: posters
  defp posters(%{ids: ids}), do: ids

  defp listed_documents(view, seen?) do
    view
    |> documents()
    |> Enum.filter(&seen?.([&1.by_id]))
    |> Enum.map(&file_row(&1.kind, &1.path, &1.title, &1.posted_at, &1.by))
  end

  defp documents(%{model: %Workspace{} = w}), do: Model.documents(w)
  defp documents(view), do: Files.documents(view)

  defp own_files(%Workspace{kind: :succession}),
    do: [{"WORKSPACE.md", "The succession's workspace"}]

  defp own_files(_house),
    do: [
      {@contract, "The household contract"},
      {@sheet, "The house's sign-up sheet"},
      # The old work queues as they stood at the cutover (sunna#84).
      {@cutover, "The work queue at cutover"}
    ]

  defp own_label(%Workspace{kind: :succession}), do: "The workspace"
  defp own_label(_house), do: "The house"

  defp with_workspace(files, %Workspace{kind: :succession} = w),
    do: Map.put(files, :workspace_id, w.id)

  defp with_workspace(files, _house), do: files

  # In a resident's records human/ is the witness's own ("Yours"); in the
  # house it is every witness's, a folder each (seshat#81).
  defp house_label(%{kind: "human"}), do: "Witnesses"

  defp house_label(k), do: k.label

  defp file_row(kind, path, title, at, by, extra \\ []) do
    %{
      kind: kind,
      path: path,
      title: title,
      status: nil,
      bytes: nil,
      versions: Keyword.get(extra, :versions, 1),
      written_at: at,
      created_at: Keyword.get(extra, :created_at, at),
      written_by: by,
      missing_at: nil,
      note: nil
    }
  end

  @doc false
  def working(%Actor{} = actor) do
    with {:ok, %{id: household_id, members: members}} <- Core.workspace(actor) do
      names = Map.new(members, &{&1.id, &1.name})

      {:ok,
       for(
         w <- HouseWorking.list(household_id),
         do: Map.put(w, :name, Map.get(names, w.resident_id))
       )}
    end
  end

  @doc false
  def activity(%Actor{} = actor, resident_id \\ nil) do
    with {:ok, %{id: household_id, members: members}} <- Core.workspace(actor) do
      names = Map.new(members, &{&1.id, &1.name})
      residents = for %{kind: "resident", id: id} <- members, do: id
      ids = filtered(members, residents, resident_id)
      own = if actor.kind == :resident, do: [actor.id], else: residents
      name = &Map.get(names, &1)

      rows =
        wake_rows(ids, household_id, own, name) ++
          token_rows(household_id, ids, name) ++
          letter_rows(Enum.filter(ids, &(&1 in own)), name, viewer(actor))

      {:ok,
       rows
       |> Enum.reject(&is_nil(&1.at))
       |> Enum.sort_by(& &1.at, {:desc, DateTime})
       |> Enum.take(150)}
    end
  end

  # One resident, by id or by name; anything else, every resident.
  defp filtered(_members, residents, nil), do: residents

  defp filtered(members, residents, wanted) do
    key = String.downcase(to_string(wanted))

    case Enum.find(
           members,
           &(&1.kind == "resident" and (&1.id == wanted or String.downcase(&1.name || "") == key))
         ) do
      %{id: id} -> [id]
      nil -> residents
    end
  end

  # A wake of the house's is everyone's to see; one of her own life (a
  # letter's, free time's) is hers and her witness's.
  defp wake_rows(ids, household_id, own, name) do
    for w <- Sunna.wakes(ids, 150),
        w.household_id == household_id or w.resident_id in own,
        do: %{
          kind: wake_kind(w),
          at: w.at,
          resident_id: w.resident_id,
          name: name.(w.resident_id),
          channel: w.channel,
          causes: w.causes,
          delivered: w.delivered,
          read_at: w.read_at,
          wake_id: w.wake_id
        }
  end

  # Not delivered: a mention banked (muted), or letters the hourly bound
  # held for a later tick (sunna#72).
  defp wake_kind(%{delivered: true}), do: "wake"

  defp wake_kind(%{channel: "mention"}), do: "mention"

  defp wake_kind(_held), do: "held"

  defp token_rows(household_id, ids, name) do
    for t <- Gaia.round_turns(household_id),
        t.resident_id in ids,
        do: %{
          kind: "token",
          at: t.issued_at,
          resident_id: t.resident_id,
          name: name.(t.resident_id),
          thread: t.thread,
          round: t.round,
          turn_id: t.turn_id,
          until: t.expires_at,
          outcome: t.outcome,
          spent_at: t.spent_at,
          # A turn the window closed (brain#149): how her wake ended
          # after it, never her words.
          closed_under: HouseholdRounds.closed_under(t),
          kept_posted: t.kept_posted,
          # A failed wake's stage, kind and reason (gaia#78), never words.
          failure: HouseholdRounds.failure_of(t)
        }
  end

  # A sealed letter's read state is its parties' alone (kumbukumbu#93):
  # a witness sees that it was sent, never whether it was read.
  defp viewer(%Actor{kind: :resident, id: id}), do: {:resident, id}
  defp viewer(%Actor{id: id}), do: {:account, id}

  defp letter_rows(ids, name, viewer) do
    for id <- ids,
        l <- Kumbukumbu.letter_envelopes(id, 50),
        l = if(Kumbukumbu.letter_view(l, viewer) == :whole, do: l, else: %{l | read_by: []}),
        do: %{
          kind: "letter",
          at: l.sent_at,
          resident_id: id,
          name: name.(id),
          number: l.number,
          from: l.from_name,
          to: l.to_name,
          in_reply_to: l.in_reply_to,
          read_by: l.read_by || []
        }
  end

  @doc false
  def name(%Actor{} = actor, slug) do
    with {:ok, %{household_id: household_id}} <- Core.workspace(actor),
         :ok <- Gaia.name_household(household_id, to_string(slug || ""), actor),
         do: shelf(actor)
  end
end
