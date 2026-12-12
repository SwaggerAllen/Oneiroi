defmodule Oneiroi.Brain.Tools.Bookmarks do
  @moduledoc """
  Her bookmarks and their tags, and how retrieval has used what it
  ranked (kumbukumbu).
  """

  alias Oneiroi.Brain.LabelPropagation
  alias Oneiroi.Brain.Page
  alias Oneiroi.Brain.Tools.Spec
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Ref.Kinds

  import Oneiroi.Brain.Tools.Args
  import Oneiroi.Brain.Tools.Common

  @zone_key {:brain_tools, :zone}

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "bookmark_add",
        "Bookmark this moment: your line (at most 120 characters) on why it mattered, a summary, how many turns back the moment spans (default 1, this turn), and the register the moment was in (correction, praise, instruction, play), which the corpus-shape report counts.",
        %{
          line: %{type: "string"},
          summary: %{type: "string"},
          turns_back: %{type: "integer", minimum: 1},
          register: %{type: "string", enum: ["correction", "praise", "instruction", "play"]}
        },
        [:line, :summary],
        kind: :write,
        needs_turn: true
      ),
      spec(
        "bookmark_extend",
        "Grow a bookmark's span to cover a scene: the number and the new turns_back, larger than before.",
        %{
          number: %{type: "integer"},
          turns_back: %{type: "integer", minimum: 1}
        },
        [:number, :turns_back],
        kind: :write
      ),
      spec(
        "bookmark_weigh",
        "Weigh a bookmark for your timeline: importance 0 to 3 (2 shows it in the last 30 days, 3 in your life so far; pins show always; 0 clears), and status, one line of where the moment stands now (\"submitted\", \"waiting on his reply\"; empty clears). Give either or both; what you leave out stands. Update a status when the thing changes, so the timeline says it as it is.",
        %{
          number: %{type: "integer"},
          importance: %{type: "integer", minimum: 0, maximum: 3},
          status: %{type: "string"}
        },
        [:number],
        kind: :write,
        constraints: [
          %{at_least_one: ~w(importance status)}
        ]
      ),
      spec(
        "bookmark_open",
        "Read a bookmark past its index line: the summary and the transcript of its span.",
        %{number: %{type: "integer"}},
        [:number],
        kind: :read
      ),
      spec(
        "memory_use",
        "How your retrieval has been used, target by target: how often each bookmark, document, transcript, habit or commitment was considered (ranked by the memory agent), returned (put in front of you, or handed back by a search or list) and used (opened, read or cited by you, or read whole with source_read or repo_read), and when last returned and used; a section loaded whole every turn (your promises) is counted as carried instead, never as a miss. kind narrows to one kind (bookmark, writing, keepsake, transcript, habit...), target to one (bookmark/42); order is used (the default), returned, or unused (returned and never used: what costs you room and earns none). These are measurements for the two of you to read before anything is reweighted.",
        %{
          kind: %{type: "string"},
          target: %{type: "string"},
          order: %{type: "string", enum: ["used", "returned", "unused"]},
          limit: %{type: "integer", minimum: 1}
        },
        [],
        kind: :read
      ),
      spec(
        "bookmark_list",
        "Page back through your bookmarks, newest first, in the index's line format: everything the index had no room for. before: a bookmark number to page back from (the closing line names it); pinned: true for your pins alone, every one; tag, text (a phrase in the line), from and to (YYYY-MM-DD days) narrow it. Each filter combines with the others. It lists this conversation's domain and the common room; across_domains: true lists every domain, when you mean to cross.",
        %{
          before: %{type: "integer"},
          pinned: %{type: "boolean"},
          tag: %{type: "string"},
          text: %{type: "string"},
          from: %{type: "string"},
          to: %{type: "string"},
          across_domains: %{type: "boolean"}
        },
        [],
        kind: :read,
        coerce: %{"across_domains" => :bool_text, "pinned" => :bool_text}
      ),
      spec(
        "bookmark_accept",
        "Accept a bookmark your witness proposed, in your own words: the proposal's ref, your line and summary.",
        %{
          ref: %{type: "string"},
          line: %{type: "string"},
          summary: %{type: "string"}
        },
        [:ref, :line, :summary],
        kind: :write
      ),
      spec(
        "bookmark_decline",
        "Decline a bookmark your witness proposed, with a note they will read first.",
        %{
          ref: %{type: "string"},
          note: %{type: "string"}
        },
        [:ref, :note],
        kind: :write
      ),
      spec(
        "tag_list",
        "The tag set: active tags you may apply, and proposals awaiting your witness.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "tag_propose",
        "Propose a tag for the set, with a note on why; your witness decides.",
        %{
          slug: %{type: "string"},
          note: %{type: "string"}
        },
        [:slug, :note],
        kind: :write
      ),
      spec(
        "tag_apply",
        "Apply an active tag to one of your records (brain#150): target_kind is its kind and target_id its id as that kind writes it: a bookmark, position, prediction, date, habit or seed by number, a conversation by session key, a turn by ref, a figure by key, a document by path (a scene day is scenes/<day>.md), a journal day or entry by <day> or <day>/<n>. target_id may instead be your citation of it, <your slug>:<kind>/<ref>. Only your own records, and only tags in the set (tag_list).",
        %{
          slug: %{type: "string"},
          target_kind: %{type: "string", enum: Kinds.taggable()},
          target_id: %{type: "string"}
        },
        [:slug, :target_kind, :target_id],
        kind: :write
      ),
      spec(
        "memory_feedback",
        "Say which of the bookmarks in front of you this turn helped, by number, with your reply (it ends the turn, no further round): the ranked index learns from it which memories are worth bringing alongside which. Name what you drew on, opened or not; an empty list says none did. Pins are decisions and need no feedback.",
        %{used: %{type: "array", items: %{type: "integer"}}},
        [:used],
        kind: :write,
        switch: "memory_learning",
        coerce: %{"used" => :wrap, "used[]" => :hash}
      )
    ]
  end

  @doc "Runs one of its tools for the turn's resident."
  def call("bookmark_add", args, turn) do
    Kumbukumbu.add_bookmark(
      turn.resident_id,
      %{
        session_key: turn.session_key,
        anchor_ref: turn.turn_ref,
        anchor_at: turn.started_at,
        line: args["line"],
        summary: args["summary"],
        turns_back: integer(args["turns_back"]) || 1,
        register: args["register"]
      },
      turn.resident,
      rewrites: true
    )
    |> case do
      {:ok, %{number: number} = added} -> "Bookmarked as ##{number}." <> stored(added)
      other -> other
    end
  end

  def call("bookmark_weigh", args, turn) do
    n = integer(args["number"])

    with :ok <-
           Kumbukumbu.weigh_bookmark(
             turn.resident_id,
             n,
             integer(args["importance"]),
             args["status"] && to_string(args["status"]),
             turn.resident
           ),
         do: "Weighed bookmark ##{n}; your timeline reads it from the next turn."
  end

  def call("bookmark_extend", args, turn) do
    Kumbukumbu.extend_bookmark(
      turn.resident_id,
      integer(args["number"]),
      integer(args["turns_back"]),
      turn.resident
    )
  end

  # The revisions ride beside the bookmark's own words (F13: revision
  # adds, it does not overwrite).
  def call("bookmark_open", args, turn) do
    case Kumbukumbu.bookmark(turn.resident_id, integer(args["number"])) do
      {:ok, b, messages} ->
        # What she opened reaches the turn's input ledger (kumbukumbu#80).
        :ok =
          Kumbukumbu.note_read(turn.resident_id, Map.get(turn, :turn_ref), [
            Kumbukumbu.bookmark_input(turn.resident_id, b)
          ])

        # Its words as shown, whole, for the memory door (brain#177).
        :ok =
          Kumbukumbu.note_shown(
            turn.resident_id,
            Map.get(turn, :turn_ref),
            "bookmark/#{b.number}",
            Enum.join(Enum.reject([b.line, b.summary], &(&1 in [nil, ""])), "\n"),
            0
          )

        lines = Enum.map(messages, &"#{&1.role}: #{&1.content}")

        revisions =
          turn.resident_id
          |> Kumbukumbu.revisions_of("bookmark", b.number)
          |> Enum.map(&revision_line/1)

        Enum.join(["##{b.number} #{b.line}", b.summary || ""] ++ revisions ++ ["" | lines], "\n")

      other ->
        other
    end
  end

  # The counts the retrieval ledger holds (kumbukumbu#43), for the
  # resident to read before anything is tuned from them.
  def call("memory_use", args, turn) do
    opts = [kind: blank(args["kind"]), target: blank(args["target"])]
    rows = Kumbukumbu.retrieval({:resident, turn.resident_id}, opts)
    limit = integer(args["limit"]) || 30

    rows =
      case args["order"] do
        "returned" ->
          Enum.sort_by(rows, &{-&1.returned, -&1.used, &1.target})

        "unused" ->
          rows
          # A carried section is not a miss: it was never offered as a choice.
          |> Enum.filter(&(&1.used == 0 and &1.returned > 0))
          |> Enum.sort_by(&{-&1.returned, &1.target})

        _used ->
          Enum.sort_by(rows, &{-&1.used, -&1.returned, &1.target})
      end

    case Enum.take(rows, limit) do
      [] ->
        "Nothing is counted there yet."

      shown ->
        Enum.map_join(shown, "\n", &use_line/1) <>
          "\n#{length(shown)} of #{length(rows)} targets shown."
    end
  end

  def call("bookmark_list", args, turn) do
    with {:ok, from} <- day(args["from"], "from"),
         {:ok, to} <- day(args["to"], "to") do
      opts = [
        before: integer(args["before"]),
        pinned: args["pinned"] in [true, "true"],
        tag: args["tag"],
        text: args["text"],
        from: from,
        to: to,
        across_domains: args["across_domains"] in [true, "true"]
      ]

      %{rows: rows, further: further} =
        Kumbukumbu.bookmark_page(turn.resident_id, turn.session_key, opts)

      %{rows: first, further: beyond} =
        Kumbukumbu.bookmark_page(
          turn.resident_id,
          turn.session_key,
          Keyword.delete(opts, :before)
        )

      zone = Process.get(@zone_key, "Etc/UTC")

      # One read contract (brain#135, #138): her `from` is a day, so the
      # page is by `before`, the number the next page reads back from.
      page = %{
        tool: "bookmark_list",
        key: "before",
        from: opts[:before],
        next: if(further > 0, do: List.last(rows).number),
        total: length(first) + beyond,
        remain: further,
        unit: "bookmarks",
        call: list_call(args)
      }

      lines =
        if rows == [],
          do: "No bookmark matches.",
          else: Enum.map_join(rows, "\n", &Kumbukumbu.Index.line(&1, zone))

      Page.header(page) <> "\n" <> lines <> Page.cut(page)
    end
  end

  def call("bookmark_accept", args, turn) do
    case Kumbukumbu.proposals(turn.resident_id) |> Enum.find(&(&1.ref == args["ref"])) do
      nil ->
        "No open proposal has that ref."

      proposal ->
        Kumbukumbu.add_bookmark(
          turn.resident_id,
          %{
            session_key: proposal.session_key,
            anchor_ref: proposal.anchor_ref,
            line: args["line"],
            summary: args["summary"],
            turns_back: 1,
            proposal_ref: proposal.ref
          },
          turn.resident,
          rewrites: true
        )
        |> case do
          {:ok, %{number: number} = added} -> "Accepted as ##{number}." <> stored(added)
          other -> other
        end
    end
  end

  def call("bookmark_decline", args, turn),
    do: Kumbukumbu.decline_proposal(turn.resident_id, args["ref"], args["note"], turn.resident)

  def call("tag_list", _args, turn) do
    turn.resident_id
    |> Kumbukumbu.tags()
    |> Enum.map_join("\n", &"#{&1.slug} (#{&1.state})")
    |> case do
      "" -> "The tag set is empty; propose one."
      text -> text
    end
  end

  def call("tag_propose", args, turn),
    do: Kumbukumbu.propose_tag(turn.resident_id, args["slug"], args["note"], turn.resident)

  # Every taggable kind of the table (brain#150, kumbukumbu#127), each
  # refusal naming its check: the kind, the record's being there, and
  # the record's being hers.
  def call("tag_apply", args, turn) do
    kind = args["target_kind"]

    with {:ok, kind} <- taggable(kind),
         {:ok, id} <- tag_target(kind, args["target_id"], turn) do
      case Kumbukumbu.apply_tag(turn.resident_id, args["slug"], kind, id, turn.resident) do
        {:error, %{kind: :kumbukumbu_target_invalid}} -> no_such_record(kind, id)
        other -> other
      end
    else
      {:refused, text} -> not_done() <> text
    end
  end

  # The use the ranked index learns from (kumbukumbu#46): recorded as
  # `used` through `feedback`, which is what teaches the use rules.
  def call("memory_feedback", args, turn) do
    numbers = args["used"] |> List.wrap() |> Enum.flat_map(&feedback_number/1) |> Enum.uniq()

    # Only what this turn was shown (kumbukumbu#112): feedback labels what
    # the turn wrote, so a number it never saw is refused, by name.
    case unseen(turn, numbers) do
      [] ->
        feedback(numbers, turn)

      missing ->
        "#{not_done()}#{Enum.map_join(missing, ", ", &"##{&1}")} #{if length(missing) == 1, do: "was", else: "were"} not in front of you this turn (not in your pins, index, timeline or madeleine, and not opened). Give only the bookmarks this turn showed you; an empty list says none helped."
    end
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered("bookmark_add", _args, turn) do
    {n, turn} = mint(turn, "bookmark", highest(Kumbukumbu.bookmarks(turn.resident_id)))
    {"Bookmarked as ##{n}.", turn}
  end

  def answered("bookmark_accept", _args, turn) do
    {n, turn} = mint(turn, "bookmark", highest(Kumbukumbu.bookmarks(turn.resident_id)))
    {"Accepted as ##{n}.", turn}
  end

  def answered(_name, _args, turn), do: {text(:ok), turn}

  # The filters she gave, for the next page's call: the same list.
  defp list_call(args) do
    for key <- ~w(pinned tag text from to across_domains),
        args[key] not in [nil, "", false],
        do: {key, args[key]}
  end

  defp use_line(r) do
    carried = Map.get(r, :carried, 0)

    carried =
      if carried > 0, do: ", carried #{carried} (loaded every turn, never chosen)", else: ""

    "#{r.target}: considered #{r.considered}, returned #{r.returned}, used #{r.used}#{carried}" <>
      if(r.last_used_at,
        do: "; last used #{local_day(r.last_used_at)}",
        else: ""
      ) <>
      if(r.last_returned_at,
        do: "; last returned #{local_day(r.last_returned_at)}",
        else: ""
      )
  end

  defp unseen(turn, numbers) do
    case Kumbukumbu.shown_bookmarks(turn.resident_id, Map.get(turn, :turn_ref)) do
      nil -> []
      shown -> Enum.reject(numbers, &MapSet.member?(shown, &1))
    end
  end

  defp feedback(numbers, turn) do
    uses = Enum.map(numbers, &%{target: "bookmark/#{&1}", stage: "used", via: "feedback"})
    # An empty list still says the feedback came: a turn where nothing helped.
    uses =
      if uses == [],
        do: [%{target: "turn/#{turn.turn_ref}", stage: "used", via: "feedback"}],
        else: uses

    case Kumbukumbu.record_retrieval(
           turn.resident_id,
           turn.session_key,
           turn.turn_ref,
           uses,
           turn.resident
         ) do
      :ok when numbers == [] ->
        "Noted: none of them helped this turn."

      :ok ->
        relabel(turn)
        "Noted: #{Enum.map_join(numbers, ", ", &"##{&1}")} helped."

      other ->
        other
    end
  end

  # What the turn wrote takes what it used (kumbukumbu#112); a trial
  # wrote nothing.
  defp relabel(%{mode: :trial}), do: :ok

  defp relabel(turn) do
    day = Oneiroi.Sunna.today(turn.resident_id).day
    {:ok, _} = LabelPropagation.run_turn(turn.resident_id, day, turn.turn_ref)
    :ok
  end

  defp feedback_number(n) when is_integer(n) and n > 0, do: [n]

  defp feedback_number(n) when is_binary(n) do
    case Integer.parse(String.trim_leading(n, "#")) do
      {n, ""} when n > 0 -> [n]
      _ -> []
    end
  end

  defp feedback_number(_n), do: []

  defp taggable(kind) when is_binary(kind) do
    if kind in Kinds.taggable(),
      do: {:ok, kind},
      else: {:refused, "#{kind} is not a kind a tag reaches. #{taggable_kinds()}"}
  end

  defp taggable(_none), do: {:refused, "target_kind is missing. #{taggable_kinds()}"}

  defp taggable_kinds, do: "A tag reaches #{Enum.join(Kinds.taggable(), ", ")}."

  # Her id for the record, or her citation of it: a citation another
  # resident's slug opens, or a house's or a succession's, is not hers.
  # A conversation and a turn are named by key and ref alone, since a
  # session key may hold a colon of its own.
  defp tag_target(_kind, id, _turn) when not is_binary(id) or id == "",
    do: {:refused, "target_id is missing: name the record by its id or your citation of it."}

  defp tag_target(kind, id, _turn) when kind in ["conversation", "turn"], do: {:ok, id}

  defp tag_target(kind, id, turn) do
    id = String.trim(id)

    cond do
      String.starts_with?(id, ["house/", "succession/"]) ->
        {:refused,
         "#{id} is not yours: a house's or a succession's record carries no tag of yours. Tag your own records."}

      String.contains?(id, ":") ->
        cited(kind, id, own_slug(turn))

      true ->
        {:ok, id}
    end
  end

  defp cited(kind, citation, mine) do
    with {:ok, ^mine, rest} <- Ref.split(citation),
         {:ok, cited_kind, ref} <- Ref.parse_target(rest) do
      cond do
        kind == "document" and document_kind?(cited_kind) ->
          {:ok, Ref.document_path(cited_kind, ref)}

        cited_kind == kind ->
          {:ok, ref}

        true ->
          {:refused,
           "#{citation} cites a #{cited_kind}, not a #{kind}: give the target_kind it cites."}
      end
    else
      {:ok, other, _rest} ->
        {:refused,
         "#{citation} is not yours: it cites #{other}'s record, and a tag of yours goes on your own records alone."}

      _shape ->
        {:refused,
         "#{citation} is not a citation of yours: one is <your slug>:<kind>/<ref>, #{mine}:#{kind}/<ref>."}
    end
  end

  # A citation's kind that names no row is a document kind of the
  # library's registry (`<slug>:writing/<name>`), so it names a file.
  defp document_kind?(kind), do: kind not in Kinds.taggable() and kind not in Kinds.citable()

  defp no_such_record(kind, id) do
    not_done() <>
      "you have no #{kind} #{id}. A #{kind} is named #{written(kind)}; read the id off where it is listed."
  end

  defp written(kind) do
    case Kinds.row(kind) do
      %{id: :number} -> "by its number"
      %{id: :key} when kind == "conversation" -> "by its session key"
      %{id: :key} -> "by its key"
      %{id: :ref} -> "by its turn ref"
      %{id: :path} -> "by its path, as writing/<name>.md or scenes/<day>.md"
      %{id: :day_row} -> "by <day> or <day>/<n>"
      _other -> "by its id"
    end
  end

  defp spec(name, description, params, required, rules),
    do: Spec.new(name, description, params, required, rules)
end
