defmodule Oneiroi.Seshat.Library.NounBook do
  @moduledoc """
  Repository-owned history. The history blob is the compare-and-swap
  condition for the whole edit, including both sides of a split. The
  readable copies and the history advance in one repository commit.
  """
  import Ecto.Query, only: [from: 2]
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.ContentCache
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Annotations
  alias Oneiroi.Seshat.Library.NounView
  alias Oneiroi.Seshat.Library.PortraitImport
  alias Oneiroi.Seshat.Store.MemoryFiling
  alias Oneiroi.SimaQian

  @path "nouns/history.json"
  @once {__MODULE__, :once}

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

  def save(id, {rows, base}, changes, actor) do
    all = rows ++ changes
    before = copies(rows)

    # Only the side files the changes moved: rewriting every noun's on
    # each observation made a write cost the whole book.
    copies =
      for {path, text} <- copies(all), Map.get(before, path) != text do
        {:put, path, text, :any}
      end

    text = Jason.encode!(all, pretty: true)
    log = if base, do: {:put, @path, text, base}, else: {:create, @path, text}

    forget(id)

    SimaQian.repo_write(
      {:resident, id},
      [log | copies],
      "Noun history: #{hd(changes)["op"]}",
      SimaQian.repo_author(actor)
    )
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
    filings = if reader == :resident and events != [], do: filings(id, room), else: []
    holds = for f <- filings, f.effect["state"] == "active", do: f.subject
    visible = predicate(id, reader, events)
    # The shared ledger decides the current state and room on every read.
    rows = Enum.reject(events, &(&1["op"] == "report")) ++ reports(filings, events)
    {NounView.project(rows, visible, holds), filings}
  end

  # `book`, when given, is what `load/1` read: a caller inside a read
  # transaction loads it first, since the load reads the repository.
  def ambient(id, audience, room, scope, book \\ nil) do
    {events, _} = book || load(id)
    inputs = for e <- events, do: %{citation: e["id"], labels: e["labels"]}
    admitted = Kumbukumbu.common_recall_admit(id, inputs, room, audience)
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

    project = fn holds -> NounView.project(events, reachable, Enum.map(holds, & &1.subject)) end
    {project.(active), for(f <- active, do: {f, project.(List.delete(active, f))})}
  end

  @doc """
  Every noun part recall by meaning may embed (kumbukumbu#246), projected
  with no hold: those whose labels are classified, none drawn from a
  private turn. The selection still admits each part per turn under its
  audience and room, and a hold still keeps it out (`ambient/5`).
  """
  def embeddable(id) do
    {events, _} = load(id)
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

  defp predicate(_, :resident, _), do: fn _ -> true end
  defp predicate(id, {:witness, account}, _), do: fn e -> witness?(id, account, e) end

  defp predicate(id, %{} = audience, events) do
    protected = protected_sources(id, events)

    fn e ->
      input = %{id: e["id"], labels: labels(e["labels"])}

      not MapSet.member?(protected, e["id"]) and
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
