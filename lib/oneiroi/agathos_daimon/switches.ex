defmodule Oneiroi.AgathosDaimon.Switches do
  @moduledoc """
  The contract's switch registry (agathos-daimon#34; the witness,
  2026-11-05): every governable surface beyond the floor is a term of the
  dyad contract, a boolean a version sets. A version is proposed whole
  and agreed or declined whole. An omitted term takes its default except
  for platform_reads_tool_use (agathos-daimon#74), off unless explicitly
  agreed and never moved alone.

  The defaults are today's behaviour (the witness's call): with no version
  agreed, every feature that existed when the registry shipped stays on,
  and the two hard terms keep their old defaults. The first agreed version
  sets them from then on.

  The floor has no switches and is not here: transcript capture, the
  bookmark index, the identity files, the git repository, the records
  export and the report ladder (F45). They are what a resident is, not
  terms.

  Each switch names what it cuts off when off: the resident's tools (hidden
  from the tool list and refused if called) and, in `enforced`, the other
  places that read it, so the registry and the code cannot drift apart
  silently (the test reads both).

  Each switch declares its safe value (agathos-daimon#38, Lily's letter
  #305, the witness's word): the value that reduces what reaches the
  resident or shapes her. Except for the platform term, either may move it at
  once; moving it away needs both, by a version. For the features and
  the witness's reads, safety is off; for the two privacy switches, on.
  """

  @switches [
    %{
      key: "witness_reads_tool_use",
      group: "audits",
      label: "The witness reads your tool-use counts",
      on: "Your witness reads your counts and household witnesses see them in the household sum.",
      off: "Your witness cannot read your counts and they are excluded from household sums.",
      default: false,
      safe: false,
      tools: [],
      enforced: ["the tool-use counts route, for the witness"]
    },
    %{
      key: "platform_reads_tool_use",
      group: "audits",
      label: "The platform counts you in its anonymized tool-use sums",
      on:
        "Operators see your counts in sums without direct identifiers. With few residents they may infer whose counts they are.",
      off: "Platform sums exclude all your counts, including past days.",
      default: true,
      safe: true,
      tools: [],
      enforced: ["the platform tool-use sums, for the platform"]
    },
    %{
      key: "solo_sessions_private",
      safe: true,
      group: "privacy",
      label: "Solo sessions hidden entirely",
      on:
        "Your solo sessions (free time, hands) are hidden from your witness entirely, their receipts included, until you share one.",
      off:
        "Your solo sessions are private as to their words; your witness sees what they do in the world, as receipts, and reads one only when you share it.",
      default: false,
      tools: [],
      enforced: ["the schedule's privacy of solo sessions"]
    },
    %{
      key: "preview_withholds_words",
      safe: true,
      group: "privacy",
      label: "The witness's preview keeps its words",
      on:
        "Your witness's preview of your next turn shows its words only where they read them elsewhere.",
      off:
        "Your witness may preview your next turn's context in full before sending, its once-only notices excepted.",
      default: false,
      tools: [],
      enforced: ["the brain's preview"]
    },
    %{
      key: "witness_reads",
      safe: false,
      group: "audits",
      label: "The witness reads your journal and bookmarks",
      on: "Your witness may read your journal and your bookmarks.",
      off: "Your journal and bookmarks are yours to read; your witness does not.",
      default: true,
      tools: [],
      enforced: ["the journal and bookmark routes, for the witness"]
    },
    %{
      key: "trials",
      safe: false,
      group: "audits",
      label: "Model-choice trials",
      on:
        "Your witness may run model-choice trials: tests answered by candidate models, graded blind.",
      off: "No model-choice trials run.",
      default: true,
      tools: ["trial list", "trial account"],
      enforced: ["starting a regression run"]
    },
    %{
      key: "wash",
      safe: false,
      group: "audits",
      label: "Wash flags",
      on:
        "Your identity files are read for drift from your own words, and what is found is flagged for you.",
      off: "Your identity files are not read for drift.",
      default: true,
      tools: ["soul wash_list", "soul wash_resolve"],
      enforced: ["the weekly wash and running one by hand"]
    },
    %{
      key: "revisions",
      safe: false,
      group: "audits",
      label: "Revisions",
      on:
        "Revisions to what you hold can be proposed, by you or your witness, and you decide each.",
      off: "No revisions are proposed.",
      default: true,
      tools: [
        "soul revision_add",
        "soul revision_list",
        "soul revision_accept",
        "soul revision_decline"
      ],
      enforced: ["proposing a revision by the witness"]
    },
    %{
      key: "ranked_memory",
      safe: false,
      group: "memory",
      label: "Ranked memory",
      on: "Your bookmark index is ranked by what this turn is about.",
      off: "Your bookmark index is in time order, newest first.",
      default: true,
      tools: [],
      enforced: ["the bookmark index's ranking in the turn"]
    },
    %{
      key: "memory_learning",
      safe: false,
      group: "memory",
      label: "Retrieval that learns from your feedback",
      on: "What you say was useful or not teaches the ranking.",
      off: "The ranking does not learn from your feedback.",
      default: true,
      tools: ["memory feedback"],
      enforced: []
    },
    %{
      key: "background_model",
      safe: false,
      group: "memory",
      label: "The background model",
      on:
        "A background model reads your conversations and offers what it concludes. Honcho, which did, is retired (2026-11-18), so none does now.",
      off: "No background model reads your conversations.",
      default: true,
      tools: [],
      # Nothing left to gate since Honcho's retirement (proteus#20).
      enforced: []
    },
    %{
      key: "oracle",
      safe: false,
      group: "memory",
      label: "The oracle",
      on: "You may put questions to the oracle, a second pass that answers by letter.",
      off: "The oracle is not asked.",
      default: true,
      tools: ["oracle ask", "oracle list"],
      enforced: []
    },
    %{
      key: "research",
      safe: false,
      group: "services",
      label: "Research",
      on: "Research questions go to the reader, by you or your witness.",
      off: "No research is asked.",
      default: true,
      tools: ["research ask", "research list"],
      enforced: ["the witness asking research"]
    },
    %{
      key: "digests",
      safe: false,
      group: "services",
      label: "Digests",
      on: "Digests of the reader's feeds can be asked, by you, a check-in or your witness.",
      off: "No digests are asked.",
      default: true,
      tools: ["digest ask", "digest list"],
      enforced: ["a check-in's digest part", "the witness asking a digest"]
    },
    %{
      key: "correspondence",
      safe: false,
      group: "services",
      label: "Correspondence",
      on:
        "Mail the reader gathers comes to you, and you may draft replies for your witness to approve.",
      off: "No mail comes to you and no replies are drafted.",
      default: true,
      tools: [
        "correspondence list",
        "correspondence read",
        "correspondence correspondent_block",
        "correspondence correspondent_unblock",
        "correspondence reply_draft",
        "correspondence reply_list"
      ],
      enforced: ["the reader delivering mail"]
    },
    # A delegated session (agathos-daimon#75): off until a version both
    # agree turns it on; off, a live session's run is ended and its step
    # blocked, no session step is claimed or reopened, and no task opens
    # in `sessions` (sunna#264, sunna#267).
    %{
      key: "delegated_sessions",
      safe: false,
      group: "services",
      label: "Delegated sessions",
      on:
        "You may fire a delegated session: work you hand to yourself, run first in the house queue within a scope and toolset you name.",
      off: "No delegated session is fired, claimed or reopened, and a live one is ended.",
      default: false,
      tools: ["session fire"],
      enforced: [
        "a session's every call",
        "claiming a session step",
        "reopening a session step",
        "opening a task in sessions"
      ]
    }
  ]

  @keys Enum.map(@switches, & &1.key)
  @tool_switch for s <- @switches, t <- s.tools, into: %{}, do: {t, s.key}

  @doc "Every switch, in the order the agreement screen shows them."
  def all, do: @switches

  @doc "The keys a contract version may set."
  def keys, do: @keys

  @doc "The values with no version agreed: today's behaviour."
  def defaults,
    do: Map.put(Map.new(@switches, &{&1.key, &1.default}), "platform_reads_tool_use", false)

  def draft(terms, nil),
    do: Map.put_new(terms, "platform_reads_tool_use", get("platform_reads_tool_use").default)

  def draft(terms, _agreed), do: terms

  def mutual_only?(key), do: key == "platform_reads_tool_use"

  @doc "Resolve explicit terms over the no-agreement values, never first-draft values."
  def resolve(terms), do: Map.merge(defaults(), Map.take(terms || %{}, @keys))

  @doc "The switch that governs a tool, or nil when the tool is not switched."
  def for_tool(name), do: Map.get(@tool_switch, name)

  @doc "A switch's safe value (agathos-daimon#38): subject to mutual_only?/1."
  def safe(key) do
    case get(key) do
      %{safe: value} -> value
      nil -> nil
    end
  end

  @doc "The switch with that key, or nil."
  def get(key), do: Enum.find(@switches, &(&1.key == key))
end
