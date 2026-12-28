defmodule Oneiroi.Kumbukumbu.MemoryStore do
  @moduledoc """
  The memory tables, their schemas and the queries over them
  (conventions §6): the bookmarks and their proposals, the tags and
  taggings, the revisions, the house letters, the derived labels and
  record proposals, the reacts, the traversal runs and the scene facts.

  A store at the bottom of the system (`systems/kumbukumbu/memory-store.md`):
  every subsystem that reads these tables depends on it, and it depends
  only on the conversation store, whose sessions and thread replies its
  reads join.
  """
  # Its schemas are exported, the namespace whole (the 12-25 ruling on
  # struct namespaces): the subsystems that read these tables match them by struct and query them by
  # schema in `from`, and no function can stand in for a schema in a
  # query. Its queries and helpers are not: they are the facade's.
  # oneiroi:allow unwrapped_export a struct namespace, as said above
  use Boundary,
    deps: [Oneiroi.Kumbukumbu.ConversationStore],
    exports: {:all, except: [Queries]}

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :memory_store

  alias Oneiroi.Kumbukumbu.MemoryStore.Queries

  defexport(bookmark(arg1), do: Queries.bookmark(arg1))

  defexport(bookmark_anchors(arg1), do: Queries.bookmark_anchors(arg1))

  defexport(bookmark_days(arg1, arg2, arg3), do: Queries.bookmark_days(arg1, arg2, arg3))

  defexport(bookmark_identities(arg1), do: Queries.bookmark_identities(arg1))

  defexport(bookmarks, do: Queries.bookmarks())
  defexport(bookmarks_numbered(arg1), do: Queries.bookmarks_numbered(arg1))
  defexport(bookmarks_among(arg1), do: Queries.bookmarks_among(arg1))
  defexport(bookmarks_recall(arg1, arg2), do: Queries.bookmarks_recall(arg1, arg2))
  defexport(bookmarks_recall(arg1, arg2, arg3), do: Queries.bookmarks_recall(arg1, arg2, arg3))

  defexport(bookmarks_page(arg1, arg2, arg3, arg4),
    do: Queries.bookmarks_page(arg1, arg2, arg3, arg4)
  )

  defexport(classified_labels(arg1, arg2), do: Queries.classified_labels(arg1, arg2))

  defexport(delivered_feedback_outputs(arg1, arg2),
    do: Queries.delivered_feedback_outputs(arg1, arg2)
  )

  defexport(derived_labels(arg1, arg2), do: Queries.derived_labels(arg1, arg2))

  defexport(house_letter(arg1, arg2), do: Queries.house_letter(arg1, arg2))

  defexport(house_letter_noticed(arg1, arg2), do: Queries.house_letter_noticed(arg1, arg2))

  defexport(house_letter_turns(arg1, arg2), do: Queries.house_letter_turns(arg1, arg2))

  defexport(house_letters(arg1), do: Queries.house_letters(arg1))

  defexport(house_letters_numbered(arg1, arg2), do: Queries.house_letters_numbered(arg1, arg2))

  defexport(house_letters_unread(arg1, arg2), do: Queries.house_letters_unread(arg1, arg2))

  defexport(letter_noticed, span: false, do: Queries.noticed())

  defexport(house_letters_recall(arg1, arg2, arg3),
    do: Queries.house_letters_recall(arg1, arg2, arg3)
  )

  defexport(house_letters_to(arg1), test: true, do: Queries.house_letters_to(arg1))

  defexport(letter?(arg1), do: Queries.letter?(arg1))

  defexport(letter_envelopes(arg1), do: Queries.letter_envelopes(arg1))

  defexport(max_bookmark_number(arg1), do: Queries.max_bookmark_number(arg1))

  defexport(open_proposals, do: Queries.open_proposals())

  defexport(pinned_bookmarks, do: Queries.pinned_bookmarks())
  defexport(pinned_numbers, do: Queries.pinned_numbers())

  defexport(proposals_in(arg1), do: Queries.proposals_in(arg1))

  defexport(reacts, do: Queries.reacts())

  defexport(reacts(arg1), do: Queries.reacts(arg1))

  defexport(readable_citation_bookmarks(arg1, arg2),
    do: Queries.readable_citation_bookmarks(arg1, arg2)
  )

  defexport(record_proposals, do: Queries.record_proposals())

  defexport(revisions, do: Queries.revisions())

  defexport(revisions_of(arg1, arg2), do: Queries.revisions_of(arg1, arg2))

  defexport(tagged(arg1), do: Queries.tagged(arg1))

  defexport(taggings(arg1, arg2), do: Queries.taggings(arg1, arg2))

  defexport(tags, do: Queries.tags())

  defexport(timeline_anchors, do: Queries.timeline_anchors())

  defexport(timeline_bookmarks(arg1, arg2, arg3),
    do: Queries.timeline_bookmarks(arg1, arg2, arg3)
  )
end
