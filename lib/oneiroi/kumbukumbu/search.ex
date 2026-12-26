defmodule Oneiroi.Kumbukumbu.Search do
  @moduledoc """
  Memory's halves of the one search (kumbukumbu#59): the words of the
  transcripts, the bookmarks by their line, summary and tags, and what
  her memory would surface for the words. The library's search
  (`Oneiroi.Seshat.Search`) interleaves
  them with the library's (seshat#53); each half ranks its own.

  None of them lists a private, unshared session's words (spec §6.3):
  the words half leaves its messages out in the query as well as by the
  policy, and the bookmarks a private session holds are left out of the
  other two, since a bookmark made there is its words too.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Nisaba,
      Oneiroi.Kumbukumbu.Conversations,
      Oneiroi.Kumbukumbu.Memory,
      Oneiroi.Kumbukumbu.Retrieval,
      Oneiroi.Kumbukumbu.ConversationStore,
      Oneiroi.Kumbukumbu.RetrievalStore,
      Oneiroi.Kumbukumbu.Error
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :search

  alias Oneiroi.Kumbukumbu.Search.NearestDiagnostic
  alias Oneiroi.Kumbukumbu.Search.Passages
  alias Oneiroi.Kumbukumbu.Search.Service

  defexport(bookmarks(arg1, arg2, arg3), do: Service.bookmarks(arg1, arg2, arg3))
  defexport(bookmarks(arg1, arg2, arg3, arg4), do: Service.bookmarks(arg1, arg2, arg3, arg4))
  defexport(letters(arg1, arg2, arg3, arg4), do: Service.letters(arg1, arg2, arg3, arg4))
  defexport(nearest_diagnostic_explain(arg1, arg2), do: NearestDiagnostic.explain(arg1, arg2))
  defexport(passages_refresh(arg1, arg2), do: Passages.refresh(arg1, arg2))

  defexport(passages_search(arg1, arg2, arg3, arg4, arg5),
    do: Passages.search(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(passages_search(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Passages.search(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(surfaced(arg1, arg2, arg3, arg4, arg5),
    do: Service.surfaced(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(words(arg1, arg2, arg3, arg4), do: Service.words(arg1, arg2, arg3, arg4))
  defexport(words_page(arg1, arg2, arg3, arg4), do: Service.words_page(arg1, arg2, arg3, arg4))

  # A system registry (apsu#93): the passage worker and its schedule
  # (kumbukumbu#49), gathered by `Oneiroi.Kumbukumbu`.
  @doc false
  def oban_queues do
    [{:kumbukumbu_passages, cron: [{"*/10 * * * *", Oneiroi.Kumbukumbu.Search.PassageWorker}]}]
  end

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_search_timed_out,
       "the transcript search by meaning ran past KUMBUKUMBU_SEARCH_TIMEOUT_MS through the passage index too: exactly and then approximately, or approximately as asked (kumbukumbu#245)",
       remedy:
         "search again with a narrower range (from and to) or whose words, or by phrase; the platform's, raise KUMBUKUMBU_SEARCH_TIMEOUT_MS if searches are slow"},
      {:kumbukumbu_search_index_unbuilt,
       "the transcript search by meaning needed the passage index (its exact read ran past KUMBUKUMBU_SEARCH_TIMEOUT_MS, or the approximate read was asked for) and the index is not built yet (kumbukumbu#245, apsu#82)",
       remedy:
         "search again with a narrower range (from and to) or whose words, or by phrase; the platform's, the background build makes the index after a deploy and daily"},
      {:kumbukumbu_search_index_invalid,
       "the transcript search by meaning needed the passage index and the index is invalid, left by a concurrent build that did not finish (kumbukumbu#245, apsu#82)",
       remedy:
         "search again with a narrower range or by phrase; the platform's, the background build drops and builds it again at its next run"},
      {:kumbukumbu_search_index_unsupported,
       "the transcript search by meaning needed the passage index and the database's pgvector has no iterative scans (before 0.8), so a scan filtered to her would answer short (kumbukumbu#245)",
       remedy:
         "search again with a narrower range or by phrase; the platform's, upgrade pgvector to 0.8 or later"},
      {:kumbukumbu_diagnostic_kind_unknown,
       "the nearest diagnostic explains recall's transcript read alone (apsu#85)",
       remedy: "ask for kind=passage"}
    ]
  end

  # A system registry (apsu#93): the settings this subsystem reads,
  # gathered into `Oneiroi.Kumbukumbu.config/0`; read as
  # `Config.fetch!(:kumbukumbu, key)` as before.
  @doc false
  def config do
    [
      {:search_timeout_ms, "KUMBUKUMBU_SEARCH_TIMEOUT_MS",
       cast: :integer,
       default: "10000",
       tag: :bound,
       usage:
         "the statement timeout of the transcript search by meaning in milliseconds, more than recall's since she asked for it and it reads exactly; past it the search answers from the passage index's approximate read, said as such, under the same bound (kumbukumbu#245)"},
      {:passage_batch, "KUMBUKUMBU_PASSAGE_BATCH",
       cast: :integer,
       default: "2000",
       tag: :bound,
       usage:
         "how many messages one passage run embeds for a resident (kumbukumbu#49), oldest first; a backlog takes several runs, ten minutes apart, rather than one long one"},
      {:passage_parts, "KUMBUKUMBU_PASSAGE_PARTS",
       cast: :integer,
       default: "400",
       tag: :bound,
       usage:
         "how many passages one run embeds for a resident (kumbukumbu#96): messages are taken while their parts fit, the first always, so a long message is embedded whole in a run of its own; bounds one run's work and memory where the old twenty-part cap dropped a long message's end; a guess"},
      {:passage_chars, "KUMBUKUMBU_PASSAGE_CHARS",
       cast: :integer,
       default: "1500",
       tag: :bound,
       usage:
         "the longest passage a message is cut into for the transcripts by meaning (kumbukumbu#49): one paragraph cut at this bound, so a hit is a place in a message and not the whole of a long one; a guess"}
    ]
  end
end
