defmodule Oneiroi.Seshat.Search do
  @moduledoc """
  The one search's orchestration (kumbukumbu#59, spec F66): each scope
  run over its halves, the library's (`Index.search_within/5`) and
  memory's (`Kumbukumbu.search_words/4`, `search_words_page/4`,
  `search_bookmarks/4`, `search_letters/4`, `surfaced/5`), narrowed,
  sorted, interleaved for `everything`, and each hit shaped as the
  typed result the client opens. Here rather than in the web layer so it
  is reusable past HTTP; the controller parses the request and renders
  the answer. In the library because it reads memory, never the other
  way round.

  The subsystem's facade (apsu#93): its siblings and the system's facade
  call it here; the work is `Search.Service`'s.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Journal,
      Oneiroi.Seshat.Library
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :search

  alias Oneiroi.Seshat.Search.Service

  @doc "At most this many results a scope, and a words page's size."
  defexport(page_size(), do: Service.page_size())

  @doc "Runs one scope for the resident: `{:ok, %{results: [...]}}`, with `page` and `more` for the words; `{:error, error}` when the library's half could not embed the query."
  defexport(run(id, q, scope, req), do: Service.run(id, q, scope, req))
end
