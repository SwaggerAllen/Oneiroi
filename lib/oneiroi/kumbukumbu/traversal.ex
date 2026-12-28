defmodule Oneiroi.Kumbukumbu.Traversal do
  @moduledoc """
  One traversal language for her memory (kumbukumbu#148 to #155): a run
  she writes, its continuation, default context's edge pull, the record
  every run keeps, and each reader's view of it.

  A run she writes is parsed (`Traversal.Expression`), refused before it
  runs when it does not parse, and refused when a hop would follow what
  a turn cites (#148, #149), each with a diagnostic and nothing else; else
  run over her graph (`Traversal.Graph`) under the caps
  `KUMBUKUMBU_TRAVERSAL_FANOUT` and `KUMBUKUMBU_TRAVERSAL_TOTAL`, and
  recorded on `traversal-<resident_id>`, on her turn when one is open
  and without one when none is (the run still answers, and counts
  nothing: a call outside a turn records no uses, kumbukumbu#43). A
  trial records nothing. It reads only: no bookmark, edge, citation,
  weight, seed count or `used` row comes of it (#153); what it returned
  is counted as returned through the turn's uses, by the tool's answer
  (`Oneiroi.Brain.Toolkit.Uses`), and never learned from.

  Default context's run (#154) is the index's hop out of the seeds to
  the candidates, uncapped, recorded with the turn's context; the index
  reads its arithmetic off what the hop gathered, unchanged
  (`Oneiroi.Kumbukumbu.Retrieval.Ranking.pull/2`).

  Readers (#152, #155): she reads her runs whole; the witness reads each
  projected under his read rights (a turn of a private session she has
  not shared, or a sealed turn, withheld; a bookmark of such a session
  kept, marked and without its words); a delivery past the dyad is
  projected by the one write decision (kumbukumbu/domains#13), record by record.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu.Conversation,
      Oneiroi.Kumbukumbu.Events,
      Oneiroi.Kumbukumbu.Retrieval,
      Oneiroi.Kumbukumbu.ConversationStore,
      Oneiroi.Kumbukumbu.MemoryStore,
      Oneiroi.Kumbukumbu.RetrievalStore,
      Oneiroi.Kumbukumbu.Error
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :traversal

  alias Oneiroi.Kumbukumbu.Retrieval
  alias Oneiroi.Kumbukumbu.Traversal.CitationArrivals
  alias Oneiroi.Kumbukumbu.Traversal.Expression
  alias Oneiroi.Kumbukumbu.Traversal.Graph
  alias Oneiroi.Kumbukumbu.Traversal.Service
  alias Oneiroi.Kumbukumbu.Traversal.Splat
  alias Oneiroi.Kumbukumbu.Traversal.View

  @type ctx :: Service.ctx()

  defexport(caps, do: Service.caps())
  defexport(citation_arrivals_label, do: CitationArrivals.label())
  defexport(citation_arrivals_numbers(arg1), do: CitationArrivals.numbers(arg1))

  defexport(citation_arrivals_project_text(arg1, arg2, arg3),
    do: CitationArrivals.project_text(arg1, arg2, arg3)
  )

  defexport(citation_arrivals_reason, do: CitationArrivals.reason())
  defexport(citation_arrivals_record(arg1, arg2), do: CitationArrivals.record(arg1, arg2))
  defexport(citation_arrivals_return_paths(arg1), do: CitationArrivals.return_paths(arg1))
  defexport(citation_arrivals_text(arg1), do: CitationArrivals.text(arg1))
  defexport(citation_arrivals_view(arg1, arg2, arg3), do: CitationArrivals.view(arg1, arg2, arg3))

  defexport(citation_arrivals_walk(arg1, arg2, arg3, arg4, arg5),
    do: CitationArrivals.walk(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(citations(arg1), do: Service.citations(arg1))
  defexport(cited(arg1, arg2), do: Service.cited(arg1, arg2))
  defexport(run_cited(arg1, arg2, arg3, arg4), do: Service.run_cited(arg1, arg2, arg3, arg4))
  defexport(continue(arg1, arg2, arg3), do: Service.continue(arg1, arg2, arg3))
  defexport(default_context(arg1, arg2, arg3), do: Service.default_context(arg1, arg2, arg3))
  defexport(expression_citations(arg1, arg2), do: Service.expression_citations(arg1, arg2))
  defexport(get(arg1, arg2), do: Service.get(arg1, arg2))
  defexport(graph_bookmark(arg1, arg2), do: Graph.bookmark(arg1, arg2))
  defexport(graph_for_resident(arg1, arg2), do: Graph.for_resident(arg1, arg2))

  defexport(graph_for_resident(arg1, arg2, arg3), do: Graph.for_resident(arg1, arg2, arg3))
  defexport(splat_spread(arg1, arg2), do: Splat.spread(arg1, arg2))
  defexport(splat_limits, do: Splat.limits())
  defexport(splat_short(arg1, arg2), do: Splat.short(arg1, arg2))
  defexport(splat_nothing_line, do: Splat.nothing_line())
  defexport(splat_time_line, do: Splat.time_line())
  defexport(splat_failed_line, do: Splat.failed_line())
  defexport(splat_failed(arg1, arg2), do: Splat.failed(arg1, arg2))
  defexport(splat_continuations(arg1, arg2), do: Splat.continuations(arg1, arg2))
  defexport(splat_route_names(arg1), do: Splat.route_names(arg1))
  defexport(splat_default_branches, do: Splat.default_branches())
  defexport(splat_default(arg1), do: Service.splat_default(arg1))
  defexport(parse(arg1), do: Expression.parse(arg1))

  defexport(splat_view(arg1, arg2, arg3, arg4),
    span: false,
    do: Splat.view(arg1, arg2, arg3, arg4)
  )

  defexport(set_splat_default(arg1, arg2, arg3),
    do: Service.set_splat_default(arg1, arg2, arg3)
  )

  defexport(record_splat(arg1, arg2, arg3, arg4),
    do: Service.record_splat(arg1, arg2, arg3, arg4)
  )

  @doc "Whether an expression reaches records of `kind`: exactly the kinds common recall admits (kumbukumbu/traversal#4)."
  defexport(reaches_kind?(arg1), span: false, do: Retrieval.common_recall_admits_kind?(arg1))
  defexport(graph_parse(arg1, arg2), do: Graph.parse(arg1, arg2))
  defexport(graph_reach_snapshot(arg1, arg2, arg3), do: Graph.reach_snapshot(arg1, arg2, arg3))
  defexport(her_view(arg1), do: Service.her_view(arg1))
  defexport(load(arg1), do: Service.load(arg1))
  defexport(on_turn(arg1, arg2), do: Service.on_turn(arg1, arg2))

  defexport(record_citation_arrivals(arg1, arg2, arg3, arg4, arg5),
    do: Service.record_citation_arrivals(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(record_default(arg1, arg2, arg3, arg4, arg5),
    do: Service.record_default(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(row_view(arg1, arg2), do: Service.row_view(arg1, arg2))
  defexport(row_view(arg1, arg2, arg3), do: Service.row_view(arg1, arg2, arg3))
  defexport(run(arg1, arg2, arg3), do: Service.run(arg1, arg2, arg3))
  defexport(shown, do: Service.shown())
  defexport(slug(arg1), do: Service.slug(arg1))
  defexport(view_view(arg1, arg2, arg3), span: false, do: View.view(arg1, arg2, arg3))
  defexport(view_view(arg1, arg2, arg3, arg4), span: false, do: View.view(arg1, arg2, arg3, arg4))

  # A system registry (apsu#93): its projector, gathered by
  # `Oneiroi.Kumbukumbu`.
  @doc false
  def children, do: [Oneiroi.Kumbukumbu.Traversal.Projectors.Traversal]

  # A system registry (apsu#93): the settings this subsystem reads,
  # gathered into `Oneiroi.Kumbukumbu.config/0`; read as
  # `Config.fetch!(:kumbukumbu, key)` as before.
  @doc false
  def config do
    [
      # The edges' deliberate rebuild (kumbukumbu#129): off until the
      # operator starts it, on an evening the witness chooses.
      # One traversal language (kumbukumbu#148 to #155): the caps a run
      # she writes keeps, each cut named and continued; default context's
      # run is uncapped (#154). The five-hop limit is a decision, not one
      # of these.
      {:traversal_fanout, "KUMBUKUMBU_TRAVERSAL_FANOUT",
       cast: :integer,
       default: "10",
       tag: :bound,
       usage:
         "F: how many matched records one source keeps a hop in a traversal she writes, by its own pair score; the rest held back, named and continued (kumbukumbu#150); a guess"},
      {:traversal_total, "KUMBUKUMBU_TRAVERSAL_TOTAL",
       cast: :integer,
       default: "100",
       tag: :bound,
       usage:
         "T: how many records one traversal run keeps across its start and every hop; the rest held back, named and continued (kumbukumbu#150); a guess"},
      # The splat's reached room and time bound (kumbukumbu/retrieval#11):
      # guesses, measured by the build before and after.
      {:splat_reached_lines, "KUMBUKUMBU_SPLAT_REACHED_LINES",
       cast: :integer,
       default: "8",
       tag: :bound,
       usage:
         "how many lines the splat's reached room holds in default context, its citation share among them (kumbukumbu/retrieval#11); a guess"},
      {:splat_reached_tokens, "KUMBUKUMBU_SPLAT_REACHED_TOKENS",
       cast: :integer,
       default: "600",
       tag: :bound,
       usage:
         "the estimated tokens the splat's reached room holds in default context (kumbukumbu/retrieval#11); a guess"},
      {:splat_reached_per_anchor, "KUMBUKUMBU_SPLAT_REACHED_PER_ANCHOR",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "at most how many of the reached room's lines come from any one anchor, the citation share and the rest together (kumbukumbu/retrieval#11); a guess"},
      {:splat_traversal_ms, "KUMBUKUMBU_SPLAT_TRAVERSAL_MS",
       cast: :integer,
       default: "2000",
       tag: :bound,
       usage:
         "how long the splat's traversal may run before the anchors stand alone and the room says the spread was cut short by time (kumbukumbu/retrieval#11); a guess"},
      # The splat tool's house maximum (brain/bookmarks#2): what she may
      # ask for in K and the reached room's limits; guesses.
      {:splat_max_anchors, "KUMBUKUMBU_SPLAT_MAX_ANCHORS",
       cast: :integer,
       default: "12",
       tag: :bound,
       usage:
         "the most anchors (K) a call of the splat tool may ask for (brain/bookmarks#2); a guess"},
      {:splat_max_reached_lines, "KUMBUKUMBU_SPLAT_MAX_REACHED_LINES",
       cast: :integer,
       default: "24",
       tag: :bound,
       usage:
         "the most lines a call of the splat tool may ask its reached room to hold (brain/bookmarks#2); a guess"},
      {:splat_max_reached_tokens, "KUMBUKUMBU_SPLAT_MAX_REACHED_TOKENS",
       cast: :integer,
       default: "2000",
       tag: :bound,
       usage:
         "the most estimated tokens a call of the splat tool may ask its reached room to hold (brain/bookmarks#2); a guess"},
      {:traversal_routes, "KUMBUKUMBU_TRAVERSAL_ROUTES",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "P: how many of a returned record's other routes a traversal's answer shows beside its first, the rest counted (kumbukumbu#151); a guess"}
    ]
  end
end
