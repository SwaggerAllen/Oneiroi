defmodule Oneiroi.Kumbukumbu.RetrievalStore.Admission do
  @moduledoc """
  Recall's admission in the query (kumbukumbu/retrieval#5): a record's
  labels composed in the statement that reads it, and the room's check
  over them, so a record admission refuses never leaves the statement.

  The owner of a record's rows gives the query that reads them (journal
  rows and scenes, positions, letters, transcript turns, documents,
  bookmarks), its select a map naming at least `resident_id` and
  `citation` and the columns its rule reads; this wraps it with the
  record's labels and keeps the rows the room admits (kumbukumbu/domains#3,
  kumbukumbu#72, kumbukumbu/retrieval#3, #4): nothing private, every label
  of the room, the current domain or the common room, unclassified
  labels in every room, and none of the turn's carried citations. The
  labels and the check are the database's own functions
  (`priv/repo/migrations/20261226100000_kumbukumbu_recall_admission.exs`),
  the same rule `Oneiroi.Kumbukumbu.Retrieval.CommonRecall.admit/4`
  applies to what is not in the database.

  The rules, by what a record inherits:

    * `:journal`: its own labels, or its derived ones where it has them
      (kumbukumbu#101), with its writing turn's when it has any of its own;
    * `:letter`: the same, a housemate's letter keeping only its labels
      of her dyad's declared domains (kumbukumbu#133);
    * `:turn`: its turn's alone (a position, a transcript turn);
    * `:range`: every turn of its scene's range, and only a scene whose
      range resolves (kumbukumbu#240);
    * `:bookmark`: its anchor turn's, else its session's domain
      (kumbukumbu/domains#12), which its owner's query already selects
      as `labels` (`Oneiroi.Kumbukumbu.MemoryStore.bookmarks_recall/2`,
      kumbukumbu/retrieval#9);
    * `:own`: the labels the owner selected (a document's registration).
  """

  import Ecto.Query, only: [dynamic: 2, from: 2, subquery: 1]

  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Repo

  @type rule :: :journal | :letter | :turn | :range | :bookmark | :own

  @typedoc """
  What a turn's admission reads: the room (nil for the common room alone),
  the citations it carries, and for a housemate's letter her dyad's
  persons and declared domains, each `%{"person", "domain"}`; a turn's
  recall adds the sessions locked from her, whose bookmarks none of its
  reads may name.
  """
  @type t :: %{
          optional(:locked) => [String.t()],
          room: %{person: String.t(), domain: String.t()} | :all | nil,
          carried: [String.t()],
          persons: [String.t()],
          declared: [map()]
        }

  @doc "`base` with each row's `labels` by `rule`, only the rows `admission` admits."
  @spec admitted(Ecto.Queryable.t(), rule(), t()) :: Ecto.Query.t()
  def admitted(base, rule, admission) do
    {person, domain} = room(admission.room)
    carried = admission.carried

    query =
      from(r in subquery(labelled(base, rule, admission)),
        where: fragment("kumbukumbu_recall_in_reach(?, ?, ?)", r.labels, ^person, ^domain),
        where: r.citation not in ^carried,
        select: r
      )

    if rule == :range, do: from(r in query, where: not is_nil(r.labels)), else: query
  end

  @doc """
  Her bookmarks of `base` (`Oneiroi.Kumbukumbu.MemoryStore.bookmarks_recall/2`)
  the ranked index may rank in `room` (kumbukumbu#72): admitted by
  `:bookmark`'s rule and of the room's split, its own domain or the
  common room, each `%{number, held: false}` and its row's columns.
  """
  @spec bookmarks_in_room(Ecto.Queryable.t(), t(), map() | :all | nil) :: Ecto.Query.t()
  def bookmarks_in_room(base, admission, :all),
    do: from(r in admitted(base, :bookmark, admission), select_merge: %{held: false})

  def bookmarks_in_room(base, admission, room) do
    json = room_json(room)

    from(r in admitted(base, :bookmark, admission),
      where: fragment("? IS NULL OR ? = ?::jsonb", r.domain_key, r.domain_key, ^json),
      select_merge: %{held: false}
    )
  end

  @doc """
  Her bookmarks of `base` the ranked index may name a door to, beside
  the ones it may rank (P23-R1 §2): those of another domain, `held`,
  never shown, and those `bookmarks_in_room/3` admits. Each `%{number,
  held}` with its line, summary and weight. One pass over `base` (kumbukumbu/retrieval#9): joined
  to the ranked set, every bookmark's admission ran again for each of
  hers it was matched against.
  """
  @spec bookmark_doors(Ecto.Queryable.t(), t(), map() | :all | nil) :: Ecto.Query.t()
  def bookmark_doors(base, admission, :all) do
    from(r in subquery(bookmarks_in_room(base, admission, :all)),
      select: %{
        resident_id: r.resident_id,
        number: r.number,
        line: r.line,
        summary: r.summary,
        weight: r.weight,
        held: false
      }
    )
  end

  def bookmark_doors(base, admission, room) do
    json = room_json(room)
    {person, domain} = room(admission.room)
    carried = admission.carried

    held =
      dynamic(
        [r],
        fragment(
          "(? IS NOT NULL AND ? IS DISTINCT FROM ?::jsonb)",
          r.domain_key,
          r.domain_key,
          ^json
        )
      )

    ranked =
      dynamic(
        [r],
        fragment("(? IS NULL OR ? = ?::jsonb)", r.domain_key, r.domain_key, ^json) and
          fragment("kumbukumbu_recall_in_reach(?, ?, ?)", r.labels, ^person, ^domain) and
          r.citation not in ^carried
      )

    from(r in subquery(base),
      where: ^dynamic([r], ^held or ^ranked),
      select: %{
        resident_id: r.resident_id,
        number: r.number,
        line: r.line,
        summary: r.summary,
        weight: r.weight,
        held:
          fragment(
            "(? IS NOT NULL AND ? IS DISTINCT FROM ?::jsonb)",
            r.domain_key,
            r.domain_key,
            ^json
          )
      }
    )
  end

  @doc """
  Her bookmarks of `base` in `room` by their domain alone, the
  standalone index's (kumbukumbu#46, kumbukumbu/retrieval#7): the room's
  and the common room's, with no admission. Each `%{resident_id,
  number, held: false}` with its line, summary and weight.
  """
  @spec bookmarks_of_room(Ecto.Queryable.t(), map() | nil) :: Ecto.Query.t()
  def bookmarks_of_room(base, room) do
    json = room_json(room)

    from(r in subquery(base),
      where: fragment("? IS NULL OR ? = ?::jsonb", r.domain_key, r.domain_key, ^json),
      select: %{
        resident_id: r.resident_id,
        number: r.number,
        line: r.line,
        summary: r.summary,
        weight: r.weight,
        held: false
      }
    )
  end

  @doc """
  Every bookmark of `base`, `held` where another domain's: those
  `bookmarks_of_room/2` gives and the ones the standalone index may
  name a door to.
  """
  @spec bookmarks_beside_room(Ecto.Queryable.t(), map() | nil) :: Ecto.Query.t()
  def bookmarks_beside_room(base, room) do
    json = room_json(room)

    from(r in subquery(base),
      select: %{
        resident_id: r.resident_id,
        number: r.number,
        line: r.line,
        summary: r.summary,
        weight: r.weight,
        held:
          fragment(
            "? IS NOT NULL AND ? IS DISTINCT FROM ?::jsonb",
            r.domain_key,
            r.domain_key,
            ^json
          )
      }
    )
  end

  defp room_json(%{person: person, domain: domain}),
    do: %{"person" => person, "domain" => domain}

  defp room_json(_common), do: nil

  @doc "The rows of `admitted/3`, read."
  @spec all(Ecto.Queryable.t(), rule(), t()) :: [map()]
  def all(base, rule, admission),
    do: Repo.all(admitted(base, rule, admission), Nearest.savepoint())

  defp room(%{person: person, domain: domain}), do: {person, domain}
  defp room(:all), do: every_domain()
  defp room(_common), do: {nil, nil}

  @doc """
  The room of her own deliberate reach, every domain of hers
  (kumbukumbu/retrieval#14), as the database's check names it: `*` for
  the person and the domain. Nothing private reaches it.
  """
  @spec every_domain() :: {String.t(), String.t()}
  def every_domain, do: {"*", "*"}

  defp labelled(base, :journal, _admission),
    do:
      from(r in subquery(base),
        select_merge: %{
          labels:
            type(
              fragment(
                "kumbukumbu_labels_inherit(kumbukumbu_derived_labels(?, 'journal', ?, ?), kumbukumbu_turn_labels(?, ?))",
                r.resident_id,
                r.record_id,
                r.own,
                r.resident_id,
                r.turn_ref
              ),
              {:array, :map}
            )
        }
      )

  defp labelled(base, :letter, admission),
    do:
      from(r in subquery(base),
        select_merge: %{
          labels:
            type(
              fragment(
                "kumbukumbu_labels_inherit(kumbukumbu_letter_labels(kumbukumbu_derived_labels(?, 'letter', ?, ?), ?, ?::text[], ?::jsonb), kumbukumbu_turn_labels(?, ?))",
                r.resident_id,
                r.record_id,
                r.own,
                r.link,
                ^admission.persons,
                ^admission.declared,
                r.resident_id,
                r.turn_ref
              ),
              {:array, :map}
            )
        }
      )

  defp labelled(base, :turn, _admission),
    do:
      from(r in subquery(base),
        select_merge: %{
          labels:
            type(
              fragment("kumbukumbu_turn_labels(?, ?)", r.resident_id, r.turn_ref),
              {:array, :map}
            )
        }
      )

  defp labelled(base, :range, _admission),
    do:
      from(r in subquery(base),
        select_merge: %{
          labels:
            type(
              fragment(
                "kumbukumbu_range_labels(?, ?, ?)",
                r.resident_id,
                r.from_turn,
                r.to_turn
              ),
              {:array, :map}
            )
        }
      )

  defp labelled(base, :bookmark, _admission), do: base

  defp labelled(base, :own, _admission),
    do: from(r in subquery(base), select_merge: %{labels: r.own})
end
