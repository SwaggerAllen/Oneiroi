defmodule Oneiroi.Sunna.Queue.ReviewHolds do
  @moduledoc """
  A review read for one named activity, and what holds each of its
  decisions (sunna/queue#3), and the viewer's reviews a task's card
  carries (sunna/queue#52): read from the activity, its task, its
  questions and its waivers, the evidence the decide route itself checks
  (`Oneiroi.Sunna.Queue.Task.Review`). The route stays the authority:
  every send is checked again there, and these words only say in advance
  what it would refuse. Each decision's hold is that check's
  (`Oneiroi.Sunna.Queue.Checks`, sunna/queue#22): a move the check
  accepts holds nothing, one it refuses holds with its first reason in
  the refusal's own words, and one the step's list leaves out holds with
  what the read says of it here.

  The revision a review is checked against is read above the queue, by
  the brain (`Oneiroi.Brain.Queue.Reviews`), which gives it to
  `controls/2`: a hold on an approval with no revision needs it.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Sunna.Queue.Checks
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Task.Acts
  alias Oneiroi.Sunna.Queue.Task.Guards
  alias Oneiroi.Sunna.Queue.Task.Review
  alias Oneiroi.Sunna.Rules

  @controls ~w(approve changes declined waive unwaive)a

  # The hold a refusal's site is named by on the screen (client#41).
  @kinds %{
    "sunna_questionable" => "marked",
    "sunna_queue_step_question_open" => "question_open",
    "sunna_queue_unwaive_moved_on" => "moved_on",
    "sunna_queue_unwaive_not_waived" => "not_waived",
    "sunna_queue_unwaive_none" => "not_waived",
    "sunna_queue_waive_gated" => "gated",
    "sunna_queue_waive_ahead_gated" => "gated",
    "sunna_queue_decide_slot" => "no_artifact",
    "sunna_queue_decide_not_a_pr" => "pr_required",
    "sunna_queue_waive_not_a_pr" => "pr_required",
    "sunna_queue_decide_return" => "no_return",
    "sunna_queue_decide_return_not_earlier" => "no_return",
    "sunna_queue_owed_work" => "owed_before",
    "sunna_queue_waive_decided" => "decided"
  }

  # A refusal whose kind, whatever its site, is one hold (owed folded work
  # is refused at several sites, sunna/queue#10).
  @kind_holds %{
    "sunna_queue_owed_work" => "owed_before",
    "sunna_queue_questionable_held" => "marked",
    "sunna_queue_waiver_moved_on" => "moved_on"
  }

  @doc """
  One review activity read for `me` (sunna/queue#3): `{:ok, read}`
  when `task`.`act` is a review assigned exactly to `me` and, with
  `key` given, its artifact without its pin is that document; else
  `{:none, hold}`, the hold saying why (not a review, not the caller's,
  no such activity, another artifact). Never another review instead.
  """
  @spec read(String.t(), pos_integer(), String.t(), String.t(), String.t() | nil) ::
          {:ok, map()} | {:none, map()}
  def read(household_id, task, act, me, key \\ nil) do
    with %{} = page <- Reads.task(household_id, task) || {:none, no_such(act)},
         %{} = a <- find(page, act) || {:none, no_such(act)},
         :ok <- review(a),
         :ok <- mine(a, me),
         :ok <- same_document(a, key) do
      {:ok, of(household_id, page, a, me)}
    else
      {:none, _hold} = none -> none
    end
  end

  @doc """
  The reviews of `me`'s a task's card carries (sunna/queue#52), each read
  as `read/5` reads it: on every open task, each review assigned
  exactly to her that is ready, active, pending behind a layer still to
  open or blocked, and each of hers waived or approved and waiting on its
  merge, in the task's layer order. A review decided has left her.
  """
  @spec entries(String.t(), String.t()) :: [map()]
  def entries(household_id, me) do
    household_id
    |> Reads.activities(%{who: me, type: "review"})
    |> Enum.filter(&(&1.assignee == me and carried?(&1)))
    |> Enum.map(& &1.task)
    |> Enum.uniq()
    |> Enum.flat_map(&task_entries(household_id, &1, me))
  end

  defp task_entries(household_id, n, me) do
    case Reads.task(household_id, n) do
      nil ->
        []

      page ->
        for a <- List.flatten(page.layers),
            a.type == "review" and a.assignee == me and carried?(a),
            do: of(household_id, page, a, me)
    end
  end

  defp carried?(a) do
    a.view in ~w(ready active waiting blocked) or a.awaiting_merge == true or
      (a.status == "done" and is_binary(a.waived_by))
  end

  @doc """
  What holds each decision move on a review `read/5` read, given the
  revision its decision is checked against (nil when there is none):
  `approve`, `changes`, `declined`, `waive` and `unwaive`, each nil
  when the caller may make it now, else its hold (`kind`, `words` and
  what it names). The state's own hold, the same for the card and the
  screen, is `state`.
  """
  @spec controls(map(), String.t() | nil) :: map()
  def controls(read, revision) do
    state = read.state_hold
    asked = questions_hold(read)

    own = %{
      approve: state || asked || slot_hold(read) || pr_hold(read),
      changes: state || asked || return_hold(read),
      declined: state || asked || return_hold(read),
      waive: waive_hold(read, asked),
      unwaive: unwaive_hold(read)
    }

    Map.new(@controls, fn m -> {m, checked(read, m, own[m], revision)} end)
    |> Map.put(:state, state)
  end

  # A move's hold from the one check (sunna/queue#22): what it refuses,
  # in its first reason's words; nothing when it accepts, save what only
  # the press knows, the revision an approval names; and, left out of
  # the list, what the read says of it here.
  defp checked(%{list: nil, act: a}, _m, _own, _revision),
    do: hold("no_actions", "no list of moves could be read for #{a.act_id}")

  defp checked(read, m, own, revision) do
    case Enum.find(read.list, &(&1.action == Atom.to_string(m))) do
      %{enabled: true} -> enabled_hold(read, m, own, revision)
      %{enabled: false, reasons: [r | _]} -> refused_hold(r, own)
      nil -> own || hold("not_here", "#{read.act.act_id} has no #{m} for you now")
    end
  end

  # Under her standing waiver a review still to open says it will be
  # waived when ready, whatever the check makes of a waiver now.
  defp enabled_hold(_read, :waive, %{kind: "waived_ahead"} = own, _revision), do: own
  defp enabled_hold(read, :approve, _own, revision), do: revision_hold(read, revision)
  defp enabled_hold(_read, _m, _own, _revision), do: nil

  defp refused_hold(%{site: site, words: words} = r, own) do
    kind =
      Map.get(@kinds, site) || Map.get(@kind_holds, r[:kind]) || (own && own.kind) || "refused"

    named = if own && own.kind == kind, do: Map.drop(own, [:kind, :words]), else: %{}
    Map.merge(named, %{kind: kind, words: words, site: site})
  end

  @doc "The decision moves a hold is read for, in the screen's order."
  @spec moves() :: [atom()]
  def moves, do: @controls

  @doc """
  What an approval of the review authorizes (sunna/queue#3, sunna#82,
  sunna#118): `gated`, each gated activity in the next layer with its
  artifact, destination and action; `merge`, its pull request's merge
  awaited; or `none`. With the words the screen says it in.
  """
  @spec authorizes(map()) :: map()
  def authorizes(%{gated: [_ | _] = gated, act: a}) do
    named = Enum.map_join(gated, " and ", &gated_words/1)
    %{kind: "gated", gated: gated, words: "Approving #{a.act_id} authorizes #{named}"}
  end

  def authorizes(%{merge_awaited: true, act: a}),
    do: %{
      kind: "merge",
      gated: [],
      words:
        "Approving #{a.act_id} waits for its pull request's merge#{into(a.destination)}; a later push lapses it, or blocks it at the merge"
    }

  def authorizes(%{act: a}),
    do: %{kind: "none", gated: [], words: "Approving #{a.act_id} authorizes no gated activity"}

  defp gated_words(g), do: "#{g.act} #{g.type}#{into(g.destination)}"

  defp into(nil), do: ""
  defp into(dest), do: " into #{dest}"

  # ---- the read ----

  defp of(household_id, page, a, me) do
    acts = List.flatten(page.layers)
    {s, task} = aggregate(page, acts)
    review = s.acts[a.act_id]

    %{
      task: page.task.number,
      act: a,
      artifact: a.artifact,
      slot: slot(a.artifact),
      # In members' names, as a refusal says it (`Checks.named/2`).
      state_hold: said_hold(state_hold(page, a, me), Checks.names(household_id)),
      questions: Guards.open_on(%{questions: questions(page)}, a.act_id),
      gated: gated(s, task, review),
      merge_awaited: Guards.merge_awaited?(s, task, review),
      earlier: earlier(page, a),
      page_layers: page.layers,
      # Where a refusal may go (sunna/queue#32), each earlier activity and
      # the throwback asked by the decide route's own check.
      returns: Enum.map(earlier(page, a), &%{act: &1, hold: return_check(s, task, review, &1)}),
      throwback_hold: a.throwback && return_check(s, task, review, a.throwback),
      standing: me in (page.waivers || []),
      # What later work has finished or been decided past it, by the
      # route's own rule: an unwaive is refused once anything has.
      moved_past: Acts.moved_past(s, task, review),
      # The step's moves as the one check reads them for her (sunna/queue#22).
      list: Checks.step(household_id, page, actor(me), a.act_id)
    }
  end

  defp said_hold(%{words: words} = hold, names), do: %{hold | words: Checks.said(words, names)}
  defp said_hold(hold, _names), do: hold

  defp actor("witness:" <> id), do: Actor.new(:witness, id)
  defp actor("resident:" <> id), do: Actor.new(:resident, id)

  # The task's activities and layers as the aggregate's guards read them.
  defp aggregate(page, acts) do
    s = %{
      acts:
        Map.new(acts, fn x ->
          {x.act_id,
           %{
             id: x.act_id,
             type: x.type,
             status: x.status,
             artifact: x.artifact,
             destination: x.destination,
             action: x.action,
             awaiting_merge: x.awaiting_merge,
             # Its plugin (sunna/queue#27), so the guards and the return
             # rule resolve it as the route does, never by its type alone;
             # and a nothing-to-do skip's words (sunna/queue#35).
             plugin: x.plugin,
             nothing_to_do: x.nothing_to_do,
             throwback: x.throwback
           }}
        end)
    }

    {s, %{layers: Enum.map(page.layers, fn l -> Enum.map(l, & &1.act_id) end)}}
  end

  defp gated(s, task, review) do
    for id <- Guards.authorized(s, task, review) do
      g = s.acts[id]
      %{act: id, type: g.type, artifact: g.artifact, destination: g.destination}
    end
  end

  defp questions(page),
    do:
      Map.new(page.questions || [], fn q ->
        {q.citation, %{asks: q.asks, status: q.status, n: q.n, citation: q.citation}}
      end)

  # The activities before the review's layer, where a refusal may go.
  defp earlier(page, a), do: for(l <- page.layers, x <- l, x.layer < a.layer, do: x.act_id)

  defp find(page, act), do: Enum.find(List.flatten(page.layers), &(&1.act_id == act))

  defp review(%{type: "review"}), do: :ok

  defp review(a),
    do: {:none, hold("not_a_review", "#{a.act_id} is no review, so it has no decision here")}

  defp mine(%{assignee: me}, me), do: :ok

  defp mine(a, _me),
    do:
      {:none,
       hold("not_yours", "#{a.act_id} is another reviewer's, so it has no decision of yours here")}

  defp same_document(_a, nil), do: :ok

  defp same_document(a, key) do
    if is_binary(a.artifact) and not slot?(a.artifact) and
         Household.doc_key(a.artifact) in keys(Household.doc_key(key)),
       do: :ok,
       else:
         {:none,
          hold(
            "artifact_mismatch",
            "#{a.act_id} reviews #{a.artifact || "nothing attached yet"}, not this document, so it has no decision here",
            artifact: a.artifact
          )}
  end

  # A resident's file is cited with or without its `.md`.
  defp keys(key), do: Enum.uniq([key, String.replace_suffix(key, ".md", "")])

  defp no_such(act), do: hold("no_such_activity", "there is no activity #{act}")

  # ---- the holds ----

  # What its state holds, every move but the waiver's own reading of it.
  defp state_hold(page, a, me), do: settled_hold(page, a, me) || open_hold(page, a)

  # A closed task's, or a review past its decision.
  defp settled_hold(page, a, me) do
    t = page.task

    cond do
      t.status != "open" ->
        hold("task_closed", "task ##{t.number} is #{t.status}")

      a.awaiting_merge == true ->
        hold("awaiting_merge", merge_words(a, me))

      is_binary(a.waived_by) ->
        hold("waived", waived_words(a, me))

      a.status == "done" ->
        outcome = outcome(page, a)
        hold("decided", "decided: #{outcome}", outcome: outcome)

      a.status == "skipped" ->
        hold("skipped", "skipped")

      true ->
        nil
    end
  end

  # An undecided review's: stopped, waiting on another task, or on its layer.
  defp open_hold(page, a) do
    cond do
      a.view in ~w(blocked failed) ->
        hold(a.view, "#{a.view}: #{reason_words(a.reason)}", reason: a.reason)

      # A task in triage is worked by no one until it is accepted: the
      # decision, the waiver and every other working move are refused
      # (sunna/queue#6).
      page.task.triage == "open" ->
        hold("in_triage", "task ##{page.task.number} is in triage: it must be accepted first")

      # A task marked questionable holds every decision and waiver until
      # its doubt is settled (sunna#230).
      is_map(page.task.mark) ->
        hold("marked", marked_words(page.task.mark))

      # A task waiting on another task offers none of its steps not yet
      # started (sunna#144).
      a.status == "pending" and (page.waits_on || []) != [] ->
        ns = Enum.map(page.waits_on, & &1.number)
        hold("task_waits", "task waits on #{Enum.map_join(ns, ", ", &"##{&1}")}", tasks: ns)

      a.view == "waiting" ->
        layer_hold(page, a)

      true ->
        nil
    end
  end

  defp marked_words(m),
    do: "Questionable — #{mark_field(m, :marker)} asked #{mark_field(m, :question)}"

  defp mark_field(m, k), do: Map.get(m, Atom.to_string(k)) || Map.get(m, k)

  defp reason_words(nil), do: "no reason given"
  defp reason_words(reason), do: reason

  defp layer_hold(page, a) do
    before =
      for l <- page.layers,
          x <- l,
          x.layer < a.layer,
          x.status not in ~w(done skipped) and x.awaiting_merge != true,
          do: x.act_id

    case before do
      [] ->
        hold("layer_to_open", "its layer is still to open", layer: a.layer)

      ids ->
        hold("layer_to_open", "waits on #{Enum.join(ids, ", ")}", layer: a.layer, waits_on: ids)
    end
  end

  defp merge_words(a, me) do
    head = if is_binary(a.waived_by), do: "Waived by #{who(a.waived_by, me)}", else: "Approved"

    if Rules.pr_citation?(a.artifact),
      do: "#{head} · waiting for #{a.artifact} to merge",
      else: "#{head}, but waiting on a merge it can't see: attach the PR"
  end

  defp waived_words(%{waived_from: nil} = a, me), do: "waived by #{who(a.waived_by, me)}"
  defp waived_words(a, me), do: "waived by #{who(a.waived_by, me)} under the standing waiver"

  defp who(by, by), do: "you"
  defp who(by, _me), do: by

  # The last decision recorded on it, its outcome.
  defp outcome(page, a) do
    page.history
    |> Enum.filter(&(&1.act_id == a.act_id and &1.what == "decided"))
    |> List.last()
    |> case do
      %{outcome: o} when is_binary(o) -> o
      _none -> "done"
    end
  end

  defp questions_hold(%{questions: []}), do: nil

  defp questions_hold(%{questions: open}),
    do: hold("question_open", "waits on #{Enum.join(open, ", ")}", questions: open)

  defp slot_hold(%{slot: nil}), do: nil

  defp slot_hold(%{slot: slot}),
    do: hold("no_artifact", "nothing attached yet (#{slot})", slot: slot)

  defp pr_hold(%{merge_awaited: true, artifact: art} = r) when is_binary(art) do
    if Rules.pr_citation?(art),
      do: nil,
      else:
        hold(
          "pr_required",
          "#{r.act.act_id} lets a pull request merge, and #{art} is not one: attach the PR first"
        )
  end

  defp pr_hold(_read), do: nil

  defp revision_hold(%{artifact: nil}, _revision), do: nil

  defp revision_hold(_read, nil),
    do: hold("no_revision", "no revision the platform can read")

  defp revision_hold(_read, _revision), do: nil

  # A refusal is held when no return it may name can succeed, in the
  # route's own words for the one the screen would name: the throwback,
  # else the nearest earlier activity that is no review (sunna/queue#32).
  defp return_hold(%{act: %{throwback: tb}} = r) when is_binary(tb),
    do: if(any_return?(r), do: nil, else: r.throwback_hold)

  defp return_hold(%{earlier: [], act: a}),
    do:
      hold(
        "no_return",
        "#{a.act_id} has no throwback and nothing comes before it, so a refusal has nowhere to return"
      )

  defp return_hold(r) do
    if any_return?(r),
      do: nil,
      else: Enum.find_value(r.returns, &(&1.act == default_return(r) && &1.hold))
  end

  defp any_return?(r),
    do:
      (is_binary(r.act.throwback) and r.throwback_hold == nil) or
        Enum.any?(r.returns, &(&1.hold == nil))

  @doc """
  Where a refusal of the review `read/5` read may go (sunna/queue#32):
  `targets`, each earlier activity with the route's hold on a return
  there (nil when it would be taken); and `initial`, the one the screen
  names first: the throwback when a return there is taken, else the
  nearest taken one that is no review, else the nearest taken; nil when
  none is.
  """
  @spec returns(map()) :: map()
  def returns(r) do
    ok = for t <- r.returns, t.hold == nil, do: t.act

    initial =
      cond do
        is_binary(r.act.throwback) and r.throwback_hold == nil -> r.act.throwback
        ok == [] -> nil
        true -> nearest(r, ok)
      end

    %{targets: r.returns, initial: initial}
  end

  defp default_return(%{act: %{throwback: tb}}) when is_binary(tb), do: tb
  defp default_return(r), do: nearest(r, r.earlier)

  defp nearest(r, ids) do
    types = for l <- r.page_layers, x <- l, into: %{}, do: {x.act_id, x.type}
    Enum.find(Enum.reverse(ids), &(types[&1] != "review")) || List.last(ids)
  end

  # The decide route's own check of a return to `target` (sunna/queue#32),
  # as a hold: nil when it would be taken, else its refusal's words.
  defp return_check(s, task, review, target) do
    case Review.return_check(s, task, review, target) do
      {:ok, _returned} -> nil
      {:error, error} -> return_refusal(error)
    end
  end

  defp return_refusal(%{site: :sunna_queue_decide_return_reopen_refused} = e),
    do: hold("return_refused", named(e))

  defp return_refusal(e), do: hold("no_return", named(e))

  defp named(%{details: details}), do: Keyword.get(details, :named)

  # A waiver (sunna#180, #184): never twice, never of a decided review,
  # never in front of a gated activity still to run; ahead while pending,
  # and under her standing waiver only Unwaive is offered.
  defp waive_hold(r, asked), do: waive_state_hold(r) || waive_run_hold(r, asked)

  defp waive_state_hold(%{act: a} = r) do
    cond do
      is_binary(a.waived_by) or a.awaiting_merge == true or a.status in ~w(done skipped) ->
        r.state_hold

      r.standing and a.view == "waiting" ->
        hold("waived_ahead", "will be waived when ready")

      r.state_hold && r.state_hold.kind in ~w(task_closed blocked failed in_triage marked) ->
        r.state_hold

      true ->
        nil
    end
  end

  defp waive_run_hold(%{act: a} = r, asked) do
    cond do
      r.gated != [] ->
        ids = Enum.map(r.gated, & &1.act)

        hold(
          "gated",
          "#{a.act_id} stands in front of #{Enum.join(ids, ", ")}, which runs only on its approval, so it cannot be waived",
          gated: ids
        )

      a.view == "waiting" ->
        nil

      asked != nil ->
        asked

      true ->
        pr_hold(r)
    end
  end

  # An unwaive (sunna#184) takes back her waiver of it, or her standing
  # waiver while it is still pending; a review she waived opens again only
  # while nothing after it has moved past it. A closed task answers no
  # review at all (`Oneiroi.Brain.Queue.Reviews`), so holds no control here.
  defp unwaive_hold(%{act: a} = r) do
    cond do
      not (is_binary(a.waived_by) or (r.standing and a.status == "pending")) ->
        hold("not_waived", "#{a.act_id} is not waived")

      is_binary(a.waived_by) and r.moved_past != [] ->
        moved = r.moved_past

        hold(
          "moved_on",
          "#{Enum.join(moved, ", ")} after #{a.act_id} #{Acts.finished_words(moved)}",
          moved: moved
        )

      true ->
        nil
    end
  end

  defp slot(art) when is_binary(art) do
    if slot?(art), do: String.replace_prefix(art, "slot:", ""), else: nil
  end

  defp slot(_none), do: nil

  defp slot?(art), do: String.starts_with?(art, "slot:")

  defp hold(kind, words, named \\ []), do: Map.new([kind: kind, words: words] ++ named)
end
