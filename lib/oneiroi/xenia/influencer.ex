defmodule Oneiroi.Xenia.Influencer do
  @moduledoc """
  The `influencer` activity plugin's callbacks and workflow (xenia#26 to
  #31, brain/bookmarks#3): the manifests are the queue's
  (`Oneiroi.Sunna.Rules.Plugins.Influencer`), which name this module as
  their `impl`, an atom, so the rules name nothing above them.

  - `preconditions/1`: his two attestations and a verified follow list;
  - `opening/1`: the pass finds its own day by drawing (xenia#30); the
    review and the delivery bind themselves to the pass their task's
    state file names, the delivery finishing at once when its set has
    already settled;
  - `nothing_to_do/1`: a review or delivery whose state file names no
    pass, or whose pass staged nothing;
  - `settle/1`: the platform's settlement before any drop (xenia#31);
  - `reads/2`: the guidance's variables (brain/bookmarks#3);
  - `finish_note/1` and `review_check/2`, two callbacks this plugin adds: the
    pass's finish words (recording its step done) and the refusal of a
    hand approval of the queue review while anything is undecided.

  Every ledger call is made as the task's bound resident (`ctx.resident_id`),
  never whoever holds the step.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Xenia.Error
  alias Oneiroi.Xenia.Events
  alias Oneiroi.Xenia.Influencer.Wake
  alias Oneiroi.Xenia.Presence

  @root_state "work/influencer/state.md"

  @doc "The task's own state file (xenia#30)."
  @spec task_state_file(pos_integer()) :: String.t()
  def task_state_file(task), do: "work/influencer/task-#{task}/state.md"

  @doc "Her standing notes' file (xenia#30)."
  @spec root_state_file() :: String.t()
  def root_state_file, do: @root_state

  # ---- preconditions (xenia#26, sunna/queue#34) ----

  @doc """
  What enabling influencer requires, for the household's residents: met
  when one resident's witness has attested both and her follow list has
  verified. Each requirement is named with whether it is met.
  """
  @spec preconditions(String.t()) :: [map()]
  def preconditions(household_id) do
    residents =
      for %{kind: kind, id: id} <- Oneiroi.Sunna.queue_members(household_id),
          to_string(kind) == "resident",
          do: id

    case Enum.map(residents, &preconditions_for/1) do
      [] -> preconditions_for(nil)
      lists -> Enum.find(lists, hd(lists), &Enum.all?(&1, fn p -> p.met end))
    end
  end

  @doc "What enabling influencer requires for one resident (the one the enable act names)."
  @spec preconditions_for(String.t() | nil) :: [map()]
  def preconditions_for(resident_id) do
    p = if resident_id, do: Presence.settings(resident_id), else: %{}

    [
      %{
        key: "subscription",
        words:
          "his Substack handle is subscribed to the community list influencer reads, attested by him",
        met: not is_nil(p[:subscription_attested_at])
      },
      %{
        key: "mask",
        words: "the mask is filled in, attested by him",
        met: not is_nil(p[:mask_attested_at])
      },
      %{
        key: "follows",
        words: "a verified fetch of the follow list has succeeded",
        met: not is_nil(p[:follows_at])
      }
    ]
  end

  @doc """
  Whether influencer may be enabled for her (xenia#26): `:ok`, or
  refused naming every requirement still missing.
  """
  @spec ready(String.t()) :: :ok | {:error, Error.t()}
  def ready(resident_id) do
    case Enum.reject(preconditions_for(resident_id), & &1.met) do
      [] ->
        :ok

      missing ->
        {:error,
         Error.new(:xenia_presence_unmet, :xenia_presence_enable_unmet,
           missing: Enum.map_join(missing, "; ", & &1.words)
         )}
    end
  end

  # ---- the opening (xenia#30, sunna/work#10) ----

  @doc "The opening of a step of an influencer task, by its key."
  @spec opening(map()) :: {:ok, map()} | {:finish, String.t()} | {:error, String.t()}
  def opening(%{act: act} = ctx) do
    case key(act) do
      "influencer.pass" ->
        open_pass(ctx)

      "influencer.review" ->
        open_review(ctx)

      "influencer.deliver" ->
        open_delivery(ctx)

      other ->
        {:error,
         error_words(Error.new(:xenia_influencer_unknown, :xenia_influencer_no_step, key: other))}
    end
  end

  defp open_pass(ctx) do
    resident = ctx.resident_id
    task = ctx.task.number
    own = Presence.pass_of_task(resident, task)
    enabled = Presence.settings(resident).enabled

    cond do
      own && not enabled ->
        {:finish, "Presence is off: " <> staged_words(finished(resident, own, task))}

      own ->
        {:ok, recorded(own)}

      not enabled ->
        {:finish, "Presence is off: no pass drawn, and no turn."}

      true ->
        draw(ctx, resident, task)
    end
  end

  defp draw(ctx, resident, task) do
    day = local_day(resident)

    case Presence.pass_on(resident, day) do
      %{number: n, task: other} ->
        {:finish,
         "Pass #{n} was drawn today (#{day}) for #{task_words(other)}: this task draws none, and nothing is drawn or sent twice."}

      nil ->
        drawn(
          resident,
          day,
          task,
          Presence.draw(resident, day, binding(ctx, task), Actor.platform())
        )
    end
  end

  defp binding(ctx, task), do: %{task: task, household: ctx.household_id}

  defp drawn(_resident, _day, _task, {:ok, %{pass: pass}}), do: {:ok, recorded(pass)}
  defp drawn(_resident, _day, _task, {:error, e}), do: {:error, error_words(e)}

  # Nothing to read: no eligible account (no draw recorded), or a draw
  # whose sample held nothing new (recorded, its step done).
  defp drawn(resident, day, task, :empty) do
    case Presence.pass_of_task(resident, task) do
      nil ->
        {:finish, "No eligible account to read today (#{day}): no pass drawn."}

      pass ->
        _ = finished(resident, pass, task)
        {:finish, "Pass #{pass.number} (#{day}) held nothing new to read: it staged nothing."}
    end
  end

  defp task_words(nil), do: "the night chain, before influencer was a plugin"
  defp task_words(task), do: "task ##{task}"

  defp recorded(pass), do: %{day: pass.day, pass: pass.number}

  # The day is the bound resident's local day at the moment it draws;
  # nobody gives it (xenia#30).
  defp local_day(resident_id) do
    zone = AgathosDaimon.local_zone(resident_id)
    Clock.now() |> DateTime.shift_zone!(zone) |> DateTime.to_date() |> Date.to_iso8601()
  end

  defp open_review(ctx) do
    with {:ok, pass} <- own_pass(ctx),
         {:ok, _} <- bind(ctx, pass, "review", true) do
      # Everything was decided before the review opened: it closes on the
      # day's record at once.
      if Presence.pass(ctx.resident_id, pass.number).closed_at,
        do: approve_review(ctx.resident_id, pass.number)

      {:ok, %{}}
    end
  end

  defp open_delivery(ctx) do
    with {:ok, pass} <- own_pass(ctx),
         {:ok, _} <- bind(ctx, pass, "deliver", gated?(ctx)) do
      case delivery(ctx.resident_id, pass.number) do
        {:done, note} -> {:finish, note}
        :open -> {:ok, %{}}
      end
    end
  end

  # The delivery waits for the day's decisions while its task's
  # influencer.review stands (xenia#29); none, or a dropped one, and it
  # takes each interaction as he approves it. The queue's context names
  # the task's activities when it has them; otherwise the ledger's record
  # of a review bound to the pass says it.
  defp gated?(%{task: %{acts: acts}}) when is_list(acts),
    do:
      Enum.any?(acts, fn a ->
        key(a) == "influencer.review" and
          to_string(Map.get(a, :status) || Map.get(a, "status")) not in ~w(dropped skipped)
      end)

  defp gated?(%{household_id: h, task: %{number: n}} = ctx) when is_binary(h) do
    case Oneiroi.Sunna.queue_task(h, n) do
      %{layers: layers} ->
        gated?(%{
          ctx
          | task: Map.put(ctx.task, :acts, Enum.map(List.flatten(layers), &queue_act/1))
        })

      _none ->
        ledger_gated?(ctx)
    end
  end

  defp gated?(ctx), do: ledger_gated?(ctx)

  defp queue_act(a), do: %{plugin: a.plugin, status: a.status}

  defp ledger_gated?(ctx) do
    case own_pass(ctx) do
      {:ok, pass} -> not is_nil(Presence.pass(ctx.resident_id, pass.number).review_act)
      _ -> false
    end
  end

  defp bind(ctx, pass, step, gated) do
    case Presence.open_step(
           ctx.resident_id,
           pass.number,
           ctx.task.number,
           step,
           act_id(ctx),
           gated
         ) do
      {:ok, events} -> {:ok, events}
      {:error, e} -> {:error, error_words(e)}
    end
  end

  # ---- nothing to do (sunna/queue#35, xenia#30) ----

  @doc """
  A review or delivery has nothing to do when its task's state file
  names no pass, or the ledger shows that pass staged nothing.
  """
  @spec nothing_to_do(map()) :: {:yes, String.t()} | :no
  def nothing_to_do(%{act: act} = ctx) do
    if key(act) in ["influencer.review", "influencer.deliver"],
      do: pass_empty(ctx.resident_id, state_pass(ctx)),
      else: :no
  end

  defp pass_empty(_resident, nil),
    do: {:yes, "The task's state file names no pass: there is nothing to review or send."}

  defp pass_empty(resident, n) do
    case Presence.pass_interactions(resident, n) do
      [] -> {:yes, "Pass #{n} staged nothing: there is nothing to review or send."}
      _staged -> :no
    end
  end

  # ---- the settlement (xenia#31, sunna/queue#37) ----

  @doc "Settles the task's day before its drop; safe to run again."
  @spec settle(map()) :: :ok | {:error, String.t()}
  def settle(ctx) do
    case Presence.settle(ctx.resident_id, ctx.task.number, "task ended") do
      {:ok, _events} -> :ok
      {:error, e} -> {:error, error_words(e)}
    end
  end

  # ---- the pass's finish (xenia#30, sunna/queue#40) ----

  @doc """
  The pass's finish words, recording its step done (xenia#28): what the
  ledger says was staged. Called by the platform as the pass's run ends.
  """
  @spec finish_note(map()) :: {:ok, String.t()} | {:error, String.t()}
  def finish_note(ctx) do
    case Presence.pass_of_task(ctx.resident_id, ctx.task.number) do
      nil -> {:ok, "No pass was drawn for this task."}
      pass -> {:ok, staged_words(finished(ctx.resident_id, pass, ctx.task.number))}
    end
  end

  defp finished(resident, pass, task) do
    case Presence.finish_pass(resident, pass.number, task) do
      {:ok, events} ->
        follow_up(resident, events)

      {:error, e} ->
        Logger.warning("influencer: the pass's finish was refused: #{error_words(e)}")
    end

    {pass, Presence.pass_interactions(resident, pass.number)}
  end

  defp staged_words({pass, []}), do: "pass #{pass.number} (#{pass.day}) staged nothing."

  defp staged_words({pass, staged}),
    do:
      "pass #{pass.number} (#{pass.day}) staged #{length(staged)}: " <>
        Enum.map_join(staged, ", ", &"##{&1.number} #{&1.kind} on #{&1.item}") <> "."

  # ---- the review's hand approval (xenia#28) ----

  @doc """
  Refuses his hand approval of the queue review while anything of its
  pass is undecided, naming what is still staged or wanted; the
  platform's own approval on the day's record passes.
  """
  @spec review_check(map(), String.t() | nil) :: :ok | {:error, String.t()}
  def review_check(ctx, outcome) do
    with "approved" <- outcome,
         n when is_integer(n) <- state_pass(ctx) || pass_number_of(ctx),
         [_ | _] = open <- undecided(ctx.resident_id, n) do
      {:error,
       "Pass #{n} is not decided: " <>
         Enum.map_join(open, ", ", &"##{&1.number} #{words(&1.state)}") <>
         ". Decide each, or Close the day; the rest don't go."}
    else
      _ -> :ok
    end
  end

  defp pass_number_of(ctx) do
    case Presence.pass_of_task(ctx.resident_id, ctx.task.number) do
      nil -> nil
      p -> p.number
    end
  end

  defp undecided(resident, n),
    do: for(i <- Presence.pass_interactions(resident, n), i.state in ~w(staged revise), do: i)

  defp words("staged"), do: "staged"
  defp words("revise"), do: "with a revision wanted"

  # ---- the guidance's reads (brain/bookmarks#3, sunna/queue#38) ----

  @doc "The pass guidance's variables, from what its opening recorded."
  @spec reads(String.t(), map()) :: {:ok, String.t()} | {:error, String.t()}
  def reads(name, ctx) do
    case own_pass(ctx) do
      {:ok, pass} -> read(name, ctx.resident_id, pass)
      {:error, why} -> {:error, why}
    end
  end

  defp read("day", _resident, pass), do: {:ok, pass.day}
  defp read("pass", _resident, pass), do: {:ok, Integer.to_string(pass.number)}
  defp read("cap", _resident, pass), do: {:ok, Integer.to_string(pass.cap)}

  defp read("turns", _resident, _pass),
    do: {:ok, Integer.to_string(Config.fetch!(:sunna, :presence_turns))}

  defp read("items", resident, pass) do
    %{reads: reads} = Presence.with_reads(resident, pass)
    {:ok, Enum.map_join(reads, "\n", &item_line/1)}
  end

  defp read("revisions", resident, pass) do
    wanted =
      for i <- Presence.pass_interactions(resident, pass.number), i.state == "revise" do
        "- ##{i.number} #{i.kind} on #{i.item}: he asks: #{i.comment}"
      end

    {:ok, if(wanted == [], do: "(none)", else: Enum.join(wanted, "\n"))}
  end

  defp read(other, _resident, _pass),
    do:
      {:error,
       error_words(Error.new(:xenia_influencer_unknown, :xenia_influencer_no_read, read: other))}

  defp item_line(r) do
    what = if r.title, do: "\"#{r.title}\"", else: "a note"
    read = if r.read_at, do: " (read)", else: ""

    "- #{r.item} (#{r.cut}): #{what} from #{r.account}, #{r.likes} likes, #{r.comments} comments, #{r.restacks} restacks#{read} — #{r.excerpt}"
  end

  # ---- his decisions and the reader's settles, with what follows them ----

  @doc "His decision on an interaction (xenia#28), then what it closes or wakes."
  def decide(resident_id, number, decision, comment, %Actor{} = actor) do
    with {:ok, events} <- Presence.decide(resident_id, number, decision, comment, actor) do
      follow_up(resident_id, events)
      :ok
    end
  end

  @doc "\"Close the day; the rest don't go\" (xenia#28)."
  def close_day(resident_id, pass, %Actor{} = actor) do
    with {:ok, events} <- Presence.close_day(resident_id, pass, actor) do
      follow_up(resident_id, events)
      :ok
    end
  end

  @doc """
  What the reader may claim now (xenia#27): the ledger's due list, less
  what belongs to a delivery whose queue step is not taken, such as one
  returned to waiting by a gate added in front of it (sunna/queue#29).
  """
  @spec due(String.t(), pos_integer() | nil) :: [map()]
  def due(resident_id, task \\ nil) do
    resident_id
    |> Presence.due(task)
    |> Enum.reduce({[], %{}}, fn d, {kept, seen} ->
      pass = interaction_pass(resident_id, d.number)
      {live, seen} = delivery_live(resident_id, pass, seen)
      {if(live, do: [d | kept], else: kept), seen}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  @doc """
  The reader's claim before it posts (xenia#27), refused while the
  interaction's delivery step is not taken in its task: returned to
  waiting by a gate added in front of it, nothing is claimed until the
  delivery opens again.
  """
  def claim(resident_id, number, token, %Actor{} = actor) do
    case delivery_live(resident_id, interaction_pass(resident_id, number), %{}) do
      {false, _} ->
        {:error,
         Error.new(:xenia_presence_delivery_closed, :xenia_presence_claim_delivery_not_taken,
           number: number
         )}

      {true, _} ->
        Presence.claim(resident_id, number, token, actor)
    end
  end

  # Whether a pass's delivery step is taken in its task's queue; a pass
  # whose delivery the ledger has not bound is the ledger's to refuse.
  defp delivery_live(_resident_id, nil, seen), do: {true, seen}

  defp delivery_live(resident_id, n, seen) do
    case Map.fetch(seen, n) do
      {:ok, live} ->
        {live, seen}

      :error ->
        live =
          case Presence.pass(resident_id, n) do
            %{deliver_act: act, household: h, task: task}
            when is_binary(act) and is_binary(h) and is_integer(task) ->
              act_status(h, task, act) in [nil, "active"]

            _unbound ->
              true
          end

        {live, Map.put(seen, n, live)}
    end
  end

  defp act_status(h, task, act) do
    case Oneiroi.Sunna.queue_task(h, task) do
      %{layers: layers} ->
        Enum.find_value(List.flatten(layers), &(&1.act_id == act && &1.status))

      _none ->
        nil
    end
  end

  @doc "A claim settled sent, a failure, or his retry, then the delivery's finish when its set has settled (xenia#27)."
  def settled(resident_id, {:ok, events}) do
    follow_up(resident_id, events)
    :ok
  end

  def settled(_resident_id, refused), do: refused

  defp follow_up(resident_id, events) do
    for e <- events do
      case e do
        %Events.DayClosed{pass: n} ->
          approve_review(resident_id, n)
          finish_delivery(resident_id, n)

        %Events.InteractionDecided{decision: "revise"} = d ->
          wake_for_revision(resident_id, d)

        %Events.InteractionDecided{decision: "approve", number: n} ->
          finish_delivery(resident_id, interaction_pass(resident_id, n))

        %{number: n}
        when is_struct(e, Events.InteractionSent) or
               is_struct(e, Events.InteractionFailed) ->
          finish_delivery(resident_id, interaction_pass(resident_id, n))

        _other ->
          :ok
      end
    end

    :ok
  end

  defp interaction_pass(resident_id, n) do
    Enum.find_value(Presence.interactions(resident_id), fn %{interaction: i} ->
      if i.number == n, do: i.pass
    end)
  end

  # The queue's review closes on his decisions (xenia#28): approved by
  # the platform, its note counting them, its pin the ledger's position.
  defp approve_review(resident_id, n) do
    with %{review_act: act, household: h, task: task} when is_binary(act) and is_binary(h) <-
           Presence.pass(resident_id, n) do
      all = Presence.pass_interactions(resident_id, n)
      approved = Enum.count(all, &(&1.in_set or &1.state in ~w(approved sending sent uncertain)))
      passed = Enum.count(all, &(&1.state == "passed"))

      Oneiroi.Sunna.queue_decide(
        h,
        task,
        act,
        %{
          outcome: "approved",
          note: "#{approved} approved, #{passed} passed",
          pin: record_pin(resident_id, n)
        },
        Actor.platform()
      )
      |> logged("the review's close")
    end
  end

  # The pin the delivery's guard approved: the influencer.review before
  # it, the only review that guards it (xenia#29), never another a person
  # added; nil when none did.
  defp approved_pin(h, task, act) do
    with %{layers: layers} <- Oneiroi.Sunna.queue_task(h, task),
         i when is_integer(i) <-
           Enum.find_index(layers, fn l -> Enum.any?(l, &(&1.act_id == act)) end),
         true <- i > 0 do
      layers
      |> Enum.take(i)
      |> List.flatten()
      |> Enum.find_value(
        &(key(&1) == "influencer.review" && &1.status == "done" && &1.approved_pin)
      )
    else
      _none -> nil
    end
  end

  # The ledger's record of a pass's day: the revision the review approves
  # and the delivery is finished on (xenia#28).
  defp record_pin(resident_id, n), do: "presence:#{resident_id}/pass-#{n}"

  # The delivery finishes once the day's decisions are closed and every
  # interaction of its set has settled (xenia#27, #29).
  defp finish_delivery(_resident_id, nil), do: :ok

  defp finish_delivery(resident_id, n) do
    with %{deliver_act: act, household: h, task: task} when is_binary(act) and is_binary(h) <-
           Presence.pass(resident_id, n),
         {:done, note} <- delivery(resident_id, n) do
      # Done on the revision its review approved, the day's record, or
      # under a recorded drop on the same (sunna/queue#28, #30).
      Oneiroi.Sunna.queue_finish(
        h,
        task,
        act,
        %{note: note, pin: approved_pin(h, task, act) || record_pin(resident_id, n)},
        Actor.platform()
      )
      |> logged("the delivery's finish")
    end
  end

  @doc """
  Where a pass's delivery stands: `{:done, note}` once the day's decisions
  are closed and every member of its set has settled, else `:open`.
  """
  @spec delivery(String.t(), pos_integer()) :: {:done, String.t()} | :open
  def delivery(resident_id, n) do
    pass = Presence.pass(resident_id, n)
    set = for i <- Presence.pass_interactions(resident_id, n), i.in_set, do: i

    cond do
      is_nil(pass.closed_at) -> :open
      set == [] -> {:done, "nothing to send"}
      Enum.any?(set, &(&1.state in ~w(approved sending uncertain))) -> :open
      true -> {:done, delivered_words(set)}
    end
  end

  defp delivered_words(set) do
    sent = Enum.count(set, &(&1.state == "sent"))
    failed = for i <- set, i.state == "failed", do: "##{i.number} (#{i.reason})"
    not_sent = Enum.count(set, &(&1.state == "not_sent"))

    [
      "#{sent} sent",
      failed != [] && "#{length(failed)} failed: #{Enum.join(failed, ", ")}",
      not_sent > 0 && "#{not_sent} not sent"
    ]
    |> Enum.filter(& &1)
    |> Enum.join("; ")
  end

  defp wake_for_revision(resident_id, d) do
    Wake.enqueue(resident_id, d.number, d.comment)
    |> logged("the revision's wake")
  end

  defp logged(:ok, _what), do: :ok
  defp logged({:ok, _}, _what), do: :ok

  defp logged(other, what) do
    Logger.warning("influencer: #{what} did not go through: #{inspect(other)}")
    other
  end

  # ---- ctx ----

  defp own_pass(ctx) do
    case state_pass(ctx) do
      nil ->
        {:error,
         error_words(Error.new(:xenia_presence_not_drawn, :xenia_influencer_state_unnamed))}

      n ->
        case Presence.pass(ctx.resident_id, n) do
          nil ->
            {:error,
             error_words(
               Error.new(:xenia_presence_not_drawn, :xenia_influencer_pass_unknown, pass: n)
             )}

          pass ->
            {:ok, pass}
        end
    end
  end

  # The pass its task's state file names (xenia#30).
  defp state_pass(%{task: %{number: task}} = ctx) do
    front = ctx |> task_file(task) |> either(:frontmatter) || %{}
    front |> either(:pass) |> parse()
  end

  # The task's state file by its path, or by its name's ending when the
  # queue keys it otherwise.
  defp task_file(ctx, task) do
    state = ctx[:state] || %{}

    Map.get(state, task_state_file(task)) ||
      Enum.find_value(state, %{}, fn {name, f} ->
        if String.ends_with?(to_string(name), "task-#{task}/state.md"), do: f
      end)
  end

  defp either(map, key), do: Map.get(map, key) || Map.get(map, Atom.to_string(key))

  defp parse(n) when is_integer(n), do: n
  defp parse(n) when is_binary(n), do: parse_text(n)
  defp parse(_none), do: nil

  defp parse_text(n) do
    case Integer.parse(n) do
      {number, ""} -> number
      _bad -> nil
    end
  end

  defp key(act) do
    case Map.get(act, :plugin) || Map.get(act, "plugin") do
      ref when is_binary(ref) -> ref |> String.split("@") |> hd()
      _none -> nil
    end
  end

  defp act_id(%{act: act}), do: to_string(Map.get(act, :id) || Map.get(act, "id"))

  defp error_words(%Error{meaning: meaning, details: details}) when details in [nil, []],
    do: meaning

  defp error_words(%Error{meaning: meaning, details: details}),
    do: "#{meaning} (#{Enum.map_join(details, ", ", fn {k, v} -> "#{k}: #{v}" end)})"

  defp error_words(other), do: inspect(other)
end
