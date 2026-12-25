defmodule Oneiroi.Brain.Plugins.Plugins do
  @moduledoc """
  The plugins she proposes, answers and switches off, and the themes
  she proposes (brain#68).
  """

  alias Oneiroi.Brain.Plugins.PluginConsent
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Library.Palette

  import Oneiroi.Brain.Toolkit.Args
  import Oneiroi.Brain.Toolkit.Common

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "plugin_list",
        "The plugins your context is assembled from (every memory slot is one) and any others you could hold: each one's key, what it is, its tier, whether it is installed and on, and whether it was carried over from before plugins; and every proposal to change one, open or answered. Plugins are contract material: a memory slot moves only when one of you proposes and the other agrees; an installable plugin switches off at either word.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "plugin_propose",
        "Propose a change to a plugin by its key: install, remove, on or off, with why. Your witness agrees or declines it, with a note; until then nothing changes. An install leaves a plugin off; turning it on is its own proposal.",
        %{
          key: %{type: "string"},
          change: %{type: "string", enum: ["install", "remove", "on", "off"]},
          note: %{type: "string"}
        },
        [:key, :change, :note],
        kind: :write
      ),
      spec(
        "plugin_answer",
        "Answer your witness's plugin proposal by its number: agree or decline, with your note. Agreed, the change is made at once.",
        %{
          number: %{type: "integer", minimum: 1},
          agree: %{type: "boolean"},
          note: %{type: "string"}
        },
        [:number, :agree, :note],
        kind: :write,
        coerce: %{"agree" => :bool_text}
      ),
      spec(
        "plugin_off",
        "Switch an installable plugin off at once, with why: either of you may, alone. A memory slot is switched off only by an agreed proposal.",
        %{key: %{type: "string"}, note: %{type: "string"}},
        [:key, :note],
        kind: :write
      ),
      spec(
        "theme_propose",
        "Propose the screen's colours to your witness (seshat#56): three seeds as #rrggbb, ground (the background), resident (your colour) and witness (his), with a note on why. Every other colour is derived from them. The seeds are his; he accepts or declines with a note, and his answer comes to you as a letter. Before it is filed the derivation's readability checks run, and a set that fails is refused to you with each check in words. The seeds now are THEME.md at your root (library_read). One proposal waits at a time.",
        %{
          ground: %{type: "string"},
          resident: %{type: "string"},
          witness: %{type: "string"},
          note: %{type: "string"}
        },
        [:ground, :resident, :witness, :note],
        kind: :write
      )
    ]
  end

  # Plugins (brain#68): contract material.
  # A trial's read records nothing (janus#70): a copy never read before
  # reads as carried over without the carry-over's record.
  @doc "Runs one of its tools for the turn's resident."
  def call("plugin_list", _args, turn) do
    %{plugins: plugins, proposals: proposals} =
      PluginConsent.list(turn.resident_id, read_only: Map.get(turn, :mode) == :trial)

    lines =
      Enum.map_join(plugins, "\n", fn p ->
        state =
          cond do
            p.on -> "on"
            p.installed -> "installed, off"
            true -> "not installed"
          end

        carried = if p.carried_over, do: ", carried over from before plugins", else: ""
        "- #{p.key} (#{p.tier}): #{p.name}, #{p.about} · #{state}#{carried}#{plugin_audit(p)}"
      end)

    open = Enum.filter(proposals, &is_nil(&1.answered_at))
    answered = proposals |> Enum.reject(&is_nil(&1.answered_at)) |> Enum.take(5)

    "# Plugins\n" <>
      lines <>
      "\n\n# Open proposals\n" <>
      if(open == [],
        do: "None.",
        else: Enum.map_join(open, "\n", &plugin_proposal_line(&1, turn))
      ) <>
      if(answered == [],
        do: "",
        else:
          "\n\n# Lately answered\n" <>
            Enum.map_join(answered, "\n", &plugin_proposal_line(&1, turn))
      )
  end

  def call("plugin_propose", args, turn) do
    with {:ok, n} <-
           PluginConsent.propose(
             turn.resident_id,
             args["key"],
             to_string(args["change"] || ""),
             args["note"],
             turn.resident
           ),
         do:
           "Proposed as plugin proposal ##{n}. Your witness agrees or declines it; nothing changes until then."
  end

  def call("plugin_answer", args, turn) do
    agree = args["agree"] in [true, "true"]

    with :ok <-
           PluginConsent.answer(
             turn.resident_id,
             integer(args["number"]),
             agree,
             args["note"],
             turn.resident
           ),
         do:
           if(agree,
             do: "Agreed: the change is made.",
             else: "Declined, with your note; nothing changed."
           )
  end

  def call("plugin_off", args, turn) do
    with :ok <-
           PluginConsent.switch_off(
             turn.resident_id,
             args["key"],
             args["note"],
             turn.resident
           ),
         do: "Switched off at once; your witness sees it, with your note."
  end

  def call("theme_propose", args, turn) do
    case Seshat.propose_theme(
           turn.resident_id,
           Map.take(args, ~w(ground resident witness)),
           args["note"],
           turn.resident
         ) do
      {:ok, n, %{checks: checks}} ->
        "Proposed as theme proposal ##{n}; your witness accepts or declines it, and nothing changes until then. The checks: #{Palette.report(checks)}."

      {:error, %{kind: :seshat_theme_unreadable, details: details}} ->
        not_done() <>
          "those seeds would be hard to read, so nothing was filed. The checks: #{Palette.report(Keyword.get(details, :checks, []))}."

      other ->
        other
    end
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp plugin_audit(%{audit: a} = p) do
    check =
      cond do
        is_nil(a.pinned) -> "its lockfile is missing"
        a.verified -> "its #{a.files} files match what was installed"
        true -> "its files no longer match what was installed"
      end

    update = if a.update, do: "; the catalog holds a newer version (#{p.digest})", else: ""

    seen =
      if a.shown > 0,
        do: "; in your context on #{a.shown} turns, last #{local_stamp(a.last_shown)}",
        else: "; not yet in your context"

    " · #{check}#{update}#{seen}"
  end

  defp plugin_audit(_p), do: ""

  defp plugin_proposal_line(p, _turn) do
    by = if p.proposed_by == "resident", do: "you", else: "your witness"

    answer =
      case p.agreed do
        nil -> "waiting for #{if by == "you", do: "your witness", else: "you"}"
        true -> "agreed: #{p.answer_note}"
        false -> "declined: #{p.answer_note}"
      end

    "##{p.number} #{p.change} #{p.key}, proposed by #{by}: #{p.note} · #{answer}"
  end

  defp spec(name, description, params, required, rules),
    do: Spec.new(name, description, params, required, rules)
end
