defmodule OneiroiWeb.TraversalJSON do
  @moduledoc """
  A turn's traversal runs as the witness reads them back
  (kumbukumbu/traversal#3, kumbukumbu#155; brain#178), each built here
  beside its schema (apsu#45): already
  projected under his read rights, so the client renders it as given and
  never filters or recounts.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "TraversalRuns" => runs_schema(),
      "TraversalRun" => run_schema(),
      "TraversalHop" => hop_schema(),
      "TraversalItem" => item_schema(),
      "TraversalRoute" => route_schema(),
      "TraversalStep" => step_schema(),
      "TraversalCut" => cut_schema(),
      "TraversalSplat" => splat_schema(),
      "TraversalWithheld" => withheld_schema()
    }
  end

  @doc "A turn's runs, oldest first, each as the witness's view of it."
  @spec runs([map()]) :: map()
  def runs(views), do: %{runs: Enum.map(views, &run/1)}

  @doc "One run as the witness reads it."
  @spec run(map()) :: map()
  def run(%{refused: reason, row: row}) when is_binary(reason),
    do: %{
      id: to_string(row.number),
      origin: row.origin,
      expression: row.expression,
      at: row.at,
      turn_ref: row.turn_ref,
      refused: reason,
      continues: row.continues && to_string(row.continues),
      hops: [],
      documents: [],
      cuts: [],
      revisits: 0,
      reached: 0,
      filtered: 0,
      notices: [],
      splat: nil
    }

  def run(%{row: row} = view) do
    lines = Map.get(view, :lines, %{})

    splat = splat(view)

    %{
      id: to_string(row.number),
      origin: row.origin,
      expression: if(splat, do: view.expression, else: row.expression),
      at: row.at,
      turn_ref: row.turn_ref,
      refused: nil,
      continues: row.continues && to_string(row.continues),
      hops: Enum.map(view.hops, &hop(&1, lines)),
      documents: view.documents,
      cuts: Enum.map(view.cuts, &Map.take(&1, [:kind, :hop, :held_back, :source])),
      revisits: view.revisits,
      reached: view.reached,
      filtered: view.filtered,
      notices: if(splat, do: Enum.reject(view.notices, &withheld_notice?/1), else: view.notices),
      splat: splat
    }
  end

  # A splat's run (kumbukumbu/traversal#6): whose expression it ran, the
  # audience a tool splat named, and its withheld line as this reader may
  # read it (the view already left out each entry sealed from him). The
  # line is carried here, not again among the notices.
  defp splat(%{whose: whose} = view) when is_binary(whose),
    do: %{
      whose: whose,
      audience: view.audience,
      withheld:
        Enum.map(
          view.withheld,
          &%{
            citation: &1["citation"],
            domains: List.wrap(&1["domains"]),
            decision: &1["decision"]
          }
        )
    }

  defp splat(_view), do: nil

  defp withheld_notice?(notice), do: String.starts_with?(notice, "Withheld: ")

  defp hop(h, lines), do: %{hop: h.hop, term: h.term, items: Enum.map(h.items, &item(&1, lines))}

  defp item(i, lines) do
    line = Map.get(lines, i.citation, %{})

    %{
      citation: i.citation,
      kind: i.kind,
      rating: i.rating && Float.round(i.rating * 1.0, 3),
      route: route(i.route),
      route_count: i.route_count,
      routes: Enum.map(i.routes, &route/1),
      line: Map.get(line, :line),
      private: Map.get(line, :private, false) == true
    }
  end

  defp route(%{start: s, steps: steps}),
    do: %{
      start: s,
      steps:
        Enum.map(
          steps,
          &%{
            from: &1.from,
            to: &1.to,
            type: &1.type,
            label: &1.label,
            via: &1.via,
            score: Float.round(&1.score * 1.0, 3)
          }
        )
    }

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/#{name}"}

  defp nullable(type), do: %Schema{type: type, nullable: true}

  defp runs_schema,
    do: %Schema{
      title: "TraversalRuns",
      description:
        "Every traversal run recorded on a turn, oldest first (kumbukumbu#155): default context's for the index and each one she wrote, refusals included; projected for the witness under his read rights (kumbukumbu#152).",
      type: :object,
      additionalProperties: false,
      required: [:runs],
      properties: %{runs: %Schema{type: :array, items: ref("TraversalRun")}}
    }

  defp run_schema,
    do: %Schema{
      title: "TraversalRun",
      description:
        "One run as the witness reads it: every hop's working set, the documents its ( ) terms delivered, the cuts that bit, and the tallies, each recomputed over what he can open.",
      type: :object,
      additionalProperties: false,
      required: [
        :id,
        :origin,
        :expression,
        :at,
        :turn_ref,
        :refused,
        :continues,
        :hops,
        :documents,
        :cuts,
        :revisits,
        :reached,
        :filtered,
        :notices,
        :splat
      ],
      properties: %{
        id: %Schema{type: :string},
        origin: %Schema{type: :string, enum: ~w(default_context citation_arrivals tool)},
        expression: %Schema{type: :string},
        at: %Schema{type: :string, format: :"date-time"},
        turn_ref: nullable(:string),
        refused: nullable(:string),
        continues: nullable(:string),
        hops: %Schema{type: :array, items: ref("TraversalHop")},
        documents: %Schema{type: :array, items: %Schema{type: :string}},
        cuts: %Schema{type: :array, items: ref("TraversalCut")},
        revisits: %Schema{type: :integer},
        reached: %Schema{type: :integer},
        filtered: %Schema{type: :integer},
        notices: %Schema{type: :array, items: %Schema{type: :string}},
        splat: %Schema{allOf: [ref("TraversalSplat")], nullable: true}
      }
    }

  defp splat_schema,
    do: %Schema{
      title: "TraversalSplat",
      description:
        "A splat's run (kumbukumbu/retrieval#11, kumbukumbu/traversal#6): whose expression ran (hers or the platform's), the audience a tool splat named (null for none), and its withheld line as this reader may read it, each entry sealed from him left out; null for any other run.",
      type: :object,
      additionalProperties: false,
      required: [:whose, :audience, :withheld],
      properties: %{
        whose: %Schema{type: :string, enum: ["hers", "platform"]},
        audience: nullable(:string),
        withheld: %Schema{type: :array, items: ref("TraversalWithheld")}
      }
    }

  defp withheld_schema,
    do: %Schema{
      title: "TraversalWithheld",
      description:
        "A record the audience's decision withheld (kumbukumbu/retrieval#15): its citation, the domains in conflict and the decision's id, never its words or a route.",
      type: :object,
      additionalProperties: false,
      required: [:citation, :domains, :decision],
      properties: %{
        citation: %Schema{type: :string},
        domains: %Schema{type: :array, items: %Schema{type: :string}},
        decision: nullable(:string)
      }
    }

  defp hop_schema,
    do: %Schema{
      title: "TraversalHop",
      description: "One hop's working set, in its total order; the last hop's is the result.",
      type: :object,
      additionalProperties: false,
      required: [:hop, :term, :items],
      properties: %{
        hop: %Schema{type: :integer},
        term: %Schema{type: :string},
        items: %Schema{type: :array, items: ref("TraversalItem")}
      }
    }

  defp item_schema,
    do: %Schema{
      title: "TraversalItem",
      description:
        "A record a hop kept: its rating (the unclamped sum, kumbukumbu#150), its first route, how many routes reach it (the first included) and up to KUMBUKUMBU_TRAVERSAL_ROUTES others; a bookmark's line as the witness reads it, null and private for one made in a private session (kumbukumbu#62).",
      type: :object,
      additionalProperties: false,
      required: [:citation, :kind, :rating, :route, :route_count, :routes, :line, :private],
      properties: %{
        citation: %Schema{type: :string},
        kind: %Schema{
          type: :string,
          enum:
            ~w(bookmark turn journal scenes position letter noun observation alias statement candidate house document)
        },
        rating: nullable(:number),
        route: ref("TraversalRoute"),
        route_count: %Schema{type: :integer},
        routes: %Schema{type: :array, items: ref("TraversalRoute")},
        line: nullable(:string),
        private: %Schema{type: :boolean}
      }
    }

  defp route_schema,
    do: %Schema{
      title: "TraversalRoute",
      description: "A route: its start and every connection crossed.",
      type: :object,
      additionalProperties: false,
      required: [:start, :steps],
      properties: %{
        start: %Schema{type: :string},
        steps: %Schema{type: :array, items: ref("TraversalStep")}
      }
    }

  defp step_schema,
    do: %Schema{
      title: "TraversalStep",
      description:
        "One connection crossed (kumbukumbu#149): its type, its label, the citing document for a co-citation, and its score.",
      type: :object,
      additionalProperties: false,
      required: [:from, :to, :type, :label, :via, :score],
      properties: %{
        from: %Schema{type: :string},
        to: %Schema{type: :string},
        type: %Schema{type: :string, enum: ["citation", "memory"]},
        label: %Schema{
          type: :string,
          enum: ["cites", "cited by", "co-cited by", "spans", "learned", "learned (in)"]
        },
        via: nullable(:string),
        score: %Schema{type: :number}
      }
    }

  defp cut_schema,
    do: %Schema{
      title: "TraversalCut",
      description:
        "A cut that bit (kumbukumbu#150, #151): its kind, its hop (0 for the start), how many it held back, and the source for a fan-out.",
      type: :object,
      additionalProperties: false,
      required: [:kind, :hop, :held_back, :source],
      properties: %{
        kind: %Schema{type: :string, enum: ["fanout", "results", "total"]},
        hop: %Schema{type: :integer},
        held_back: %Schema{type: :integer},
        source: nullable(:string)
      }
    }
end
