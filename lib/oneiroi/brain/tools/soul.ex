defmodule Oneiroi.Brain.Tools.Soul do
  @moduledoc """
  Her identity files: the soul's lines, her annotations, edits
  proposed to them, the wash's flags and the citations of a line
  (agathos-daimon).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec

  alias Oneiroi.Ethos
  alias Oneiroi.Seshat

  import Oneiroi.Brain.Toolkit

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "soul_annotate",
        "Annotate one line of your SOUL.md by its number (soul/<n>): the domains it is about, each a slug and whose life (the witness's by default), or none for the common room; and private, which keeps the line to you and your witness whatever any policy says, opened only by annotating it again. The line is never cut, its words never change, and you are always given it: a composition for an audience past you two names it in a note as not that audience's to hear, guidance you weigh, never a filter; disclosure_review asks the judge when you want a check. Unannotated, a line is the common room. note says why, in your words; every annotation is kept.",
        %{
          number: %{type: "integer", minimum: 1},
          domains: %{
            type: "array",
            items: %{
              type: "object",
              properties: %{
                domain: %{type: "string"},
                whose: %{type: "string", enum: ["witness", "mine"]}
              },
              required: ["domain"]
            }
          },
          private: %{type: "boolean"},
          note: %{type: "string"}
        },
        [:number],
        kind: :write,
        coerce: %{"domains" => :wrap}
      ),
      spec(
        "identity_file_retire",
        "Take one of your identity files (GOALS.md or LINKS.md) out of what you are given every turn, when what it held has a home elsewhere in your records, or put it back with restore: true. Yours alone, with a note for the record. The file stays as written, in your repository and its history, and soul_edit still edits it; only whether it opens every turn changes. SOUL.md and IDENTITY.md are always given.",
        %{
          file: %{type: "string", enum: ["GOALS.md", "LINKS.md"]},
          note: %{type: "string"},
          restore: %{type: "boolean"}
        },
        [:file, :note],
        kind: :write
      ),
      spec(
        "soul_edit",
        "Edit one of your identity files yourself. Rare, visible, deliberate, never from inside a turn that is busy with something else. SOUL.md changes one line at a time: op add (text; after a line's number, or at the end), reword (number, text) or retire (number), each line shown with its number as [soul/n]; a line is one paragraph of plain prose, and your changes are spaced, so one too soon after the last is refused and nothing is written. IDENTITY.md, GOALS.md and LINKS.md take content, the whole new file. cites: the seed numbers a new or reworded line grew from.",
        %{
          file: %{type: "string"},
          op: %{type: "string", enum: ["add", "reword", "retire"]},
          number: %{type: "integer", minimum: 1},
          text: %{type: "string"},
          content: %{type: "string"},
          cites: %{type: "array", items: %{type: "integer"}}
        },
        [:file],
        kind: :write,
        constraints: [
          %{when: {"file", ["SOUL.md"]}, all: ~w(op)},
          %{when: {"op", ~w(add)}, all: ~w(text)},
          %{when: {"op", ~w(reword)}, all: ~w(number text)},
          %{when: {"op", ~w(retire)}, all: ~w(number)},
          %{when: {"file", ["IDENTITY.md", "GOALS.md", "LINKS.md"]}, all: ~w(content)}
        ]
      ),
      spec(
        "wash_list",
        "The wash pass's open flags on your identity files (spec §6.13): each a judge's proposal that an entry is expired, a contradiction, tense or defensive, with its reason. Yours to decide; nobody clears them for you.",
        %{},
        [],
        kind: :read,
        switch: "wash"
      ),
      spec(
        "wash_resolve",
        "Decide a wash flag by its ref: keep the entry as it is, or edit (then make the edit yourself with soul_edit), with a note your witness can read.",
        %{
          ref: %{type: "string"},
          decision: %{type: "string", enum: ["keep", "edit"]},
          note: %{type: "string"}
        },
        [:ref, :decision, :note],
        kind: :write,
        switch: "wash"
      ),
      spec(
        "soul_edit_list",
        "Your witness's open proposals to edit your identity files, each with its note.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "soul_edit_accept",
        "Accept a proposed edit, with a note your witness reads first; cites: the seed numbers any new soul line grew from.",
        %{
          ref: %{type: "string"},
          note: %{type: "string"},
          cites: %{type: "array", items: %{type: "integer"}}
        },
        [:ref, :note],
        kind: :write
      ),
      spec(
        "soul_edit_decline",
        "Decline a proposed edit, with a note your witness reads first.",
        %{ref: %{type: "string"}, note: %{type: "string"}},
        [:ref, :note],
        kind: :write
      ),
      spec(
        "soul_cite",
        "This turn evidenced a line of your soul: the line cites the turn just now, by the number in its [soul/n] marker. Tags are citations: the moment is tagged by the line it evidences. Optionally, what this moment changed: stance, intention, resume.",
        %{
          number: %{type: "integer"},
          stance: %{type: "string"},
          intention: %{type: "string"},
          resume: %{type: "string"}
        },
        [:number],
        kind: :write,
        needs_turn: true
      )
    ]
  end

  # Her annotation of a soul line (agathos-daimon#55): guidance (kumbukumbu/domains#15).
  @doc "Runs one of its tools for the turn's resident."
  def call("soul_annotate", args, turn) do
    domains = soul_domains(args["domains"], turn.resident_id)

    # Her note's citations resolve for her, or the annotation is refused
    # (seshat#148).
    with {:ok, %{"note" => note}, rewrites} <-
           Seshat.check_citations(
             turn.resident,
             Map.take(args, ["note"]) |> Map.put_new("note", nil),
             ["note"]
           ),
         :ok <-
           AgathosDaimon.annotate_soul_line(
             turn.resident_id,
             integer(args["number"]),
             domains,
             args["private"] == true,
             note,
             turn.resident
           ) do
      # The annotation holds its citations as a record nobody edits
      # (seshat#145), bound at its writing.
      :ok =
        Seshat.record_citations(
          turn.resident_id,
          "soul",
          to_string(integer(args["number"])),
          note,
          Clock.now()
        )

      annotated_words(args) <> stored(rewrites)
    end
  end

  def call("identity_file_retire", args, turn) do
    file = to_string(args["file"])
    restore? = args["restore"] == true

    case Oneiroi.AgathosDaimon.retire_identity_file(
           turn.resident_id,
           file,
           not restore?,
           to_string(args["note"] || ""),
           turn.resident
         ) do
      :ok -> retired_text(file, restore?)
      other -> other
    end
  end

  # SOUL.md a line at a time, through the guard (agathos-daimon#61).
  def call("soul_edit", %{"file" => "SOUL.md"} = args, turn) do
    with {:ok, cites} <- seeds_cited(turn.resident_id, args["cites"]) do
      attrs = %{number: integer(args["number"]), text: args["text"], cites: cites}

      case AgathosDaimon.edit_soul_line(
             turn.resident_id,
             to_string(args["op"] || ""),
             attrs,
             turn.resident
           ) do
        {:ok, %{op: "add"}} -> "Added a line to SOUL.md."
        {:ok, %{op: "reword", number: n}} -> "Reworded soul/#{n}."
        {:ok, %{op: "retire", number: n}} -> "Retired soul/#{n}."
        other -> other
      end
    end
  end

  def call("soul_edit", args, turn) do
    with {:ok, cites} <- seeds_cited(turn.resident_id, args["cites"]) do
      Oneiroi.AgathosDaimon.write_file(
        turn.resident_id,
        to_string(args["file"]),
        to_string(args["content"]),
        %{cites: cites},
        turn.resident
      )
    end
  end

  def call("wash_list", _args, turn) do
    case Oneiroi.Eunomia.washes(turn.resident_id).open do
      [] ->
        "No wash flags are open."

      flags ->
        Enum.map_join(flags, "\n", fn f ->
          "[#{f.ref}] #{f.kind} in #{f.file}: #{f.reason}\n> #{f.entry}"
        end)
    end
  end

  def call("wash_resolve", args, turn),
    do:
      Oneiroi.Eunomia.resolve_wash_flag(
        turn.resident_id,
        to_string(args["ref"]),
        to_string(args["decision"]),
        args["note"],
        turn.resident
      )

  def call("soul_edit_list", _args, turn) do
    case Oneiroi.AgathosDaimon.edit_proposals(turn.resident_id) do
      [] ->
        "No proposals are open."

      rows ->
        Enum.map_join(rows, "\n\n", fn p ->
          "[#{p.ref}] #{p.file}, note: #{p.note}\n---\n#{p.content}"
        end)
    end
  end

  def call("soul_edit_accept", args, turn) do
    with {:ok, cites} <- seeds_cited(turn.resident_id, args["cites"]) do
      Oneiroi.AgathosDaimon.accept_edit(
        turn.resident_id,
        args["ref"],
        args["note"],
        cites,
        turn.resident
      )
    end
  end

  def call("soul_edit_decline", args, turn),
    do:
      Oneiroi.AgathosDaimon.decline_edit(
        turn.resident_id,
        args["ref"],
        args["note"],
        turn.resident
      )

  def call("soul_cite", args, turn),
    do:
      Ethos.cite_soul_line(
        turn.resident_id,
        integer(args["number"]) || 0,
        "turn",
        turn.turn_ref,
        turn.resident,
        movement(args)
      )

  # ---- a trial's writes (eunomia#10) ----
  #
  # Each answers in the words its `call/3` clause answers on success, so
  # the resident perceives a normal session; a number is what the
  # resident's own rows would mint next, after what this trial's answers
  # have minted already. Nothing is run. The tools whose success is `:ok`
  # answer "Done.", as `text/1` renders it.

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.Runtime.trial/3`)."
  def answered("identity_file_retire", args, turn),
    do: {retired_text(to_string(args["file"]), args["restore"] == true), turn}

  def answered("soul_annotate", args, turn), do: {annotated_words(args), turn}

  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp soul_domains(list, resident_id) do
    for d <- List.wrap(list),
        is_map(d),
        domain = tagged_domain(d["domain"]),
        is_binary(domain),
        do: %{
          "person" =>
            if(d["whose"] == "mine",
              do: "resident:" <> resident_id,
              else: witness_person(resident_id)
            ),
          "domain" => domain
        }
  end

  defp annotated_words(args) do
    domains =
      case for d <- List.wrap(args["domains"]),
               is_map(d),
               n = tagged_domain(d["domain"]),
               n != nil,
               do: n do
        [] -> "the common room"
        named -> Enum.join(named, ", ")
      end

    "Annotated soul/#{args["number"]}: #{domains}#{if args["private"] == true, do: ", private to you and your witness", else: ""}. Its words are unchanged."
  end

  defp retired_text(file, true), do: "#{file} is given every turn again, from your next turn."

  defp retired_text(file, false),
    do:
      "#{file} is out of what you are given every turn, from your next turn; it stays in your repository, and restore: true puts it back."

  defp seeds_cited(_resident_id, nil), do: {:ok, []}

  defp seeds_cited(resident_id, cites) when is_list(cites) do
    numbers = Enum.map(cites, &integer/1)
    known = MapSet.new(Oneiroi.Ethos.seeds(resident_id), & &1.number)

    case Enum.reject(numbers, &(is_integer(&1) and MapSet.member?(known, &1))) do
      [] -> {:ok, numbers}
      unknown -> "No seed numbered #{Enum.join(unknown, ", ")}; seed_list reads them."
    end
  end

  defp seeds_cited(_resident_id, _cites), do: "cites is a list of seed numbers."

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)
end
