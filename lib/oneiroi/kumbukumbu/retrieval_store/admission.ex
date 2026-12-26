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
      (kumbukumbu/domains#12);
    * `:own`: the labels the owner selected (a document's registration).
  """

  import Ecto.Query, only: [from: 2, subquery: 1]

  alias Oneiroi.Repo

  @type rule :: :journal | :letter | :turn | :range | :bookmark | :own

  @typedoc """
  What a turn's admission reads: the room (nil for the common room alone),
  the citations it carries, and for a housemate's letter her dyad's
  persons and declared domains, each `%{"person", "domain"}`.
  """
  @type t :: %{
          room: %{person: String.t(), domain: String.t()} | nil,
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

  @doc "The rows of `admitted/3`, read."
  @spec all(Ecto.Queryable.t(), rule(), t()) :: [map()]
  def all(base, rule, admission), do: Repo.all(admitted(base, rule, admission))

  defp room(%{person: person, domain: domain}), do: {person, domain}
  defp room(_common), do: {nil, nil}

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

  defp labelled(base, :bookmark, _admission),
    do:
      from(r in subquery(base),
        select_merge: %{
          labels:
            type(
              fragment(
                "coalesce(kumbukumbu_turn_labels(?, ?), ARRAY[kumbukumbu_session_label(?, ?)])",
                r.resident_id,
                r.anchor_ref,
                r.resident_id,
                r.session_key
              ),
              {:array, :map}
            )
        }
      )

  defp labelled(base, :own, _admission),
    do: from(r in subquery(base), select_merge: %{labels: r.own})
end
