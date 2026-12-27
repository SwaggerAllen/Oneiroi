defmodule Oneiroi.Ethos.Store do
  @moduledoc "The character layer's projections and queries, under the resident's scope."
  import Ecto.Query, only: [from: 2, subquery: 1, union_all: 2]
  import Oneiroi.Scope, only: [tenant: 0]
  import Pgvector.Ecto.Query, only: [cosine_distance: 2]

  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Repo

  defmodule Seed do
    @moduledoc "A becoming (spec §6.17, P37): the resident's words, its state, and what it graduated to."
    use Ecto.Schema
    @primary_key false
    schema "ethos_seed" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:text, :string)
      field(:state, :string, default: "open")
      field(:planted_at, :utc_datetime_usec)
      field(:closed_at, :utc_datetime_usec)
      field(:graduated_to_kind, :string)
      field(:graduated_to_id, :string)
      field(:graduation_note, :string)
      # The turn it was planted in (ethos#25): a reference, never a citation.
      field(:origin_session, :string)
      field(:origin_turn, :string)
      field(:citations, :integer, virtual: true, default: 0)
      field(:days, :integer, virtual: true, default: 0)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Habit do
    @moduledoc "How the resident tends to act (spec §6.17, P38): its words, the trigger, the stance, as last revised, with its scores computed on read."
    use Ecto.Schema
    @primary_key false
    schema "ethos_habit" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:name, :string)
      field(:trigger, :map, default: %{})
      field(:stance, :string)
      field(:seed_number, :integer)
      field(:defined_by_kind, :string)
      field(:defined_by_id, :string)
      field(:defined_at, :utc_datetime_usec)
      field(:revised_at, :utc_datetime_usec)
      field(:revisions, :integer, default: 0)
      field(:habit, :float, virtual: true, default: 0.0)
      field(:connection, :float, virtual: true, default: 0.0)
      field(:affirmations, :integer, virtual: true, default: 0)
      field(:citations, :integer, virtual: true, default: 0)
      field(:days, :integer, virtual: true, default: 0)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Citation do
    @moduledoc "One citation from a seed or a habit to the moment that evidenced it."
    use Ecto.Schema
    @primary_key false
    schema "ethos_citation" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:kind, :string, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:target_kind, :string, primary_key: true)
      field(:target_id, :string, primary_key: true)
      field(:at, :utc_datetime_usec)
      field(:movement, :map)
      # The cited moment's day (ethos#23), nil before it.
      field(:moment_day, :string)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Affirmation do
    @moduledoc "One affirmation of a habit by the witness, with its note."
    use Ecto.Schema
    @primary_key false
    schema "ethos_affirmation" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:at, :utc_datetime_usec, primary_key: true)
      field(:note, :string)
      field(:by_kind, :string)
      field(:by_id, :string)
    end

    @type t :: %__MODULE__{}
  end

  @doc "Every seed, by number."
  @spec seeds() :: [Seed.t()]
  def seeds, do: Repo.all(from(s in Seed, where: ^tenant(), order_by: s.number))

  @doc "How many open seeds she has, counted in the statement (ethos#9)."
  @spec open_seeds() :: non_neg_integer()
  def open_seeds,
    do: Repo.aggregate(from(s in Seed, where: ^tenant(), where: s.state == "open"), :count)

  @doc "The seeds whose words hold the phrase, as text and case aside (ethos#27), by number."
  @spec search_seeds(String.t()) :: [Seed.t()]
  def search_seeds(phrase) do
    pattern = "%" <> String.replace(phrase, ~r/[%_\\]/, &("\\" <> &1)) <> "%"

    Repo.all(
      from(s in Seed, where: ^tenant(), where: ilike(s.text, ^pattern), order_by: s.number)
    )
  end

  @doc "The seeds planted in `[from, to)`, by number."
  @spec seeds_planted(DateTime.t(), DateTime.t()) :: [Seed.t()]
  def seeds_planted(from, to),
    do:
      Repo.all(
        from(s in Seed,
          where: ^tenant(),
          where: s.planted_at >= ^from and s.planted_at < ^to,
          order_by: s.number
        )
      )

  defmodule Intention do
    @moduledoc "A change intention (ethos#26): her words, aimed at a seed, a habit, a soul line or a position, with its origin turn and its close."
    use Ecto.Schema
    @primary_key false
    schema "ethos_intention" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:text, :string)
      field(:target_kind, :string)
      field(:target_id, :string)
      field(:origin_session, :string)
      field(:origin_turn, :string)
      field(:state, :string, default: "open")
      field(:recorded_at, :utc_datetime_usec)
      field(:closed_at, :utc_datetime_usec)
      field(:acted_kind, :string)
      field(:acted_id, :string)
      field(:note, :string)
    end

    @type t :: %__MODULE__{}
  end

  @doc "The open change intentions aimed at any of `targets` (`{kind, id}`), by number (ethos#26)."
  @spec open_intentions_on([{String.t(), String.t()}]) :: [Intention.t()]
  def open_intentions_on([]), do: []

  def open_intentions_on(targets) do
    {kinds, ids} = Enum.unzip(targets)

    Repo.all(
      from(i in Intention,
        where: ^tenant(),
        where: i.state == "open",
        where:
          fragment(
            "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::text[]))",
            i.target_kind,
            i.target_id,
            ^kinds,
            ^ids
          ),
        order_by: i.number
      )
    )
  end

  @doc "Every change intention, by number."
  @spec intentions() :: [Intention.t()]
  def intentions, do: Repo.all(from(i in Intention, where: ^tenant(), order_by: i.number))

  @doc "Every habit, by number."
  @spec habits() :: [Habit.t()]
  def habits, do: Repo.all(from(h in Habit, where: ^tenant(), order_by: h.number))

  @doc "Every citation of one kind, newest first."
  @spec citations(String.t()) :: [Citation.t()]
  # Ties on the instant (one dispatch's worth, or the suite's fixed clock)
  # are broken by the target, so a read is the same read twice.
  def citations(kind),
    do:
      Repo.all(
        from(c in Citation,
          where: ^tenant(),
          where: c.kind == ^kind,
          order_by: [desc: c.at, asc: c.target_kind, asc: c.target_id]
        )
      )

  @doc "The citations of the habits among `numbers`, newest first, ties broken as `citations/1` breaks them."
  @spec habit_citations([integer()]) :: [Citation.t()]
  def habit_citations([]), do: []

  def habit_citations(numbers),
    do:
      Repo.all(
        from(c in Citation,
          where: ^tenant(),
          where: c.kind == "habit" and c.number in ^numbers,
          order_by: [desc: c.at, asc: c.target_kind, asc: c.target_id]
        )
      )

  @doc "Every citation, of any kind, of the targets named: the tree's tags on those moments (spec §6.17, P39)."
  @spec citations_of(String.t(), [String.t()]) :: [Citation.t()]
  def citations_of(target_kind, target_ids),
    do:
      Repo.all(
        from(c in Citation,
          where: ^tenant(),
          where: c.target_kind == ^target_kind and c.target_id in ^target_ids,
          order_by: [c.kind, c.number]
        )
      )

  defmodule Baseline do
    @moduledoc "The trait baseline as taken (spec §6.17, P42): the habits' profile, the spread and the breadth, at an instant."
    use Ecto.Schema
    @primary_key false
    schema "ethos_baseline" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:at, :utc_datetime_usec, primary_key: true)
      field(:habits, {:array, :map}, default: [])
      field(:spread, :float)
      field(:breadth, :float)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Vector do
    @moduledoc "One row of the trigger lane's index (spec §6.17): a habit's trigger and name or an open seed's words, embedded; derived, rebuilt from the rows."
    use Ecto.Schema
    @primary_key false
    schema "ethos_vector" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:kind, :string, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:text, :string)
      field(:hash, :string)
      field(:model, :string)
      field(:embedding, Pgvector.Ecto.Vector)
      field(:at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  @doc "The lane's rows, by kind and number."
  @spec vectors() :: [Vector.t()]
  def vectors, do: Repo.all(from(v in Vector, where: ^tenant(), order_by: [v.kind, v.number]))

  @doc """
  What a refresh must change in the lane (ethos#16, ethos#33), compared in
  the statements: the habits and open seeds whose text's hash or whose
  model the lane does not hold, each with its text and hash, and the
  kind and number of every lane row with no habit or open seed behind
  it. A lane as fresh as its rows reads no row.
  """
  @spec lane_changes(String.t()) ::
          {[%{kind: String.t(), number: integer(), text: String.t(), hash: String.t()}],
           [{String.t(), integer()}]}
  def lane_changes(model) do
    stale =
      Repo.all(
        from(w in subquery(lane_wanted()),
          left_join: v in Vector,
          on: v.resident_id == w.resident_id and v.kind == w.kind and v.number == w.number,
          where:
            is_nil(v.number) or is_nil(v.hash) or is_nil(v.model) or v.hash != w.hash or
              v.model != ^model,
          order_by: [w.kind, w.number],
          select: %{kind: w.kind, number: w.number, text: w.text, hash: w.hash}
        )
      )

    gone =
      Repo.all(
        from(v in Vector,
          left_join: w in subquery(lane_texts()),
          on: w.resident_id == v.resident_id and w.kind == v.kind and w.number == v.number,
          where: ^tenant(),
          where: is_nil(w.number),
          order_by: [v.kind, v.number],
          select: {v.kind, v.number}
        )
      )

    {stale, gone}
  end

  # Each lane row's text and its hash, as the lane embeds it.
  defp lane_wanted,
    do:
      from(t in subquery(lane_texts()),
        select: %{
          resident_id: t.resident_id,
          kind: t.kind,
          number: t.number,
          text: t.text,
          hash: fragment("encode(sha256(convert_to(?, 'UTF8')), 'hex')", t.text)
        }
      )

  # What the lane should hold (ethos#16): a habit's name and its trigger's
  # words, tags and times, in that order, one space between (a null
  # element an empty word); an open seed's words.
  defp lane_texts do
    seeds =
      from(s in Seed,
        where: ^tenant(),
        where: s.state == "open",
        select: %{
          resident_id: s.resident_id,
          kind: type(^"seed", :string),
          number: s.number,
          text: fragment("coalesce(?, '')", s.text)
        }
      )

    from(h in Habit,
      where: ^tenant(),
      select: %{
        resident_id: h.resident_id,
        kind: type(^"habit", :string),
        number: h.number,
        text:
          fragment(
            """
            array_to_string(ARRAY[coalesce(?, '')]
              || ARRAY(SELECT w.e FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(?) = 'object' THEN coalesce(? -> 'words', '[]') ELSE '[]' END) WITH ORDINALITY AS w(e, i) ORDER BY w.i)
              || ARRAY(SELECT w.e FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(?) = 'object' THEN coalesce(? -> 'tags', '[]') ELSE '[]' END) WITH ORDINALITY AS w(e, i) ORDER BY w.i)
              || ARRAY(SELECT w.e FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(?) = 'object' THEN coalesce(? -> 'times', '[]') ELSE '[]' END) WITH ORDINALITY AS w(e, i) ORDER BY w.i),
              ' ', '')
            """,
            h.name,
            h.trigger,
            h.trigger,
            h.trigger,
            h.trigger,
            h.trigger,
            h.trigger
          )
      }
    )
    |> union_all(^seeds)
  end

  @doc "Whether the lane holds any row, read without loading one."
  def any_vectors?, do: Repo.exists?(from(x in Vector, where: ^tenant()))

  @doc "Writes lane rows, replacing any with the same kind and number."
  def put_vectors([]), do: :ok

  def put_vectors(rows) do
    Repo.insert_all(Vector, rows,
      on_conflict: {:replace, [:text, :hash, :model, :embedding, :at]},
      conflict_target: [:resident_id, :kind, :number]
    )

    :ok
  end

  @doc "Drops lane rows by kind and number."
  def delete_vectors([]), do: :ok

  def delete_vectors(keys) do
    Enum.each(keys, fn {kind, number} ->
      Repo.delete_all(
        from(v in Vector, where: ^tenant(), where: v.kind == ^kind and v.number == ^number)
      )
    end)

    :ok
  end

  @doc "The nearest lane rows of a kind to a vector, nearest first and then by number, each with its cosine distance."
  def nearest_vectors(vector, kind, limit),
    do: Nearest.nearest("ethos_vector_hnsw", limit, &vectors(vector, kind, limit, &1))

  # From the lane's table alone, through its index or exactly (apsu#83).
  @doc false
  def vectors(vector, kind, limit, approximate) do
    candidates =
      from(v in Vector,
        where: ^tenant(),
        where: v.kind == ^kind,
        select: %{number: v.number, text: v.text, distance: cosine_distance(v.embedding, ^vector)}
      )
      |> Nearest.candidates(vector, limit, approximate)

    Repo.all(
      from(c in subquery(candidates), order_by: [c.distance, c.number], limit: ^limit),
      Nearest.savepoint()
    )
  end

  defmodule Commitment do
    @moduledoc "A promise to a person (spec §3.1, P19): the resident's words, to whom, its state, and the note it closed with."
    use Ecto.Schema
    @primary_key false
    schema "ethos_commitment" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:to, :string)
      field(:text, :string)
      field(:state, :string, default: "open")
      field(:made_at, :utc_datetime_usec)
      field(:closed_at, :utc_datetime_usec)
      field(:closed_by_kind, :string)
      field(:note, :string)
    end

    @type t :: %__MODULE__{}
  end

  @doc "Every commitment, by number."
  @spec commitments() :: [Commitment.t()]
  def commitments, do: Repo.all(from(c in Commitment, where: ^tenant(), order_by: c.number))

  @doc "The baselines, newest first."
  @spec baselines() :: [Baseline.t()]
  def baselines, do: Repo.all(from(b in Baseline, where: ^tenant(), order_by: [desc: b.at]))

  @doc "Every affirmation, newest first."
  @spec affirmations() :: [Affirmation.t()]
  def affirmations, do: Repo.all(from(a in Affirmation, where: ^tenant(), order_by: [desc: a.at]))

  @doc "The affirmations of the habits among `numbers`, newest first."
  @spec affirmations_of([integer()]) :: [Affirmation.t()]
  def affirmations_of([]), do: []

  def affirmations_of(numbers),
    do:
      Repo.all(
        from(a in Affirmation,
          where: ^tenant(),
          where: a.number in ^numbers,
          order_by: [desc: a.at]
        )
      )
end
