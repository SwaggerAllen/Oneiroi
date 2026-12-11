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
  alias Oneiroi.Kumbukumbu.Conversations
  alias Oneiroi.Kumbukumbu.Domains
  alias Oneiroi.Kumbukumbu.Ledger
  alias Oneiroi.Kumbukumbu.Memories
  alias Oneiroi.Kumbukumbu.Store.{Bookmark, Message, TraversalRun}
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Kumbukumbu.Traversal.{Graph, View}
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @withheld_expression "expression withheld"

  @doc """
  The runs on a turn as the witness reads them (kumbukumbu#152, #155):
  none when the turn itself is one he cannot open, a turn of a private
  session she has not shared or a sealed turn, resolved under his
  account's scope as the context inspector resolves it (#95), so its
  answer is the same as a turn with no runs (#28's absent); else each
  run as `witness_view/2` gives it.
  """
  @spec witness_runs(String.t(), String.t(), String.t()) :: [map()]
  def witness_runs(account_id, resident_id, turn_ref) do
    resident_id
    |> Traversal.on_turn(turn_ref)
    |> Enum.group_by(& &1.session_key)
    |> Enum.reject(fn {key, _rows} ->
      Conversations.turn_withheld?({:account, account_id}, key, turn_ref)
    end)
    |> Enum.flat_map(&elem(&1, 1))
    |> Enum.sort_by(& &1.number)
    |> Enum.map(&witness_view(resident_id, &1))
  end

  @doc """
  A run as the witness reads it (kumbukumbu#152, #155): under his read
  rights, a turn of a private session she has not shared and a sealed
  turn withheld, and everything recomputed without them, its notices
  among it. A bookmark made in such a session stays, marked, its words
  withheld (#62). An expression naming a record withheld from him is
  withheld whole, its hops' terms with it, never redacted in part.
  """
  @spec witness_view(String.t(), TraversalRun.t()) :: map()
  def witness_view(resident_id, row) do
    named = Traversal.expression_citations(Traversal.slug(resident_id), row.expression)
    cits = Traversal.citations(Traversal.load(row.record))
    withheld = witness_withheld(resident_id, cits ++ named)

    row
    |> Traversal.row_view(withheld, :other)
    |> Map.put(:lines, witness_lines(resident_id, row))
    |> expression(Enum.any?(named, &MapSet.member?(withheld, &1)))
  end

  @doc """
  Whether an expression names a record withheld from the witness
  (kumbukumbu#152): a turn of a private session she has not shared, or a
  sealed turn. Such an expression reads to him as `expression withheld`,
  whole, wherever he reads it: a run's record, or a not-found that cites
  it as where she looked (seshat#140).
  """
  @spec witness_withheld?(String.t(), String.t() | nil) :: boolean()
  def witness_withheld?(resident_id, expression) do
    named = Traversal.expression_citations(Traversal.slug(resident_id), expression)
    named != [] and MapSet.size(witness_withheld(resident_id, named)) > 0
  end

  @doc "What an expression withheld from a reader reads as, whole (kumbukumbu#152)."
  @spec withheld_expression() :: String.t()
  def withheld_expression, do: @withheld_expression

  @doc """
  A run's record delivered past the dyad (kumbukumbu#152): every record
  in it, and every one its expression names, a labelled input to the
  audience decision in the hard mode, the withheld ones projected out,
  and the generic notice once. A record that no longer opens carries no
  label and is an unclassified input, withheld past the dyad. An
  expression naming a withheld record is withheld whole, its hops' terms
  with it.
  """
  @spec audience_view(String.t(), map(), map()) :: map()
  def audience_view(resident_id, record, audience) do
    slug = Traversal.slug(resident_id)
    named = Traversal.expression_citations(slug, record.expression)
    cits = Enum.uniq(Traversal.citations(record) ++ named)
    opens = Graph.for_resident(resident_id, slug).nodes.(cits)

    inputs =
      resident_id
      |> inputs(slug, Enum.filter(cits, &Map.has_key?(opens, &1)))
      |> Enum.concat(
        for c <- cits,
            not Map.has_key?(opens, c),
            do: %{id: c, ref: c, labels: :unclassified}
      )

    decision = Audience.decide_for(resident_id, inputs, audience, :hard)
    withheld = MapSet.new(decision.withheld, & &1.id)

    record
    |> project(decision, Traversal.shown())
    |> expression(Enum.any?(named, &MapSet.member?(withheld, &1)))
  end

  # The expression, and the hop terms that are its parts, withheld whole.
  defp expression(view, false), do: view

  defp expression(view, true) do
    view
    |> Map.put(:expression, @withheld_expression)
    |> Map.update(:hops, [], fn hops -> Enum.map(hops, &%{&1 | term: "term withheld"}) end)
    |> then(fn
      %{row: %{} = row} = v -> %{v | row: %{row | expression: @withheld_expression}}
      v -> v
    end)
  end

  @doc """
  A record projected by an audience decision in the hard mode: every
  input it withheld absent, everything recomputed without it, and the
  generic withheld-by-policy notice with the decision's id, once, never
  per record (kumbukumbu#79, #152).
  """
  @spec project(map(), map(), non_neg_integer()) :: map()
  def project(record, %{mode: :hard} = decision, shown) do
    view = View.view(record, MapSet.new(decision.withheld, & &1.id), shown, :other)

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
