defmodule Oneiroi.Kumbukumbu.Domains.SceneFacts do
  @moduledoc """
  A scene's labels and its restating check, derived (kumbukumbu#240,
  apsu#79): kumbukumbu#217's scene rule evaluated once per scene when
  the scene, its range or its range's labels change, never on a turn.

  The value of a scene (its owner, `"<day>/<number>"`) is its labels,
  the distinct ones of every message in its range (none while the range
  is unresolved), the range itself, and whether its summary is a
  restatement: unannotated, and every term of it a word of the range.

  Folded in two hosts' transactions:

  - the library's scene projection hands over a scene's range and
    summary as it writes or corrects the row (`Range`, seshat#195);
  - this system's conversation projection refolds the scenes a captured
    turn ends or starts, a domain tag reaches or a share rekeys, after
    its own fold, so a label change and the scene's derived labels
    commit together. A reveal, a domain cleared or moved, or a tag or
    share reaching more than `@inline_max` scenes marks her scenes dirty
    instead, and they read by the earlier path until the reseed.

  The values are read by `scene_labels/2` and
  `covered_terms/2`, the batched reads the turn used, so a
  derived value and the earlier read agree by construction.
  """
  @behaviour Oneiroi.Derived

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.AgathosDaimon.Events.EarlierSessionsRevealed
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.ConversationStore
  alias Oneiroi.Kumbukumbu.ConversationStore.Message
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Kumbukumbu.MemoryStore.SceneFact
  alias Oneiroi.Scope

  defmodule Range do
    @moduledoc "A scene's range and summary as its row holds them: what the library hands memory (seshat#195)."
    @enforce_keys [:resident_id, :owner, :from_turn, :to_turn]
    defstruct [:resident_id, :owner, :from_turn, :to_turn, :summary, annotated: false]

    @type t :: %__MODULE__{}
  end

  # A tag or share reaching more scenes than this marks them dirty rather
  # than refolding them in the event's own commit: a bound, not measured.
  @inline_max 200

  # The scene ranges one statement reads: labels and the restating check
  # are read a bounded batch at a time over a long history.
  @ranges_per_statement 250

  @all [
    EarlierSessionsRevealed,
    Events.Memory.UndeclaredDomainsCleared,
    Events.Memory.DomainRecategorized
  ]

  @impl Oneiroi.Derived
  def name, do: "kumbukumbu_scene_facts"

  @impl Oneiroi.Derived
  def model_version, do: 1

  @impl Oneiroi.Derived
  def inputs,
    do: [
      Range,
      Events.TurnCaptured,
      Events.MessageDomainTagged,
      Events.SessionShared,
      Events.SessionMadePrivate | @all
    ]

  @impl Oneiroi.Derived
  def table, do: SceneFact

  @impl Oneiroi.Derived
  def key_field, do: :owner

  @impl Oneiroi.Derived
  def resident(%Range{resident_id: id}), do: id
  def resident(%{resident_id: id}) when is_binary(id), do: id
  def resident(%{id: id}) when is_binary(id), do: id
  def resident(_other), do: nil

  @doc "A scene's owner, its key: `<day>/<number>`."
  @spec owner(map()) :: String.t()
  def owner(%{day: day, number: number}), do: "#{day}/#{number}"

  @doc "The range of a scene row (a `seshat_scene` row, or one shaped like it) for `resident`."
  @spec range(String.t(), map()) :: Range.t()
  def range(resident, scene) do
    %Range{
      resident_id: resident,
      owner: owner(scene),
      from_turn: scene.from_turn,
      to_turn: scene.to_turn,
      summary: scene.summary,
      annotated: annotated?(scene)
    }
  end

  @doc "Whether a scene carries a structured annotation: people, a mood, or a correction it is."
  @spec annotated?(map()) :: boolean()
  def annotated?(s),
    do:
      (Map.get(s, :people) || []) != [] or Map.get(s, :mood) != nil or
        Map.get(s, :corrects) != nil

  @impl Oneiroi.Derived
  def keys(%Range{} = r, _repo), do: {r.resident_id, [r.owner]}

  def keys(%Events.TurnCaptured{resident_id: id, turn_ref: ref}, repo) when is_binary(ref) do
    owners =
      repo.all(
        from(f in SceneFact,
          where: f.resident_id == ^id and (f.from_turn == ^ref or f.to_turn == ^ref),
          select: f.owner
        )
      )

    {id, owners}
  end

  def keys(%Events.MessageDomainTagged{} = e, repo) do
    at =
      repo.one(
        from(m in Message,
          where:
            m.resident_id == ^e.resident_id and m.session_key == ^e.session_key and
              m.turn_ref == ^e.turn_ref,
          select: min(m.sequence)
        )
      )

    if at, do: bounded(e.resident_id, session_owners(repo, e, at)), else: :none
  end

  def keys(%Events.SessionShared{} = e, repo),
    do: bounded(e.resident_id, session_owners(repo, e, nil))

  # A session made private (kumbukumbu#28) rekeys its messages to her
  # alone: every scene in it refolds, as on a share.
  def keys(%Events.SessionMadePrivate{} = e, repo),
    do: bounded(e.resident_id, session_owners(repo, e, nil))

  def keys(%{__struct__: s, id: id}, _repo) when s in @all, do: {id, :all}
  def keys(_input, _repo), do: :none

  # The scenes whose range in the session reaches past `at` (every one
  # with nil): a tag moves its turn's labels and those after it.
  defp session_owners(repo, e, at) do
    query =
      from(f in SceneFact,
        where: f.resident_id == ^e.resident_id and f.session_key == ^e.session_key,
        select: f.owner,
        limit: ^(@inline_max + 1)
      )

    query = if at, do: from(f in query, where: f.last_seq >= ^at), else: query
    repo.all(query)
  end

  defp bounded(id, owners) when length(owners) > @inline_max, do: {id, :all}
  defp bounded(id, owners), do: {id, owners}

  @impl Oneiroi.Derived
  def fold(_state, %Range{} = r, _repo) do
    case compute_ranges(r.resident_id, [r]) do
      %{} = values when is_map_key(values, r.owner) -> {:put, values[r.owner]}
      _none -> :delete
    end
  end

  def fold(_state, _input, _repo), do: :recompute

  @impl Oneiroi.Derived
  def compute(resident, owners, _repo) do
    ranges = records().scene_ranges(resident, owners)
    resident |> compute_ranges(ranges) |> Map.to_list()
  end

  @impl Oneiroi.Derived
  def seed(resident, cursor, limit, _repo) do
    {ranges, next} = records().scene_page(resident, cursor, limit)
    {resident |> compute_ranges(ranges) |> Map.to_list(), next}
  end

  @impl Oneiroi.Derived
  def to_row(_resident, owner, value) do
    {session, first, last} =
      case value.range do
        [session, first, last] -> {session, first, last}
        nil -> {nil, nil, nil}
      end

    %{
      owner: owner,
      from_turn: value.from_turn,
      to_turn: value.to_turn,
      session_key: session,
      first_seq: first,
      last_seq: last,
      labels: value.labels,
      restated: value.restated,
      digest: value.digest
    }
  end

  @impl Oneiroi.Derived
  def from_row(%SceneFact{} = f) do
    range = if f.session_key, do: [f.session_key, f.first_seq, f.last_seq]

    {f.owner,
     %{
       from_turn: f.from_turn,
       to_turn: f.to_turn,
       range: range,
       labels: f.labels,
       restated: f.restated,
       digest: f.digest
     }}
  end

  @doc """
  The facts of `ranges`, `owner => value`, by the turn's own batched
  reads: the labels of each range, its bounds, and the restating check
  for each unannotated summary with terms. The one derivation the folds,
  the seed and a stale key's read all take.
  """
  @spec compute_ranges(String.t(), [Range.t()], boolean()) :: %{String.t() => map()}
  def compute_ranges(resident, ranges, bounds? \\ true)
  def compute_ranges(_resident, [], _bounds?), do: %{}

  def compute_ranges(resident, ranges, bounds?) do
    labels = scene_labels(resident, ranges)
    bounds = if bounds?, do: scene_bounds(resident, ranges), else: %{}
    indexed = Enum.with_index(ranges)

    checks =
      for {r, i} <- indexed,
          not r.annotated,
          (terms = terms(r.summary)) not in [nil, []],
          do: {i, r.from_turn, r.to_turn, terms}

    covered = covered_terms(resident, checks)

    Map.new(indexed, fn {r, i} ->
      terms = if r.annotated, do: nil, else: terms(r.summary)
      restated = terms == [] or (is_list(terms) and MapSet.member?(covered, i))

      {r.owner,
       %{
         from_turn: r.from_turn,
         to_turn: r.to_turn,
         range: Map.get(bounds, {r.from_turn, r.to_turn}),
         labels: Enum.sort(Map.get(labels, {r.from_turn, r.to_turn}, [])),
         restated: restated,
         digest: digest(r)
       }}
    end)
  end

  @doc """
  The terms a summary's restating check looks for, longest first, or nil
  for an empty summary (nothing to check): its words less the commonest
  few, each once.
  """
  @spec terms(String.t() | nil) :: [String.t()] | nil
  def terms(summary) do
    case normalize(summary) do
      "" ->
        nil

      normal ->
        normal
        |> String.split()
        |> Enum.reject(&(&1 in ~w(the a an and of in to is was)))
        |> Enum.uniq()
        |> Enum.sort_by(&{-String.length(&1), &1})
    end
  end

  @doc "A summary's words, lowercased, punctuation dropped."
  @spec normalize(String.t() | nil) :: String.t()
  def normalize(s),
    do: Regex.scan(~r/[\p{L}\p{N}]+/u, String.downcase(s || "")) |> Enum.join(" ")

  @doc "What a value was derived from: the range's ends, the summary's words and the annotation."
  @spec digest(Range.t() | map()) :: String.t()
  def digest(%{from_turn: from, to_turn: to, summary: summary} = r) do
    annotated = if is_struct(r, Range), do: r.annotated, else: annotated?(r)

    :crypto.hash(:sha256, :erlang.term_to_binary({from, to, normalize(summary), annotated}))
    |> binary_part(0, 12)
    |> Base.encode16(case: :lower)
  end

  @doc """
  The facts of `scenes` (the library's scene rows, as a turn reads them)
  for `resident`, `owner => value`: the derived values where they are
  current for the row the turn holds, the rest computed by the turn's
  own reads for those scenes alone.
  """
  @spec for_scenes(String.t(), [map()]) :: %{String.t() => map()}
  def for_scenes(resident, scenes) do
    ranges = Map.new(scenes, fn s -> {owner(s), range(resident, s)} end)
    # A turn needs no bounds: they route folds, and this is no fold.
    compute = fn owners ->
      compute_ranges(resident, Map.values(Map.take(ranges, owners)), false)
    end

    held =
      Oneiroi.Derived.fetch(__MODULE__, resident, Map.keys(ranges), &Map.to_list(compute.(&1)))

    # A value derived from another version of the row (its ends or its
    # summary moved since) is computed again here.
    moved = for {owner, r} <- ranges, Map.get(held[owner] || %{}, :digest) != digest(r), do: owner
    if moved == [], do: held, else: Map.merge(held, compute.(moved))
  end

  defp records, do: Config.fetch!(:kumbukumbu, :records)

  @doc "A scene inherits every turn in its range. Unresolved ranges receive no labels."
  def scene_labels(id, scenes) do
    pairs = Enum.uniq(for s <- scenes, do: {s.from_turn, s.to_turn})

    # A bounded batch of ranges a statement, each its own transaction, so
    # no statement or checkout grows with the resident's whole history.
    pairs
    |> Enum.chunk_every(@ranges_per_statement)
    |> Enum.flat_map(fn batch ->
      Scope.resident(id, fn -> ConversationStore.scene_labels(id, batch) end)
    end)
    |> Enum.group_by(fn [a, b | _] -> {a, b} end, fn [_, _, key, account, sealed, person, domain] ->
      label({nil, key, account, sealed, person, domain})
    end)
    |> Map.new(fn {range, labels} -> {range, Enum.uniq(labels)} end)
  end

  @doc """
  Each range's bounds, `{from_turn, to_turn} => [session_key, first,
  last]`, read as `scene_labels/2` reads its ranges: a bounded batch a
  statement, each its own transaction. An unresolved range is absent.
  """
  def scene_bounds(id, scenes) do
    for(s <- scenes, do: {s.from_turn, s.to_turn})
    |> Enum.uniq()
    |> Enum.chunk_every(@ranges_per_statement)
    |> Enum.flat_map(fn batch ->
      Scope.resident(id, fn -> ConversationStore.scene_bounds(id, batch) end)
    end)
    |> Map.new(fn [a, b, key, first, last] -> {{a, b}, [key, first, last]} end)
  end

  @doc """
  The keys of the `{key, from_turn, to_turn, terms}` checks whose every
  term is a word in the range's messages, read in resident-scoped
  queries of a bounded batch of ranges each, returning no words.
  """
  def covered_terms(_id, []), do: MapSet.new()

  def covered_terms(id, checks) do
    checks
    |> Enum.chunk_every(@ranges_per_statement)
    |> Enum.flat_map(fn batch ->
      Scope.resident(id, fn -> ConversationStore.covered_terms(id, batch) end)
    end)
    |> MapSet.new()
  end

  @doc "A turn's label as a recall reads it: private when it has no account or is sealed, else its domain, or the common room."
  def label({_, _, account, sealed, _, _}) when is_nil(account) or sealed,
    do: %{"kind" => "private"}

  def label({_, _, _, _, nil, nil}), do: %{"kind" => "common_room"}
  def label({_, _, _, _, person, domain}), do: %{"domain" => domain, "person" => person}
end
