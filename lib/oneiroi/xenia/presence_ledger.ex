defmodule Oneiroi.Xenia.PresenceLedger do
  @moduledoc """
  Presence (xenia#26 to #31) on `presence-<resident_id>`: the witness's switch
  and handle, the follow list and its mask, his attestations, the passes
  (each drawn for one influencer task), what the resident read in each,
  and the interactions staged from those reads on their way through his
  decisions to being sent at most once.

  The rules the design sets are held here, where a replay holds them too:

  - one draw a task and one a local day; every read and stage names its
    pass, and a pass drawn for another task is refused;
  - every interaction is earned by a read: only an item the resident read
    in the pass that drew it may be staged;
  - a pass stages at most its cap, and the cap may go unmet;
  - at most one interaction per account per day: a revision takes its
    predecessor's place, so a revised comment never counts twice;
  - an interaction is decided once while staged; a revision asked for
    leaves it waiting on the resident's new version, which supersedes it;
  - the day's decisions close on a record of their own once the pass is
    done and nothing is staged or wanted (or by Close the day): its
    delivery set is what was approved then, and nothing stages after;
  - a send is claimed before it posts and settled after with the claim's
    token; a claim left unsettled goes uncertain and only the witness
    settles it; a retry is his, only from a failure that reached nothing;
  - the platform's settlement of a dropped task's day passes what is
    undecided and marks what was approved and never claimed not sent.
  """

  alias Oneiroi.Xenia.Commands
  alias Oneiroi.Xenia.Error
  alias Oneiroi.Xenia.Events

  @kinds ~w(like comment restack)
  @decisions ~w(approve revise pass)
  @attestations ~w(subscription mask)
  @undecided [:staged, :revise]
  # What was approved, whatever became of it since.
  @was_approved [:approved, :sending, :sent, :failed, :uncertain]

  defstruct excluded: MapSet.new(),
            known: MapSet.new(),
            passes: %{},
            interactions: %{},
            next_pass: 1,
            next_interaction: 1

  # ---- the witness's ----

  def execute(%__MODULE__{}, %Commands.SetPresence{actor: %{kind: k}}) when k != :witness,
    do: {:error, Error.new(:xenia_not_allowed, :xenia_presence_set_party)}

  def execute(%__MODULE__{}, %Commands.SetPresence{} = c),
    do: %Events.PresenceSet{
      actor: c.actor,
      at: c.at,
      id: c.id,
      enabled: c.enabled == true,
      handle: c.handle
    }

  def execute(%__MODULE__{}, %Commands.AttestPresence{actor: %{kind: k}}) when k != :witness,
    do: {:error, Error.new(:xenia_not_allowed, :xenia_presence_attest_party)}

  def execute(%__MODULE__{}, %Commands.AttestPresence{what: what} = c)
      when what in @attestations,
      do: %Events.PresenceAttested{actor: c.actor, at: c.at, id: c.id, what: what, note: c.note}

  def execute(%__MODULE__{}, %Commands.AttestPresence{}),
    do: {:error, Error.new(:xenia_presence_invalid, :xenia_presence_attest_what)}

  def execute(%__MODULE__{}, %Commands.RecordFollows{} = c),
    do: %Events.FollowsRecorded{
      actor: c.actor,
      at: c.at,
      id: c.id,
      accounts: c.accounts,
      visible: c.visible
    }

  def execute(%__MODULE__{}, %{actor: %{kind: k}} = c)
      when k != :witness and is_struct(c, Commands.ExcludeAccount)
      when k != :witness and is_struct(c, Commands.IncludeAccount),
      do: {:error, Error.new(:xenia_not_allowed, :xenia_presence_mask_party)}

  def execute(%__MODULE__{} = s, %Commands.ExcludeAccount{} = c) do
    cond do
      not MapSet.member?(s.known, c.key) ->
        {:error, Error.new(:xenia_no_such_account, :xenia_presence_exclude_unknown)}

      MapSet.member?(s.excluded, c.key) ->
        []

      true ->
        %Events.AccountExcluded{actor: c.actor, at: c.at, id: c.id, key: c.key, note: c.note}
    end
  end

  def execute(%__MODULE__{} = s, %Commands.IncludeAccount{} = c) do
    if MapSet.member?(s.excluded, c.key),
      do: %Events.AccountIncluded{actor: c.actor, at: c.at, id: c.id, key: c.key, note: c.note},
      else: []
  end

  # ---- the day's pass ----

  # One draw a task and one a local day of hers (xenia#26): the queue's
  # retry resumes the draw rather than making another.
  def execute(%__MODULE__{} = s, %Commands.DrawPass{} = c) do
    cond do
      not is_nil(c.task) and not is_nil(pass_of_task(s, c.task)) ->
        {:error,
         Error.new(:xenia_presence_task_drawn, :xenia_presence_draw_task_twice,
           task: c.task,
           pass: pass_of_task(s, c.task)
         )}

      Enum.any?(s.passes, fn {_n, p} -> p.day == c.day end) ->
        {:error, Error.new(:xenia_presence_drawn, :xenia_presence_draw_twice)}

      true ->
        %Events.PassDrawn{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: s.next_pass,
          day: c.day,
          accounts: c.accounts,
          pool: c.pool,
          ranked: c.ranked,
          serendipity: c.serendipity,
          cap: c.cap,
          reads: c.reads,
          task: c.task,
          household: c.household
        }
    end
  end

  # ---- the resident's ----

  def execute(%__MODULE__{}, %{actor: %{kind: k}} = c)
      when k != :resident and is_struct(c, Commands.ReadItem)
      when k != :resident and is_struct(c, Commands.StageInteraction),
      do: {:error, Error.new(:xenia_not_allowed, :xenia_presence_resident_party)}

  def execute(%__MODULE__{} = s, %Commands.ReadItem{} = c) do
    with {:ok, pass} <- named_pass(s, c.pass, c.task) do
      cond do
        not Map.has_key?(pass.items, c.item) ->
          {:error, Error.new(:xenia_presence_not_drawn, :xenia_presence_read_undrawn)}

        MapSet.member?(pass.read, c.item) ->
          []

        true ->
          %Events.ItemRead{actor: c.actor, at: c.at, id: c.id, pass: c.pass, item: c.item}
      end
    end
  end

  # A revision keeps the pass, item and account of what it revises: the
  # read already earned it, and it counts against that pass's cap. It is
  # staged while the day's decisions are open, after the pass is done too.
  def execute(%__MODULE__{} = s, %Commands.StageInteraction{supersedes: n} = c)
      when is_integer(n) do
    with :ok <- kind_ok(c),
         {:ok, replacing} <- supersedable(s, n),
         :ok <- same_pass(replacing, c.pass),
         {:ok, _pass} <- named_pass(s, replacing.pass, c.task),
         :ok <- open_to_staging(s.passes[replacing.pass], replacing.pass) do
      %Events.InteractionStaged{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: s.next_interaction,
        pass: replacing.pass,
        item: replacing.item,
        account: replacing.account,
        kind: c.kind,
        text: c.text,
        supersedes: n
      }
    end
  end

  def execute(%__MODULE__{} = s, %Commands.StageInteraction{} = c) do
    with {:ok, pass} <- named_pass(s, c.pass, c.task),
         :ok <- open_to_staging(pass, c.pass),
         :ok <- pass_running(pass, c.pass),
         :ok <- kind_ok(c),
         {:ok, account} <- read_in(pass, c.item),
         :ok <- one_per_account(s, pass, account, nil),
         :ok <- under_cap(s, c.pass, pass, nil) do
      %Events.InteractionStaged{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: s.next_interaction,
        pass: c.pass,
        item: c.item,
        account: account,
        kind: c.kind,
        text: c.text,
        supersedes: nil
      }
    end
  end

  # ---- the pass's finish (xenia#28, #30) ----

  def execute(%__MODULE__{}, %Commands.FinishPass{actor: %{kind: k}})
      when k not in [:platform, :job],
      do: {:error, Error.new(:xenia_not_allowed, :xenia_presence_finish_party)}

  def execute(%__MODULE__{} = s, %Commands.FinishPass{} = c) do
    with {:ok, pass} <- named_pass(s, c.pass, c.task) do
      if pass.done do
        []
      else
        done = %Events.PassStepDone{actor: c.actor, at: c.at, id: c.id, pass: c.pass}
        [done | closing(fold(s, done), c, c.pass, "finish")]
      end
    end
  end

  # ---- the review (xenia#28) ----

  def execute(%__MODULE__{}, %Commands.DecideInteraction{actor: %{kind: k}}) when k != :witness,
    do: {:error, Error.new(:xenia_not_allowed, :xenia_presence_decide_party)}

  def execute(%__MODULE__{} = s, %Commands.DecideInteraction{} = c) do
    cond do
      c.decision not in @decisions ->
        {:error, Error.new(:xenia_presence_invalid, :xenia_presence_decision_invalid)}

      c.decision == "revise" and blank?(c.comment) ->
        {:error, Error.new(:xenia_presence_invalid, :xenia_presence_revise_comment)}

      true ->
        case Map.get(s.interactions, c.number) do
          %{state: :staged, pass: p} ->
            decided = %Events.InteractionDecided{
              actor: c.actor,
              at: c.at,
              id: c.id,
              number: c.number,
              decision: c.decision,
              comment: blank_nil(c.comment),
              release_at: if(c.decision == "approve", do: c.release_at)
            }

            [decided | closing(fold(s, decided), c, p, "decisions")]

          nil ->
            {:error, Error.new(:xenia_no_such_interaction, :xenia_presence_decide_none)}

          _decided ->
            {:error, Error.new(:xenia_already_decided, :xenia_presence_decided_twice)}
        end
    end
  end

  # "Close the day; the rest don't go": his, one act, passing what is
  # undecided as closed undecided, then closing the day.
  def execute(%__MODULE__{}, %Commands.CloseDay{actor: %{kind: k}}) when k != :witness,
    do: {:error, Error.new(:xenia_not_allowed, :xenia_presence_close_party)}

  def execute(%__MODULE__{} = s, %Commands.CloseDay{} = c) do
    case Map.fetch(s.passes, c.pass) do
      {:ok, %{closed: true}} ->
        []

      {:ok, _pass} ->
        undecided = numbers(s, c.pass, @undecided)

        passed =
          if undecided == [],
            do: [],
            else: [
              %Events.InteractionsPassed{
                actor: c.actor,
                at: c.at,
                id: c.id,
                pass: c.pass,
                numbers: undecided,
                note: c.note
              }
            ]

        after_passed = Enum.reduce(passed, s, &fold(&2, &1))
        passed ++ [day_closed(after_passed, c, c.pass, "close_day")]

      :error ->
        {:error, Error.new(:xenia_presence_not_drawn, :xenia_presence_close_no_pass)}
    end
  end

  # ---- a later step bound to its pass (xenia#28, #29, #30) ----

  def execute(%__MODULE__{} = s, %Commands.OpenStep{step: step} = c)
      when step in ["review", "deliver"] do
    with {:ok, pass} <- named_pass(s, c.pass, c.task) do
      if Map.get(pass.steps, step) == %{act: c.act, gated: c.gated == true},
        do: [],
        else: %Events.StepOpened{
          actor: c.actor,
          at: c.at,
          id: c.id,
          pass: c.pass,
          step: step,
          act: c.act,
          gated: c.gated == true
        }
    end
  end

  # ---- the send (xenia#27) ----

  def execute(%__MODULE__{}, %Commands.ClaimInteraction{actor: %{kind: k}}) when k != :hands,
    do: {:error, Error.new(:xenia_not_allowed, :xenia_presence_claim_party)}

  def execute(%__MODULE__{} = s, %Commands.ClaimInteraction{} = c) do
    with {:ok, i} <- claimable(s, c.number),
         pass = s.passes[i.pass],
         :ok <- claim_task(pass, i, c.task),
         :ok <- delivery_open(pass, i),
         :ok <- in_set(pass, i),
         :ok <- due(i, c.at),
         :ok <- token_ok(c.token) do
      %Events.InteractionClaimed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: c.number,
        token: c.token
      }
    end
  end

  def execute(%__MODULE__{}, %{actor: %{kind: k}} = c)
      when k not in [:hands, :witness] and is_struct(c, Commands.MarkInteractionSent)
      when k not in [:hands, :witness] and is_struct(c, Commands.FailInteraction),
      do: {:error, Error.new(:xenia_not_allowed, :xenia_presence_send_party)}

  def execute(%__MODULE__{interactions: is}, %Commands.MarkInteractionSent{number: n})
      when is_map_key(is, n) and :erlang.map_get(:state, :erlang.map_get(n, is)) == :sent,
      do: []

  def execute(%__MODULE__{} = s, %Commands.MarkInteractionSent{} = c) do
    with {:ok, _i} <- settleable(s, c) do
      %Events.InteractionSent{actor: c.actor, at: c.at, id: c.id, number: c.number, url: c.url}
    end
  end

  def execute(%__MODULE__{} = s, %Commands.FailInteraction{} = c) do
    posted = if c.actor.kind == :witness, do: c.posted || "no", else: c.posted

    with :ok <- posted_ok(posted),
         {:ok, _i} <- settleable(s, c) do
      %Events.InteractionFailed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: c.number,
        reason: c.reason,
        posted: posted
      }
    end
  end

  def execute(%__MODULE__{} = s, %Commands.SweepUncertain{} = c) do
    for {n, %{state: :sending, claimed_at: at}} <- Enum.sort(s.interactions),
        DateTime.compare(at, c.before) != :gt,
        do: %Events.InteractionUncertain{actor: c.actor, at: c.at, id: c.id, number: n}
  end

  def execute(%__MODULE__{}, %Commands.RetryInteraction{actor: %{kind: k}}) when k != :witness,
    do: {:error, Error.new(:xenia_not_allowed, :xenia_presence_retry_party)}

  def execute(%__MODULE__{} = s, %Commands.RetryInteraction{} = c) do
    case Map.get(s.interactions, c.number) do
      %{state: :failed, posted: "no"} ->
        %Events.InteractionRetried{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          release_at: c.release_at,
          note: c.note
        }

      %{state: :failed} ->
        {:error,
         Error.new(:xenia_presence_retry_unknown, :xenia_presence_retry_posted_unknown,
           number: c.number
         )}

      nil ->
        {:error, Error.new(:xenia_no_such_interaction, :xenia_presence_retry_none)}

      %{state: state} ->
        {:error,
         Error.new(:xenia_presence_retry_state, :xenia_presence_retry_not_failed,
           number: c.number,
           state: state
         )}
    end
  end

  # ---- the settlement (xenia#31) ----

  def execute(%__MODULE__{}, %{actor: %{kind: k}} = c)
      when k not in [:platform, :job] and is_struct(c, Commands.SettleDay)
      when k not in [:platform, :job] and is_struct(c, Commands.SettleLegacy),
      do: {:error, Error.new(:xenia_not_allowed, :xenia_presence_settle_party)}

  def execute(%__MODULE__{} = s, %Commands.SettleDay{} = c) do
    case pass_of_task(s, c.task) do
      nil -> []
      number -> settle(s, c, number, c.task)
    end
  end

  # The night chain's passes from before the plugin (xenia#31's lean):
  # nothing carries over; settled once, by the platform, as a dropped
  # day is, what may have gone out kept for him.
  def execute(%__MODULE__{} = s, %Commands.SettleLegacy{} = c) do
    for {n, %{task: nil, settled: false}} <- Enum.sort(s.passes),
        settled = settle(s, c, n, nil),
        settled != [],
        do: settled
  end

  defp settle(s, c, number, task) do
    pass = s.passes[number]

    if pass.settled do
      []
    else
      %Events.DaySettled{
        actor: c.actor,
        at: c.at,
        id: c.id,
        pass: number,
        task: task,
        undecided: numbers(s, number, @undecided),
        not_sent: numbers(s, number, [:approved]),
        note: c.note
      }
    end
  end

  # ---- checks ----

  defp pass_of_task(_s, nil), do: nil

  defp pass_of_task(s, task) do
    Enum.find_value(Enum.sort(s.passes), fn {n, p} -> if p.task == task, do: n end)
  end

  # The pass a call names, refused when none is named, none has that
  # number, or it was drawn for another task than the caller's.
  defp named_pass(_s, nil, _task),
    do: {:error, Error.new(:xenia_presence_not_drawn, :xenia_presence_no_pass_named)}

  defp named_pass(s, number, task) do
    case Map.fetch(s.passes, number) do
      {:ok, %{task: drawn_for} = pass} when is_nil(task) or drawn_for == task ->
        {:ok, pass}

      {:ok, %{task: drawn_for}} ->
        {:error,
         Error.new(:xenia_presence_other_task, :xenia_presence_pass_other_task,
           pass: number,
           drawn_for: drawn_for,
           task: task
         )}

      :error ->
        {:error, Error.new(:xenia_presence_not_drawn, :xenia_presence_no_such_pass, pass: number)}
    end
  end

  defp same_pass(_replacing, nil), do: :ok
  defp same_pass(%{pass: p}, p), do: :ok

  defp same_pass(%{pass: p}, named),
    do:
      {:error,
       Error.new(:xenia_presence_other_pass, :xenia_presence_supersede_other_pass,
         pass: p,
         named: named
       )}

  defp open_to_staging(%{settled: true}, number),
    do:
      {:error,
       Error.new(:xenia_presence_pass_closed, :xenia_presence_stage_settled, pass: number)}

  defp open_to_staging(%{closed: true}, number),
    do:
      {:error, Error.new(:xenia_presence_pass_closed, :xenia_presence_stage_closed, pass: number)}

  defp open_to_staging(_pass, _number), do: :ok

  # Fresh staging is the pass's run's; once its step is done only a
  # revision asked for is staged.
  defp pass_running(%{done: true}, number),
    do: {:error, Error.new(:xenia_presence_pass_done, :xenia_presence_stage_done, pass: number)}

  defp pass_running(_pass, _number), do: :ok

  defp kind_ok(%{kind: "comment", text: text}) do
    if blank?(text),
      do: {:error, Error.new(:xenia_presence_invalid, :xenia_presence_comment_blank)},
      else: :ok
  end

  defp kind_ok(%{kind: kind}) when kind in @kinds, do: :ok

  defp kind_ok(_c),
    do: {:error, Error.new(:xenia_presence_invalid, :xenia_presence_kind_invalid)}

  defp read_in(pass, item) do
    cond do
      not Map.has_key?(pass.items, item) ->
        {:error, Error.new(:xenia_presence_not_drawn, :xenia_presence_stage_undrawn)}

      not MapSet.member?(pass.read, item) ->
        {:error, Error.new(:xenia_presence_unread, :xenia_presence_stage_unread)}

      true ->
        {:ok, Map.fetch!(pass.items, item)}
    end
  end

  defp supersedable(s, number) do
    case Map.get(s.interactions, number) do
      %{state: state} = i when state in @undecided -> {:ok, i}
      nil -> {:error, Error.new(:xenia_no_such_interaction, :xenia_presence_supersede_none)}
      _other -> {:error, Error.new(:xenia_not_supersedable, :xenia_presence_supersede_decided)}
    end
  end

  # Live interactions are those not passed over, not superseded, not
  # failed and not ended with their task; the one being replaced does not
  # count against its successor.
  defp live(s, replacing) do
    skip = if replacing, do: replacing.number

    for {n, i} <- s.interactions,
        n != skip,
        i.state not in [:passed, :superseded, :failed, :not_sent],
        do: i
  end

  defp one_per_account(s, pass, account, replacing) do
    if Enum.any?(live(s, replacing), &(&1.account == account and &1.day == pass.day)),
      do: {:error, Error.new(:xenia_presence_account_today, :xenia_presence_one_per_account)},
      else: :ok
  end

  defp under_cap(s, number, pass, replacing) do
    if Enum.count(live(s, replacing), &(&1.pass == number)) >= pass.cap,
      do: {:error, Error.new(:xenia_presence_cap, :xenia_presence_over_cap)},
      else: :ok
  end

  defp numbers(s, pass, states) do
    for {n, i} <- Enum.sort(s.interactions), i.pass == pass, i.state in states, do: n
  end

  # The day's decisions close in the same command as the decision (or the
  # pass's finish) that leaves nothing staged and no revision wanted once
  # the pass step is done.
  defp closing(s, c, number, by) do
    pass = s.passes[number]

    if pass.done and not pass.closed and not pass.settled and
         numbers(s, number, @undecided) == [],
       do: [day_closed(s, c, number, by)],
       else: []
  end

  defp day_closed(s, c, number, by),
    do: %Events.DayClosed{
      actor: c.actor,
      at: c.at,
      id: c.id,
      pass: number,
      set: numbers(s, number, @was_approved),
      by: by
    }

  defp claimable(s, number) do
    case Map.get(s.interactions, number) do
      %{state: :approved} = i ->
        {:ok, i}

      %{state: state} when state in [:sending, :uncertain] ->
        {:error, Error.new(:xenia_presence_claimed, :xenia_presence_claim_twice, number: number)}

      nil ->
        {:error, Error.new(:xenia_no_such_interaction, :xenia_presence_claim_none)}

      _other ->
        {:error,
         Error.new(:xenia_presence_not_approved, :xenia_presence_claim_unapproved, number: number)}
    end
  end

  defp claim_task(_pass, _i, nil), do: :ok
  defp claim_task(%{task: task}, _i, task), do: :ok

  defp claim_task(%{task: drawn_for}, i, task),
    do:
      {:error,
       Error.new(:xenia_presence_other_task, :xenia_presence_claim_other_task,
         number: i.number,
         drawn_for: drawn_for,
         task: task
       )}

  defp delivery_open(%{settled: false, steps: %{"deliver" => _}}, _i), do: :ok

  defp delivery_open(_pass, i),
    do:
      {:error,
       Error.new(:xenia_presence_delivery_closed, :xenia_presence_claim_no_delivery,
         number: i.number
       )}

  # With its review standing, the delivery set is fixed when the day's
  # decisions close; with the review dropped, each joins as approved.
  defp in_set(%{steps: %{"deliver" => %{gated: false}}}, _i), do: :ok
  defp in_set(%{closed: true, set: set}, i) when is_list(set), do: member(set, i)

  defp in_set(_pass, i),
    do:
      {:error,
       Error.new(:xenia_presence_not_in_set, :xenia_presence_claim_day_open, number: i.number)}

  defp member(set, i) do
    if i.number in set,
      do: :ok,
      else:
        {:error,
         Error.new(:xenia_presence_not_in_set, :xenia_presence_claim_outside_set,
           number: i.number
         )}
  end

  defp due(%{release_at: %DateTime{} = r} = i, at) do
    if DateTime.compare(r, at) == :gt,
      do:
        {:error,
         Error.new(:xenia_presence_not_due, :xenia_presence_claim_early, number: i.number)},
      else: :ok
  end

  defp due(i, _at),
    do:
      {:error,
       Error.new(:xenia_presence_not_due, :xenia_presence_claim_unreleased, number: i.number)}

  defp token_ok(token) when is_binary(token) and token != "", do: :ok

  defp token_ok(_token),
    do: {:error, Error.new(:xenia_presence_token, :xenia_presence_claim_no_token)}

  # The reader settles only its own claim, by its token; the witness
  # settles a claim nobody settled (sending or uncertain), a failure whose
  # reach is unknown, or one he sent himself.
  defp settleable(s, c) do
    case {Map.get(s.interactions, c.number), c.actor.kind} do
      {nil, _} ->
        {:error, Error.new(:xenia_no_such_interaction, :xenia_presence_settle_none)}

      {%{state: :sending, token: token} = i, :hands} ->
        if c.token == token,
          do: {:ok, i},
          else:
            {:error,
             Error.new(:xenia_presence_token, :xenia_presence_settle_token, number: c.number)}

      {%{state: state} = i, :witness} when state in [:sending, :uncertain, :approved] ->
        {:ok, i}

      {%{state: :failed, posted: "unknown"} = i, :witness} ->
        {:ok, i}

      {%{state: :approved}, :hands} ->
        {:error,
         Error.new(:xenia_presence_unclaimed, :xenia_presence_settle_unclaimed, number: c.number)}

      _other ->
        {:error,
         Error.new(:xenia_presence_not_approved, :xenia_presence_settle_state, number: c.number)}
    end
  end

  defp posted_ok(posted) when posted in ["no", "unknown"], do: :ok

  defp posted_ok(_posted),
    do: {:error, Error.new(:xenia_presence_invalid, :xenia_presence_posted_invalid)}

  defp blank?(text), do: not is_binary(text) or String.trim(text) == ""
  defp blank_nil(text), do: if(blank?(text), do: nil, else: text)

  # ---- apply ----

  def apply(%__MODULE__{} = s, %Events.PresenceSet{}), do: s
  def apply(%__MODULE__{} = s, %Events.PresenceAttested{}), do: s

  def apply(%__MODULE__{} = s, %Events.FollowsRecorded{} = e),
    do: %{s | known: MapSet.union(s.known, MapSet.new(e.accounts, &field(&1, :key)))}

  def apply(%__MODULE__{} = s, %Events.AccountExcluded{} = e),
    do: %{s | excluded: MapSet.put(s.excluded, e.key)}

  def apply(%__MODULE__{} = s, %Events.AccountIncluded{} = e),
    do: %{s | excluded: MapSet.delete(s.excluded, e.key)}

  def apply(%__MODULE__{} = s, %Events.PassDrawn{} = e) do
    items = Map.new(e.reads, &{field(&1, :key), field(&1, :account)})

    pass = %{
      day: e.day,
      cap: e.cap,
      items: items,
      read: MapSet.new(),
      task: e.task,
      done: false,
      closed: false,
      settled: false,
      set: nil,
      steps: %{}
    }

    %{s | passes: Map.put(s.passes, e.number, pass), next_pass: e.number + 1}
  end

  def apply(%__MODULE__{} = s, %Events.ItemRead{} = e),
    do: update_in(s.passes[e.pass].read, &MapSet.put(&1, e.item))

  def apply(%__MODULE__{} = s, %Events.InteractionStaged{} = e) do
    interaction = %{
      number: e.number,
      pass: e.pass,
      day: s.passes[e.pass].day,
      item: e.item,
      account: e.account,
      state: :staged,
      release_at: nil,
      token: nil,
      claimed_at: nil,
      posted: nil
    }

    s = %{s | interactions: Map.put(s.interactions, e.number, interaction)}
    s = if e.supersedes, do: put_in(s.interactions[e.supersedes].state, :superseded), else: s
    %{s | next_interaction: e.number + 1}
  end

  def apply(%__MODULE__{} = s, %Events.InteractionDecided{} = e) do
    state =
      case e.decision do
        "approve" -> :approved
        "revise" -> :revise
        "pass" -> :passed
      end

    update_in(s.interactions[e.number], &%{&1 | state: state, release_at: e.release_at})
  end

  def apply(%__MODULE__{} = s, %Events.PassStepDone{} = e),
    do: put_in(s.passes[e.pass].done, true)

  def apply(%__MODULE__{} = s, %Events.InteractionsPassed{} = e), do: pass_all(s, e.numbers)

  def apply(%__MODULE__{} = s, %Events.DayClosed{} = e),
    do: update_in(s.passes[e.pass], &%{&1 | closed: true, set: e.set})

  def apply(%__MODULE__{} = s, %Events.DaySettled{} = e) do
    s = pass_all(s, e.undecided)

    s =
      Enum.reduce(e.not_sent, s, fn n, acc -> put_in(acc.interactions[n].state, :not_sent) end)

    update_in(s.passes[e.pass], &%{&1 | settled: true, closed: true})
  end

  def apply(%__MODULE__{} = s, %Events.StepOpened{} = e),
    do: put_in(s.passes[e.pass].steps[e.step], %{act: e.act, gated: e.gated})

  def apply(%__MODULE__{} = s, %Events.InteractionClaimed{} = e),
    do:
      update_in(
        s.interactions[e.number],
        &%{&1 | state: :sending, token: e.token, claimed_at: e.at}
      )

  def apply(%__MODULE__{} = s, %Events.InteractionUncertain{} = e),
    do: put_in(s.interactions[e.number].state, :uncertain)

  def apply(%__MODULE__{} = s, %Events.InteractionRetried{} = e),
    do:
      update_in(
        s.interactions[e.number],
        &%{&1 | state: :approved, release_at: e.release_at, token: nil, posted: nil}
      )

  def apply(%__MODULE__{} = s, %Events.InteractionSent{} = e),
    do: put_in(s.interactions[e.number].state, :sent)

  def apply(%__MODULE__{} = s, %Events.InteractionFailed{} = e),
    do: update_in(s.interactions[e.number], &%{&1 | state: :failed, posted: e.posted})

  defp fold(s, event), do: __MODULE__.apply(s, event)

  defp pass_all(s, numbers),
    do: Enum.reduce(numbers, s, fn n, acc -> put_in(acc.interactions[n].state, :passed) end)

  # An event's maps decode string-keyed; a fresh command's are atom-keyed.
  defp field(map, key), do: Map.get(map, key) || Map.get(map, Atom.to_string(key))
end
