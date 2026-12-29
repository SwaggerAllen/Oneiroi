defmodule Oneiroi.Kumbukumbu.Memory.Records do
  @moduledoc """
  The records port (kumbukumbu#127): whether a row another system owns
  exists, for a tag or a revision that targets it (`Oneiroi.Ref.Kinds`'s
  taggable kinds that are not memory's own: a position, a prediction, a
  date, a figure, a document, a journal day or row, a habit, a seed).

  A port for the tree port's reason (`Oneiroi.Kumbukumbu.Memory.Tree`): the
  owners read memory, so a call back would be the cycle Boundary and the
  cycles gate refuse. The implementation is named in
  `KUMBUKUMBU_RECORDS` and read at the call.

  It also checks a memory write's citations for its writer (seshat
  #148): a bookmark's line and summary, a letter's words. The library
  follows each citation new in them; one that does not resolve refuses
  the write, and a short form comes back canonical.
  """

  @doc "Bookmark matches above the face floor. Trial and preview modes only use cached vectors."
  @callback bookmark_faces(String.t(), map() | nil, list(), float(), atom(), [integer()]) :: [
              map()
            ]

  @doc "`bookmark_faces/6` for each of a turn's vectors (nil for none), the filings read once."
  @callback bookmark_faces_many(String.t(), map() | nil, [list() | nil], float(), atom(), [
              integer()
            ]) :: [[map()]]

  @doc "Current retrieval identity and inherited policy for an owner target."
  @callback recall_metadata(String.t(), String.t()) :: map() | nil
  @doc "`recall_metadata/2` for many targets in one batch, keyed by target."
  @callback recall_metadata_many(String.t(), [String.t()]) :: map()
  @callback recall_history(String.t(), [String.t()]) :: map()

  @doc """
  `recall_metadata_many/2` for house targets, read from the named units'
  rows alone, never the house whole, for a traversal's hops
  (kumbukumbu/retrieval#7, #14): a unit of a house she cannot read
  answers unlabelled.
  """
  @callback house_metadata_named(String.t(), [String.t()]) :: map()

  @doc """
  Of the noun documents `nouns` (`noun/<id>`, no slug), those that exist
  for `audience` (kumbukumbu/memory#3): some name of theirs reaches it,
  decided part by part by the one decision. A noun none of whose names
  reaches it is left out.
  """
  @callback nouns_reaching(String.t(), [String.t()], map()) :: [String.t()]

  @doc """
  Each of `citations` (hers, or a house unit's whole citation) in one
  identifying line as she can open it now (kumbukumbu/edges#2's
  projection, for a splat's reached records): `citation => line`; one she
  cannot open now is left out.
  """
  @callback record_lines(String.t(), [String.t()]) :: %{String.t() => String.t()}
  @optional_callbacks recall_metadata: 2,
                      nouns_reaching: 3,
                      record_lines: 2,
                      recall_metadata_many: 2,
                      recall_history: 2,
                      bookmark_faces_many: 6

  @doc """
  The ranges and summaries of the resident's scenes named by owner
  (`<day>/<number>`), for their derived facts (kumbukumbu#240,
  seshat#195); an owner with no row is left out.
  """
  @callback scene_ranges(resident_id :: String.t(), owners :: [String.t()]) :: [struct()]

  @doc """
  The next page of the resident's scenes' ranges in order after
  `cursor` (nil for the first), at most `limit`, for a seed of their
  derived facts: the ranges, and the next cursor or `:done`.
  """
  @callback scene_page(resident_id :: String.t(), cursor :: term() | nil, limit :: pos_integer()) ::
              {[struct()], term() | :done}

  @doc "`:ok` when the row exists for the resident, `:absent` when it does not."
  @callback exists(resident_id :: String.t(), kind :: String.t(), id :: String.t()) ::
              :ok | :absent

  @doc """
  The named `fields` of a write checked for `writer` (seshat#148):
  `{:ok, fields, rewrites}`, the fields as they are to be stored and
  each `%{from, to}` respelled; `{:error, error}` naming each citation
  that does not resolve, and nothing is to be written.
  """
  @callback check_citations(writer :: term(), fields :: map(), keys :: [term()]) ::
              {:ok, map(), [map()]} | {:error, term()}

  @doc """
  Her authored citations for a traversal (kumbukumbu/traversal#5): each
  occurrence in a source's own words naming one of her records, out of
  `targets` (`:from`) or into them (`:to`), targets written
  `<kind>/<id>` with no slug. Each link is `%{from, to, ordinal, string,
  via, record}`: `via` the noun observation that made it, `record` the
  citing record's `{kind, id}` where a record nobody edits holds it.
  """
  @callback citation_links(
              resident_id :: String.t(),
              targets :: [String.t()],
              side :: :from | :to
            ) ::
              [map()]

  @doc "Authored citation occurrences from the library's canonical grammar, in word order."
  @callback citation_occurrences(String.t()) :: [map()]

  @doc """
  A record's citations kept as it is written (seshat#145): the library
  records each occurrence in `text` against the record (`kind` bookmark
  or letter, its number as `id`), bound at `at`, the event's instant.
  """
  @callback record_citations(
              resident_id :: String.t(),
              kind :: String.t(),
              id :: String.t(),
              text :: String.t() | nil,
              at :: DateTime.t()
            ) :: :ok
end
