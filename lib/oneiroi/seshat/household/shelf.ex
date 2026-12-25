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
  alias Oneiroi.Seshat.Household.Contract
  alias Oneiroi.Seshat.Household.Retrieval
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Turns
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.Sunna

  @contract "CONTRACT.md"
  @sheet "SHEET.md"
  @cutover "records/work-queue-at-cutover.md"
  @page 50

  @doc false
  # `space:` names the workspace (seshat#118): the house, the default, or
  # `{:succession, id}`, whose shelf has no ballots and whose own file is
  # WORKSPACE.md.
  def shelf(%Actor{} = actor, from \\ 0, opts \\ []) do
    case Workspace.core_reading(
           actor,
           Keyword.get(opts, :space, :house),
           &shelf_of(&1, from, actor, opts)
         ) do
      {:error, %{kind: :seshat_household_witness_reads_off}} when from == 0 ->
        with {:ok, contract} <- Contract.contract(actor) do
          {:ok,
           %{contract: contract, notice: "Threads and documents are closed by witnesses_read."}}
        end

      result ->
        result
    end
  end

  defp shelf_of(w, from, actor, opts) do
    household_id = w.id

    with {:ok, view} <- Workspace.core_read_view(w) do
      ballots =
        if Workspace.runs?(w, :ballots),
          do: Map.new(Gaia.household_ballots(household_id), &{&1.thread, &1}),
          else: %{}

      items = shelf_threads(view, w, ballots) ++ shelf_documents(view, w)
      items = permitted(items, view, w, actor, opts)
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
  # so no file is read, whatever the house's size. Ordered as the
  # repository's are below: the rows' own order breaks a tie the other
  # way.
  defp shelf_threads(%{model: %Space{}}, w, ballots) do
    w
    |> Workspace.model_threads(:house)
    |> Enum.map(&(&1 |> Map.drop([:by_id, :last_reply_number, :posters]) |> with_ballot(ballots)))
    |> by_last_update()
  end

  # The house's threads alone (seshat#128): a task's are Work's.
  defp shelf_threads(view, _w, ballots) do
    view
    |> Workspace.files_house_thread_ids()
    |> then(&Workspace.files_summaries(view, &1, ballots))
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

  defp shelf_documents(%{model: %Space{}}, w), do: Workspace.model_documents(w)

  # The documents as the tree lists them, read only for the page.
  defp shelf_documents(view, _w), do: Workspace.files_document_entries(view)

  # The page, its documents read from the repository; an imported
  # space's are rows already.
  defp paged(%{model: %Space{}}, items), do: Enum.take(items, @page)

  defp paged(view, items) do
    page = Enum.take(items, @page)
    :ok = Workspace.files_warm(view, for({_kind, path, _name} <- page, do: path))
    Enum.map(page, &listed(view, &1))
  end

  defp listed(view, {_kind, _path, _name} = entry), do: Workspace.files_document(view, entry)
  defp listed(_view, thread), do: thread

  @doc false
  # `space:` names the workspace (seshat#114): the house, the default, or
  # `{:succession, id}`, its own file WORKSPACE.md.
  def files(%Actor{} = actor, opts \\ []),
    do:
      Workspace.core_reading(actor, Keyword.get(opts, :space, :house), &files_of(&1, actor, opts))

  defp permitted(items, _, %{kind: :succession}, _, _), do: items

  defp permitted(items, view, w, actor, opts) do
    if Units.governed?(view) or opts[:audience] != nil do
      id = Retrieval.payer(actor, w)
      audience = opts[:audience] || Kumbukumbu.audience("dyad", id || actor.id)
      rows = Units.enumerate(w, view)
      visible = Retrieval.readable(id, rows, audience)
      denied = MapSet.new(rows, & &1.unit) |> MapSet.difference(MapSet.new(visible, & &1.unit))
      paths = MapSet.new(for row <- rows, MapSet.member?(denied, row.unit), do: row.path)
      Enum.reject(items, &MapSet.member?(paths, listed_path(&1)))
    else
      items
    end
  end

  defp listed_path({_, path, _}), do: path
  defp listed_path(%{path: path}), do: path

  defp files_of(w, actor, opts) do
    with {:ok, view} <- Workspace.core_read_view(w) do
      held = view |> Workspace.files_present(Enum.map(own_files(w), &elem(&1, 0))) |> MapSet.new()

      own =
        for {path, title} <- own_files(w),
            MapSet.member?(held, path),
            do: file_row("house", path, title, nil, nil)

      rows =
        own ++ permitted(listed_threads(view) ++ listed_documents(view), view, w, actor, opts)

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
  # document. An imported space's from its rows (seshat#162), so no file
  # is read.
  defp listed_threads(view) do
    view
    |> thread_summaries()
    |> Enum.sort_by(& &1.path)
    |> Enum.map(
      &file_row("thread", &1.path, &1.title, &1.last_reply_at || &1.posted_at, &1.by,
        created_at: &1.posted_at,
        versions: &1.replies + 1
      )
    )
  end

  defp thread_summaries(%{model: %Space{} = w}), do: Workspace.model_threads(w, :all)

  defp thread_summaries(view),
    do: view |> Workspace.files_thread_ids() |> then(&Workspace.files_summaries(view, &1, %{}))

  defp listed_documents(view) do
    view
    |> documents()
    |> Enum.map(&file_row(&1.kind, &1.path, &1.title, &1.posted_at, &1.by))
  end

  defp documents(%{model: %Space{} = w}), do: Workspace.model_documents(w)
  defp documents(view), do: Workspace.files_documents(view)

  defp own_files(%Space{kind: :succession}),
    do: [{"WORKSPACE.md", "The succession's workspace"}]

  defp own_files(_house),
    do: [
      {@contract, "The household contract"},
      {@sheet, "The house's sign-up sheet"},
      # The old work queues as they stood at the cutover (sunna#84).
      {@cutover, "The work queue at cutover"}
    ]

  defp own_label(%Space{kind: :succession}), do: "The workspace"
  defp own_label(_house), do: "The house"

  defp with_workspace(files, %Space{kind: :succession} = w),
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
    with {:ok, %{id: household_id, members: members}} <- Workspace.core_participate(actor) do
      names = Map.new(members, &{&1.id, &1.name})

      {:ok,
       for(
         w <- Turns.house_working_list(household_id),
         do: Map.put(w, :name, Map.get(names, w.resident_id))
       )}
    end
  end

  @doc false
  def activity(%Actor{} = actor, resident_id \\ nil) do
    with {:ok, %{id: household_id, members: members}} <- Workspace.core_participate(actor) do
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
          closed_under: Turns.household_rounds_closed_under(t),
          kept_posted: t.kept_posted,
          # A failed wake's stage, kind and reason (gaia#78), never words.
          failure: Turns.household_rounds_failure_of(t)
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
    with {:ok, %{household_id: household_id}} <- Workspace.core_participate(actor),
         :ok <- Gaia.name_household(household_id, to_string(slug || ""), actor),
         do: shelf(actor)
  end
end
