defmodule Oneiroi.Kumbukumbu.Traversal.Readback do
  @moduledoc """
  A run read by someone other than its caller, and what a run reads by
  hand (kumbukumbu#152, #155): the witness's readback under his read
  rights, a delivery past the dyad through the audience decision's hard
  mode, each record as a labelled input, and a `( )` term's documents as
  her direct read gives them. Kept apart from `Oneiroi.Kumbukumbu.Traversal`,
  which default context calls from the index, so the index never reaches
  the reads it is itself read by.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Kumbukumbu.Audience
  alias Oneiroi.Kumbukumbu.Domains
  alias Oneiroi.Kumbukumbu.Ledger
  alias Oneiroi.Kumbukumbu.Memories
  alias Oneiroi.Kumbukumbu.Store.{Bookmark, Message, TraversalRun}
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Kumbukumbu.Traversal.{Graph, View}
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc """
  A run as the witness reads it (kumbukumbu#152, #155): under his read
  rights, a turn of a private session she has not shared and a sealed
  turn withheld, and everything recomputed without them. A bookmark made
  in such a session stays, marked, its words withheld (#62).
  """
  @spec witness_view(String.t(), TraversalRun.t()) :: map()
  def witness_view(resident_id, row) do
    withheld = witness_withheld(resident_id, Traversal.citations(Traversal.load(row.record)))
    row |> Traversal.row_view(withheld) |> Map.put(:lines, witness_lines(resident_id, row))
  end

  @doc """
  A run's record delivered past the dyad (kumbukumbu#152): every record
  in it a labelled input to the audience decision in the hard mode, the
  withheld ones projected out, and the generic notice once.
  """
  @spec audience_view(String.t(), map(), map()) :: map()
  def audience_view(resident_id, record, audience) do
    slug = Traversal.slug(resident_id)
    cits = Traversal.citations(record)
    inputs = inputs(resident_id, slug, cits)
    project(record, Audience.decide_for(resident_id, inputs, audience, :hard), Traversal.shown())
  end

  @doc """
  A record projected by an audience decision in the hard mode: every
  input it withheld absent, everything recomputed without it, and the
  generic withheld-by-policy notice with the decision's id, once, never
  per record (kumbukumbu#79, #152).
  """
  @spec project(map(), map(), non_neg_integer()) :: map()
  def project(record, %{mode: :hard} = decision, shown) do
    view = View.view(record, MapSet.new(decision.withheld, & &1.id), shown)

    case decision.withheld do
      [] -> view
      [w | _] -> %{view | notices: view.notices ++ [Audience.told(decision, w)]}
    end
  end

  defp witness_withheld(resident_id, cits) do
    slug = Traversal.slug(resident_id)
    turns = for c <- cits, {:turn, k, r} <- [Graph.parse(slug, c)], do: {c, k, r}
    locked = Memories.locked_sessions(resident_id)

    sealed =
      if turns == [],
        do: MapSet.new(),
        else:
          Scope.resident(resident_id, fn ->
            refs = Enum.map(turns, &elem(&1, 2))

            from(m in Message,
              where: m.turn_ref in ^refs and m.sealed == true,
              select: {m.session_key, m.turn_ref}
            )
            |> Repo.all()
            |> MapSet.new()
          end)

    for {c, k, r} <- turns,
        MapSet.member?(locked, k) or MapSet.member?(sealed, {k, r}),
        into: MapSet.new(),
        do: c
  end

  # Each bookmark's line as his direct read shows it: a private session's
  # marked and without its words.
  defp witness_lines(resident_id, row) do
    slug = Traversal.slug(resident_id)

    numbers =
      for c <- Traversal.citations(Traversal.load(row.record)),
          {:bookmark, n} <- [Graph.parse(slug, c)],
          do: n

    rows =
      if numbers == [],
        do: [],
        else:
          Scope.resident(resident_id, fn ->
            Repo.all(from(b in Bookmark, where: b.number in ^numbers))
          end)

    resident_id
    |> Memories.for_witness(rows)
    |> Map.new(&{Graph.bookmark(slug, &1.number), %{line: &1.line, private: &1.private}})
  end

  @doc "Each record as a labelled input (kumbukumbu#79): a bookmark by its anchor's domain, a turn by its own, keyed by its citation."
  @spec inputs(String.t(), String.t(), [String.t()]) :: [map()]
  def inputs(resident_id, slug, cits) do
    parsed = Enum.map(cits, &{&1, Graph.parse(slug, &1)})
    numbers = for {_c, {:bookmark, n}} <- parsed, do: n

    bookmarks =
      if numbers == [],
        do: %{},
        else:
          Scope.resident(resident_id, fn ->
            Repo.all(from(b in Bookmark, where: b.number in ^numbers))
          end)
          |> Map.new(&{&1.number, &1})

    turns =
      for {c, {:turn, k, r}} <- parsed, do: %{citation: c, session_key: k, anchor_ref: r}

    turn_labels =
      resident_id
      |> Domains.attach(turns)
      |> Map.new(&{&1.citation, &1.domain_key})

    Enum.flat_map(parsed, fn
      {c, {:bookmark, n}} ->
        case bookmarks[n] do
          nil -> []
          b -> [%{Ledger.bookmark_input(resident_id, b) | id: c, ref: c}]
        end

      {c, {:turn, _k, _r}} ->
        labels = if pair = turn_labels[c], do: [pair], else: :common_room
        [%{id: c, ref: c, labels: labels}]

      {c, :none} ->
        [%{id: c, ref: c, labels: :unclassified}]
    end)
  end

  @doc """
  A record's document as her direct read gives it: a bookmark's line,
  summary and the transcript of its span (as `bookmark_open`), a turn's
  messages (as a transcript read); nil for one she cannot open.
  """
  @spec document(String.t(), String.t(), String.t()) :: String.t() | nil
  def document(resident_id, slug, citation),
    do: read(resident_id, Graph.parse(slug, citation))

  defp read(resident_id, {:bookmark, n}) do
    case Memories.bookmark(resident_id, n) do
      {:ok, b, messages} ->
        Enum.join(["#" <> "#{b.number} #{b.line}", b.summary || "", "" | said(messages)], "\n")

      _none ->
        nil
    end
  end

  defp read(resident_id, {:turn, key, ref}) do
    query =
      from(m in Message,
        where: m.session_key == ^key and m.turn_ref == ^ref,
        order_by: [m.sequence, m.position]
      )

    case Scope.resident(resident_id, fn -> Repo.all(query) end) do
      [] -> nil
      messages -> Enum.join(said(messages), "\n")
    end
  end

  defp read(_resident_id, :none), do: nil

  defp said(messages), do: Enum.map(messages, &"#{&1.role}: #{&1.content}")
end
