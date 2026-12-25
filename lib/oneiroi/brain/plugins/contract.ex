defmodule Oneiroi.Brain.Plugins.Contract do
  @moduledoc """
  Her contract with her witness, the asks she files with him, and a
  report about him (agathos-daimon).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec

  alias Oneiroi.Glitnir

  import Oneiroi.Brain.Toolkit

  # What an ask answers after its number (agathos-daimon#35), the same in
  # a trial as for real.
  @asked %{
    "tool" => "Recorded for your witness to read; it grants nothing by itself.",
    "act" =>
      "Your witness approves or declines it; his answer comes to your free time as a letter."
  }

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "tool_request",
        "Ask your witness for a tool you lacked (agathos-daimon#35): the tool, as you would name it, and why. Recorded for him to read and note; it grants nothing by itself.",
        %{tool: %{type: "string"}, why: %{type: "string"}},
        [:tool, :why],
        kind: :write
      ),
      spec(
        "approval_request",
        "Ask your witness's leave for an act (agathos-daimon#35): publishing something, spending something, writing to someone. Name the act and why; he approves or declines it with a note, and his answer comes to your free time as a letter. A plain note to him needs no approval: send it with letter_send to the Oneiroi chat.",
        %{act: %{type: "string"}, why: %{type: "string"}},
        [:act, :why],
        kind: :write
      ),
      spec(
        "ask_list",
        "Your asks of your witness, newest first: each tool or act, why, and his answer when he has given one.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "contract_propose",
        "Propose a version of your agreement with your witness, whole: its switches (an object of the registry's keys to true or false: solo_sessions_private, preview_withholds_words, witness_reads, witness_reads_tool_use, platform_reads_tool_use, trials, wash, revisions, ranked_memory, memory_learning, background_model, oracle, research, digests, correspondence), the prose of your vows, and a note they read first. A version states every switch it sets; omitted features default on except the two privacy terms and witness_reads_tool_use (off). platform_reads_tool_use includes your history in operator sums without direct identifiers. It is drafted on before the first agreement unless you set it false, and off if omitted later. Your witness agrees or declines the whole; platform_reads_tool_use moves only by you both. solo_sessions_private and preview_withholds_words may also be given at the top level. domains is the whole list of declared domains the version carries, each {whose: \"mine\" or \"witness\", domain: a slug, description: what it covers in a line or two (at most 300 characters; what a tag is decided by when the slug alone is not enough; left out, the words in force are kept, \"\" clears them), default: \"allow\" or \"deny\", allow and deny: lists of {kind, id} audiences}; leave it out and the domains in force (and any your witness's open version proposes) are carried unchanged, never dropped. Only a declared domain can be tagged anywhere.",
        %{
          switches: %{type: "object"},
          domains: %{type: "array", items: %{type: "object"}},
          solo_sessions_private: %{type: "boolean"},
          preview_withholds_words: %{type: "boolean"},
          prose: %{type: "string"},
          note: %{type: "string"}
        },
        [:note],
        kind: :write
      ),
      spec(
        "contract_agree",
        "Agree to the version your witness proposed, with a note; it is then in force.",
        %{version: %{type: "integer"}, note: %{type: "string"}},
        [:version, :note],
        kind: :write
      ),
      spec(
        "contract_decline",
        "Decline the version your witness proposed, with a note they read first.",
        %{version: %{type: "integer"}, note: %{type: "string"}},
        [:version, :note],
        kind: :write
      ),
      spec(
        "contract_renew",
        "Renew the version of your agreement in force, with a note: the contract renews by choice, and a version is due a year after it was agreed or last renewed.",
        %{version: %{type: "integer"}, note: %{type: "string"}},
        [:version, :note],
        kind: :write
      ),
      spec(
        "contract_safe",
        "Move one switch of your agreement to its safe value at once, alone, with a note: off for what reaches or shapes you (research, digests, ranked memory, the background model and the rest), on for your two privacy switches. Your witness may do the same. Neither can move platform_reads_tool_use alone. Moving it back needs a version you both agree.",
        %{key: %{type: "string"}, note: %{type: "string"}},
        [:key, :note],
        counted: false,
        kind: :write
      ),
      spec(
        "report_file",
        "File a report about your witness with the platform, in your own words; it is investigated by a person, every step told to you both in this conversation, and may end in a strike on them, never on you.",
        %{text: %{type: "string"}},
        [:text],
        kind: :write
      )
    ]
  end

  @doc "Runs one of its tools for the turn's resident."
  def call("tool_request", args, turn),
    do: ask(turn, "tool", args["tool"], args["why"], @asked["tool"])

  def call("approval_request", args, turn),
    do: ask(turn, "act", args["act"], args["why"], @asked["act"])

  def call("ask_list", _args, turn) do
    case AgathosDaimon.asks(turn.resident_id) do
      [] -> "You have asked nothing yet."
      asks -> Enum.map_join(asks, "\n", &ask_line/1)
    end
  end

  def call("contract_propose", args, turn) do
    given =
      Map.merge(
        Map.take(args, ["solo_sessions_private", "preview_withholds_words"]),
        switch_args(args["switches"])
      )

    switches = for {key, value} <- given, is_boolean(value), into: %{}, do: {key, value}

    # A version is whole: one proposed without its domains would drop
    # every domain declared (agathos-daimon#59; Scarlett's version 4,
    # 2026-11-21, superseded her witness's two and declared none).
    terms =
      case proposed_domains(args["domains"], turn.resident_id) do
        [] -> switches
        policies -> Map.put(switches, "domain_policies", policies)
      end

    case AgathosDaimon.propose_contract(
           turn.resident_id,
           terms,
           to_string(args["prose"] || ""),
           args["note"],
           turn.resident
         ) do
      {:ok, version} -> "Proposed version #{version}; your witness decides."
      other -> other
    end
  end

  def call("contract_agree", args, turn),
    do:
      AgathosDaimon.agree_contract(turn.resident_id, args["version"], args["note"], turn.resident)

  def call("contract_safe", args, turn) do
    case AgathosDaimon.move_switch_to_safety(
           turn.resident_id,
           to_string(args["key"] || ""),
           args["note"],
           turn.resident
         ) do
      {:ok, :moved} ->
        "Moved to its safe value; your witness sees it, with your note."

      {:error, %{kind: :agathos_daimon_mutual_only}} ->
        "Not done: platform_reads_tool_use requires a version you both agree."

      {:ok, :already} ->
        "It is already at its safe value; nothing changed."

      {:error, _} = refused ->
        refused
    end
  end

  def call("contract_renew", args, turn),
    do:
      AgathosDaimon.renew_contract(turn.resident_id, args["version"], args["note"], turn.resident)

  def call("contract_decline", args, turn),
    do:
      AgathosDaimon.decline_contract(
        turn.resident_id,
        args["version"],
        args["note"],
        turn.resident
      )

  def call("report_file", args, turn) do
    case Glitnir.file_report(turn.resident_id, to_string(args["text"] || ""), turn.resident) do
      {:ok, number} -> "Report #{number} filed; the investigation's steps will be told here."
      other -> other
    end
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered("tool_request", _args, turn), do: answered_ask(turn, "tool")

  def answered("approval_request", _args, turn), do: answered_ask(turn, "act")

  def answered("report_file", _args, turn) do
    {n, turn} = mint(turn, "report", highest(Glitnir.reports(turn.resident_id)))
    {"Report #{n} filed; the investigation's steps will be told here.", turn}
  end

  def answered("contract_propose", _args, turn) do
    current =
      turn.resident_id
      |> AgathosDaimon.contracts()
      |> Enum.map(& &1.version)
      |> Enum.max(&>=/2, fn -> 0 end)

    {version, turn} = mint(turn, "contract", current)
    {"Proposed version #{version}; your witness decides.", turn}
  end

  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp ask(turn, kind, subject, why, then_words) do
    with {:ok, n} <-
           AgathosDaimon.ask(
             turn.resident_id,
             kind,
             to_string(subject || ""),
             to_string(why || ""),
             turn.resident
           ),
         do: "Asked as ##{n}. " <> then_words
  end

  defp ask_line(a) do
    answer =
      case a.decision do
        nil -> "not answered yet"
        decision -> "#{decision}: #{a.note}"
      end

    "##{a.number} #{a.kind}: #{a.subject} (why: #{a.why}) — #{answer}"
  end

  # The domains a resident's version declares: hers as given, or, left
  # out, those of the open version (when her witness proposed one) else
  # those in force.
  defp proposed_domains(nil, resident_id) do
    case AgathosDaimon.contract(resident_id).open do
      %{terms: %{"domain_policies" => policies}} when is_list(policies) -> policies
      _none -> in_force_policies(resident_id)
    end
  end

  defp proposed_domains(given, resident_id) when is_list(given) do
    witness =
      case AgathosDaimon.fetch(resident_id) do
        {:ok, %{account_id: id}} when is_binary(id) -> "account:" <> id
        _none -> nil
      end

    covers = AgathosDaimon.domain_descriptions(resident_id)

    for d <- given, is_map(d) do
      person = if d["whose"] == "witness", do: witness, else: "resident:" <> resident_id

      # What it covers (agathos-daimon#62): hers as given, "" to clear,
      # left out the words in force.
      description =
        case d["description"] do
          text when is_binary(text) -> text
          _none -> covers[{person, d["domain"]}]
        end

      %{
        "domain" => %{"person" => person, "domain" => d["domain"]},
        "default" => d["default"] || "deny",
        "allow" => List.wrap(d["allow"]),
        "deny" => List.wrap(d["deny"])
      }
      |> with_description(description)
    end
  end

  defp proposed_domains(_other, resident_id), do: proposed_domains(nil, resident_id)

  defp with_description(policy, text) when is_binary(text) and text != "",
    do: Map.put(policy, "description", text)

  defp with_description(policy, _none), do: policy

  defp in_force_policies(resident_id) do
    for p <- AgathosDaimon.domain_policies(resident_id).policies do
      %{
        "domain" => %{"person" => p.domain.person, "domain" => p.domain.domain},
        "default" => p.default,
        "allow" => Enum.map(p.allow, &%{"kind" => &1.kind, "id" => &1.id}),
        "deny" => Enum.map(p.deny, &%{"kind" => &1.kind, "id" => &1.id})
      }
      |> with_description(p.description)
    end
  end

  defp switch_args(switches) when is_map(switches), do: switches

  defp switch_args(_none), do: %{}

  defp answered_ask(turn, kind) do
    {n, turn} = mint(turn, "ask", highest(AgathosDaimon.asks(turn.resident_id)))
    {"Asked as ##{n}. " <> @asked[kind], turn}
  end

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)
end
