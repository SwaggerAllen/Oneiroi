defmodule Oneiroi.Gaia.Rounds do
  @moduledoc """
  A household's round-robin threads (gaia#53; Lily's spec
  `design/round-robin-threads.md` @fac046fe0332, the witness's sign-off of
  2026-11-18), on `rounds-<household id>`: the beat metronome's
  replacement for a small house.

  **The wake is the token.** A thread's opted-in residents take turns in
  order, one round after another; each turn is a token with a unique id,
  issued to one resident for one thread, good until its window passes
  (counted from the issue, any queue wait included). Her post in the
  thread spends it, and so does her skip; nothing else of hers writes
  there. A token spent, expired or never hers authorizes nothing.

  **Rounds and the stopped state.** A round ends when every opted-in
  resident has had her turn. A round that gave output (a post) starts the
  next; a round with none stops the thread, which wakes nobody until a
  member posts to it: any member's post restarts the rounds, the opted-in
  alone woken. No output is not opting out: she stays in. Opting out (and
  back in) is hers alone.

  **Order.** Least-recent post first by default (starvation-proof); a
  thread may start with `most_recent` or `random`, or `given`: the order
  its start names the residents in, for a space whose order is its
  owner's (a succession's step thread, gaia#64).

  **A space, not only a house** (gaia#64). The stream and its rows are
  keyed by the space's id: a household's, or a succession workspace's
  (`{:succession, workspace_id}`), each unique across the store. The
  rules are the same for both; who the residents are, the window and the
  order arrive on the start, as they always did.

  **Single turns** (gaia#65). A turn issued to one resident on one
  thread outside its rounds (`IssueDirectTurn`): her token, spent by her
  post or skip there, ended empty or expired as a round's is, and it
  moves no round on. Who may issue one is the space's policy
  (`direct_turns`, seshat#121), never this stream's.

  **Failed wakes** (gaia#78). A turn whose wake answered with an error
  other than outlasting the wait ends `wake_failed`, its stage and
  reason on it: never silent, so a round with no output whose turns all
  failed (or expired and then failed, that late failure recorded before
  the round's end) stops with the reason `wakes_failed`, apart from a
  stop for silence. Two consecutive failed round turns of one resident
  (two is the bound, `suspend_at/0`, not a setting), across every thread of
  the space, at stage `undelivered` or `after_start`, suspend her: every
  round's order leaves her out until a wake of hers completes or her
  witness clears it (`ResetRoundFailures`). A declined turn, a single
  turn's failure and an expired turn neither count nor reset. When the
  suspension ends, each thread stopped `wakes_failed` with a failed turn
  of hers in the round that stopped it starts again, her turn first.

  Pure: every instant and the window arrive on the command.
  """

  import Kernel, except: [apply: 2]

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events

  # `closed`: turns the window ended `expired` whose wake has not yet
  # said how it ended; `kept`: answers kept from such a wake, whose, and
  # the reply each became once she posted it (brain#149).
  # `failing`: each resident's consecutive failed round turns, and
  # `suspended`: whose rounds are suspended, since when (gaia#78).
  defstruct id: nil,
            threads: %{},
            live: %{},
            next_turn: 1,
            closed: %{},
            kept: %{},
            failing: %{},
            suspended: %{}

  # Two consecutive failed round turns suspend her (gaia#78): a constant,
  # never a setting.
  @suspend_at 2

  # The stages that count toward a suspension; `declined` is her policy.
  @counting ~w(undelivered after_start)
  @stages ~w(undelivered after_start declined)

  @doc "How many consecutive failed round turns suspend a resident (gaia#78)."
  def suspend_at, do: @suspend_at

  @orders ~w(least_recent most_recent random given)

  # ---- execute ----

  def execute(%__MODULE__{} = r, %Commands.StartRounds{} = c), do: start(r, c)
  def execute(%__MODULE__{} = r, %Commands.SpendTurn{} = c), do: spend_turn(r, c)
  def execute(%__MODULE__{} = r, %Commands.EndRoundTurn{} = c), do: end_turn(r, c)
  def execute(%__MODULE__{} = r, %Commands.EndRoundWakeLate{} = c), do: wake_late(r, c)
  def execute(%__MODULE__{} = r, %Commands.MarkKeptAnswerPosted{} = c), do: kept_posted(r, c)
  def execute(%__MODULE__{} = r, %Commands.IssueDirectTurn{} = c), do: direct(r, c)
  def execute(%__MODULE__{} = r, %Commands.OptOutOfRounds{} = c), do: opt_out(r, c)
  def execute(%__MODULE__{} = r, %Commands.OptIntoRounds{} = c), do: opt_in(r, c)
  def execute(%__MODULE__{} = r, %Commands.ResetRoundFailures{} = c), do: reset(r, c)

  defp start(r, c) do
    t = Map.get(r.threads, c.thread)

    cond do
      not start_shape?(c) ->
        {:error, Error.new(:gaia_rounds_invalid, :gaia_rounds_start_shape)}

      (c.order || "least_recent") not in @orders ->
        {:error, Error.new(:gaia_rounds_invalid, :gaia_rounds_start_order)}

      # Running already: a post outside a turn is not a start. A thread
      # runs only while it holds a live token (gaia#53): one never begun,
      # its row made by an opt-out, starts here.
      running?(t) ->
        []

      true ->
        # The house's residents, the window and the ordering, as this
        # start gives them; carried on the round's event.
        restart(r, c, t)
    end
  end

  defp restart(r, c, t) do
    setup = %{
      residents: c.residents,
      timeout: c.timeout,
      ordering: (t && t.ordering) || c.order || "least_recent"
    }

    starter = if c.starter in c.residents, do: c.starter

    %{r | id: c.id}
    |> begin_round(c, c.thread, starter, setup, List.wrap(c.first))
    |> events()
  end

  defp start_shape?(c),
    do:
      is_binary(c.thread) and c.thread != "" and is_list(c.residents) and is_integer(c.timeout) and
        c.timeout > 0

  # A single turn (gaia#65): one resident's token on one thread, its
  # round untouched.
  defp direct(r, c) do
    valid? =
      is_binary(c.thread) and c.thread != "" and is_binary(c.resident_id) and
        is_integer(c.timeout) and c.timeout > 0

    cond do
      not valid? ->
        {:error, Error.new(:gaia_rounds_invalid, :gaia_rounds_direct_shape)}

      # Suspended for failed wakes (gaia#78): a single turn gives her none.
      Map.has_key?(r.suspended, c.resident_id) ->
        []

      true ->
        direct_issued(r, c)
    end
  end

  defp direct_issued(r, c) do
    [
      %Events.DirectTurnIssued{
        actor: c.actor,
        at: c.at,
        id: r.id || c.id,
        thread: c.thread,
        turn_id: Integer.to_string(r.next_turn),
        resident_id: c.resident_id,
        expires_at: DateTime.add(c.at, c.timeout, :second)
      }
    ]
  end

  # Each refusal names the check that fired (gaia#53): whose the live
  # turn is and until when (`holder:` for the caller to name her), no
  # round running, or her round turn closed. A reply where no round runs
  # spends nothing: the write starts the rounds.
  defp spend_turn(r, c) do
    {turn_id, live} = hers(r, c.thread, c.resident_id)

    cond do
      c.how not in ["posted", "skipped"] ->
        {:error, Error.new(:gaia_rounds_invalid, :gaia_rounds_spend_how)}

      is_nil(live) ->
        none_hers(r, c, Map.get(r.threads, c.thread))

      DateTime.compare(c.at, live.expires_at) != :lt ->
        {:error,
         Error.new(:gaia_rounds_not_your_turn, :gaia_rounds_spend_expired,
           thread: c.thread,
           turn_id: turn_id,
           named: "your round turn #{turn_id} closed at #{iso(live.expires_at)}"
         )}

      true ->
        r |> spend(c, turn_id, c.how) |> events()
    end
  end

  # No live token of hers: a reply where no round runs spends nothing;
  # anything else is refused, naming no round or whose turn it is.
  defp none_hers(r, c, t) do
    cond do
      running?(t) ->
        holder = Map.get(r.live, t.live)

        {:error,
         Error.new(:gaia_rounds_not_your_turn, :gaia_rounds_spend_not_yours,
           thread: c.thread,
           holder: holder.resident_id,
           until: holder.expires_at,
           named:
             "another resident holds the live turn in #{c.thread} until #{iso(holder.expires_at)}"
         )}

      c.how == "posted" ->
        []

      true ->
        {:error,
         Error.new(:gaia_rounds_not_your_turn, :gaia_rounds_spend_no_round,
           thread: c.thread,
           named: "no round is running in #{c.thread}"
         )}
    end
  end

  # A thread runs while it holds a live token (gaia#53): never begun (a
  # row made by an opt-out alone) or stopped, it does not.
  defp running?(nil), do: false
  defp running?(t), do: not t.stopped and is_binary(t.live)

  defp iso(%DateTime{} = at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  # Her live token on the thread: the round's when it is hers, else the
  # oldest single turn of hers there (gaia#65); `{nil, nil}` for none.
  defp hers(r, thread, resident_id) do
    t = Map.get(r.threads, thread)
    round = t && t.live && Map.get(r.live, t.live)

    if round && round.resident_id == resident_id do
      {t.live, round}
    else
      r.live
      |> Enum.filter(fn {_id, l} ->
        Map.get(l, :direct, false) and l.thread == thread and l.resident_id == resident_id
      end)
      |> Enum.min_by(fn {id, _l} -> String.to_integer(id) end, fn -> {nil, nil} end)
    end
  end

  defp end_turn(r, c) do
    cond do
      c.outcome not in ["empty", "expired", "void", "wake_failed"] ->
        {:error, Error.new(:gaia_rounds_invalid, :gaia_rounds_end_outcome)}

      # A failed wake carries its stage and reason (gaia#78), nothing else does.
      c.outcome == "wake_failed" != failed?(c.failed) ->
        {:error, Error.new(:gaia_rounds_invalid, :gaia_rounds_end_failed)}

      # Spent already, or never issued: nothing (a late job is a no-op).
      not Map.has_key?(r.live, c.turn_id) ->
        []

      # A flip to the sheet (gaia#75): the turn voided and its thread
      # stopped, issuing nothing; a member's post starts it again.
      c.outcome == "void" ->
        r |> void(c, c.turn_id) |> events()

      true ->
        r |> spend(c, c.turn_id, c.outcome, failed(c.failed)) |> events()
    end
  end

  # A failure's stage, kind and reason, string-keyed as the log keeps
  # them (gaia#78).
  defp failed?(%{} = f), do: failed(f) != nil
  defp failed?(_none), do: false

  defp failed(%{} = f) do
    f = Map.new(f, fn {k, v} -> {to_string(k), v} end)

    if f["stage"] in @stages and is_binary(f["reason"]),
      do: Map.take(f, ["stage", "kind", "reason"]),
      else: nil
  end

  defp failed(_none), do: nil

  defp void(r, c, turn_id) do
    live = Map.fetch!(r.live, turn_id)

    r =
      r
      |> Map.put(:id, r.id || c.id)
      |> emit(%Events.RoundTurnSpent{
        actor: c.actor,
        at: c.at,
        id: r.id || c.id,
        thread: live.thread,
        turn_id: turn_id,
        resident_id: live.resident_id,
        round: live.round,
        outcome: "void"
      })

    if Map.get(live, :direct, false),
      do: r,
      else:
        emit(r, %Events.RoundsStopped{
          actor: c.actor,
          at: c.at,
          id: r.id,
          thread: live.thread,
          round: live.round
        })
  end

  # A wake that ended after its window closed the turn (brain#149): once
  # per turn, and only for a turn the window ended; anything else (a
  # turn she spent, one never issued, a second report) is nothing.
  #
  # A failed wake (gaia#78) records its failure, nothing kept. When the
  # turn is still live past its window, its expiry and the late failure
  # are recorded together, before its round's end is decided, so the
  # failure is on the turn when it is.
  defp wake_late(r, c) do
    failed = failed(c.failed)
    live = Map.get(r.live, c.turn_id)

    cond do
      Map.has_key?(r.closed, c.turn_id) ->
        r |> late(c, failed) |> events()

      failed && live && DateTime.compare(c.at, live.expires_at) != :lt ->
        r =
          r
          |> Map.put(:id, r.id || c.id)
          |> spent(c, c.turn_id, "expired", nil)
          |> late(c, failed)

        if Map.get(live, :direct, false),
          do: events(r),
          else: r |> next_turn(c, live.thread) |> events()

      true ->
        []
    end
  end

  defp late(r, c, failed) do
    closed = Map.fetch!(r.closed, c.turn_id)
    kept = if is_nil(failed) and is_binary(c.kept) and String.trim(c.kept) != "", do: c.kept

    emit(r, %Events.RoundWakeEndedLate{
      actor: c.actor,
      at: c.at,
      id: r.id || c.id,
      thread: closed.thread,
      turn_id: c.turn_id,
      resident_id: closed.resident_id,
      round: closed.round,
      kept: kept,
      ref: if(is_nil(failed), do: c.ref),
      failed: failed
    })
  end

  # Her failed round turns stop counting, and a suspension ends
  # (gaia#78): each thread stopped `wakes_failed` with a failed turn of
  # hers in the round that stopped it starts again, her turn first (as
  # a mention orders it, gaia#59). Nothing when nothing counts.
  defp reset(_r, c) when c.how not in ["completed", "cleared"] or not is_binary(c.resident_id),
    do: {:error, Error.new(:gaia_rounds_invalid, :gaia_rounds_reset_shape)}

  defp reset(r, c) do
    suspended? = Map.has_key?(r.suspended, c.resident_id)

    cond do
      c.how == "cleared" and not suspended? ->
        {:error,
         Error.new(:gaia_rounds_not_suspended, :gaia_rounds_reset_not_suspended,
           resident_id: c.resident_id
         )}

      not suspended? and Map.get(r.failing, c.resident_id, 0) == 0 ->
        []

      true ->
        r
        |> Map.put(:id, r.id || c.id)
        |> emit(%Events.RoundFailuresReset{
          actor: c.actor,
          at: c.at,
          id: r.id || c.id,
          resident_id: c.resident_id,
          how: c.how,
          suspended: suspended?
        })
        |> restart_failed(c, suspended?)
        |> events()
    end
  end

  defp restart_failed(r, _c, false), do: r

  defp restart_failed(r, c, true) do
    who = c.resident_id

    r.threads
    |> Enum.filter(fn {_thread, t} ->
      t.stopped and Map.get(t, :stop_reason) == "wakes_failed" and
        MapSet.member?(Map.get(t, :failed, MapSet.new()), who)
    end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort()
    |> Enum.reduce(r, fn thread, r ->
      t = r.threads[thread]
      first = if MapSet.member?(t.optout, who), do: [], else: [who]
      begin_round(r, c, thread, nil, nil, first)
    end)
  end

  # Her kept answer posted, by her (brain#149): hers, kept and not
  # posted yet, each refused by its own check.
  defp kept_posted(r, c) do
    case Map.get(r.kept, c.turn_id) do
      nil ->
        {:error,
         Error.new(:gaia_rounds_no_kept_answer, :gaia_rounds_kept_none, turn_id: c.turn_id)}

      %{resident_id: owner} when owner != c.resident_id ->
        {:error,
         Error.new(:gaia_rounds_kept_not_hers, :gaia_rounds_kept_not_hers, turn_id: c.turn_id)}

      %{posted: number} when is_integer(number) ->
        {:error,
         Error.new(:gaia_rounds_kept_posted, :gaia_rounds_kept_posted,
           turn_id: c.turn_id,
           number: number
         )}

      kept ->
        [
          %Events.RoundKeptAnswerPosted{
            actor: c.actor,
            at: c.at,
            id: r.id || c.id,
            thread: kept.thread,
            turn_id: c.turn_id,
            resident_id: c.resident_id,
            number: c.number
          }
        ]
    end
  end

  defp opt_out(r, c) do
    t = Map.get(r.threads, c.thread) || new_thread(nil)

    if MapSet.member?(t.optout, c.resident_id) do
      []
    else
      out = %Events.RoundsOptedOut{
        actor: c.actor,
        at: c.at,
        id: c.id,
        thread: c.thread,
        resident_id: c.resident_id
      }

      r = apply(r, out)
      t = r.threads[c.thread]
      live = t.live && Map.get(r.live, t.live)

      # Out during her own turn: the turn ends with her going.
      r =
        if live && live.resident_id == c.resident_id,
          do: spend(r, c, t.live, "opted_out"),
          else: r

      [out | events(r)]
    end
  end

  defp opt_in(r, c) do
    t = Map.get(r.threads, c.thread)

    if t && MapSet.member?(t.optout, c.resident_id),
      do: %Events.RoundsOptedIn{
        actor: c.actor,
        at: c.at,
        id: c.id,
        thread: c.thread,
        resident_id: c.resident_id
      },
      else: []
  end

  # ---- the rounds, as events emitted and applied in turn ----

  # The events an execution emitted, in order (kept on the state while it
  # runs, so a step sees every step before it).
  defp events(r), do: Enum.reverse(Map.get(r, :emitted, []))

  defp emit(r, event) do
    r = apply(r, event)
    Map.update(r, :emitted, [event], &[event | &1])
  end

  defp begin_round(r, c, thread, starter, setup \\ nil, first \\ []) do
    t = Map.get(r.threads, thread) || new_thread(nil)
    setup = setup || %{residents: t.residents, timeout: t.timeout, ordering: t.ordering}
    t = Map.merge(t, setup)
    # A suspended resident is left out of every round's order, as a held
    # one is (gaia#78, agathos-daimon#51); a mention gives her no turn.
    members =
      Enum.reject(
        t.residents,
        &(MapSet.member?(t.optout, &1) or Map.has_key?(r.suspended, &1))
      )

    # Named by the post but opted out of the thread (gaia#60): a turn in
    # this round alone, first with the rest the post named.
    granted =
      Enum.filter(
        Enum.uniq(first),
        &(&1 in t.residents and MapSet.member?(t.optout, &1) and
            not Map.has_key?(r.suspended, &1))
      )

    started = %Events.RoundStarted{
      actor: c.actor,
      at: c.at,
      id: r.id || c.id,
      thread: thread,
      round: t.round + 1,
      order: mentioned_first(first, ordered(members, t, thread) ++ granted),
      had: List.wrap(starter),
      residents: t.residents,
      timeout: t.timeout,
      ordering: t.ordering
    }

    r |> emit(started) |> grant(c, thread, started.round, granted) |> next_turn(c, thread)
  end

  defp grant(r, _c, _thread, _round, []), do: r

  defp grant(r, c, thread, round, granted),
    do:
      emit(r, %Events.RoundTurnsGranted{
        actor: c.actor,
        at: c.at,
        id: r.id || c.id,
        thread: thread,
        round: round,
        residents: granted
      })

  # Whose turn can come: not had this round, and opted in, or granted a
  # turn in this round by a mention (gaia#60).
  # A resident suspended mid-round is passed over (gaia#78).
  defp due?(r, t, resident),
    do:
      not MapSet.member?(t.had, resident) and not Map.has_key?(r.suspended, resident) and
        (not MapSet.member?(t.optout, resident) or MapSet.member?(granted(t), resident))

  defp granted(t), do: Map.get(t, :granted, MapSet.new())

  # The next resident of the round whose turn is due (due?/2): her
  # token. None left: the round ends, into the next or into stopped.
  defp next_turn(r, c, thread) do
    t = r.threads[thread]

    case Enum.find(t.order, &due?(r, t, &1)) do
      nil ->
        if t.output,
          do: begin_round(r, c, thread, nil),
          else:
            emit(r, %Events.RoundsStopped{
              actor: c.actor,
              at: c.at,
              id: r.id,
              thread: thread,
              round: t.round,
              reason: stop_reason(t)
            })

      resident ->
        emit(r, %Events.RoundTurnIssued{
          actor: c.actor,
          at: c.at,
          id: r.id,
          thread: thread,
          turn_id: Integer.to_string(r.next_turn),
          resident_id: resident,
          round: t.round,
          expires_at: DateTime.add(c.at, t.timeout, :second)
        })
    end
  end

  # A round with no output stops (gaia#53): for its wakes failing when
  # no turn of it was silent (skipped, empty, opted out, or expired with
  # no late failure on it now) and at least one failed; else for silence
  # (gaia#78).
  defp stop_reason(t) do
    if not Map.get(t, :silent, false) and MapSet.size(Map.get(t, :expired, MapSet.new())) == 0 and
         MapSet.size(Map.get(t, :failed, MapSet.new())) > 0,
       do: "wakes_failed"
  end

  defp spend(r, c, turn_id, outcome, failed \\ nil) do
    live = Map.fetch!(r.live, turn_id)
    r = r |> Map.put(:id, r.id || c.id) |> spent(c, turn_id, outcome, failed)

    # A single turn moves no round on (gaia#65).
    if Map.get(live, :direct, false), do: r, else: next_turn(r, c, live.thread)
  end

  # The token spent, and a failed round turn counted toward her
  # suspension (gaia#78): `undelivered` and `after_start` only, never a
  # single turn's; the bound reached suspends her, once.
  defp spent(r, c, turn_id, outcome, failed) do
    live = Map.fetch!(r.live, turn_id)

    r
    |> emit(%Events.RoundTurnSpent{
      actor: c.actor,
      at: c.at,
      id: r.id || c.id,
      thread: live.thread,
      turn_id: turn_id,
      resident_id: live.resident_id,
      round: live.round,
      outcome: outcome,
      failed: failed
    })
    |> count_failure(c, live, turn_id, failed)
  end

  defp count_failure(r, _c, %{direct: true}, _turn_id, _failed), do: r
  defp count_failure(r, _c, _live, _turn_id, nil), do: r

  defp count_failure(r, c, live, turn_id, %{"stage" => stage}) when stage in @counting do
    who = live.resident_id
    failures = Map.get(r.failing, who, 0) + 1

    r =
      emit(r, %Events.RoundWakeFailureCounted{
        actor: c.actor,
        at: c.at,
        id: r.id,
        resident_id: who,
        turn_id: turn_id,
        failures: failures
      })

    if failures >= @suspend_at and not Map.has_key?(r.suspended, who),
      do:
        emit(r, %Events.RoundsResidentSuspended{
          actor: c.actor,
          at: c.at,
          id: r.id,
          resident_id: who,
          failures: failures
        }),
      else: r
  end

  defp count_failure(r, _c, _live, _turn_id, _declined), do: r

  # Least-recent post first (never posted, first of all), then by id;
  # most-recent the other way; random, a hash of the round, stable.
  defp ordered(members, t, thread) do
    case t.ordering do
      # As the start named them (gaia#64): the space's own order.
      "given" ->
        members

      "most_recent" ->
        Enum.sort_by(members, &{-at(t.last_post[&1]), &1})

      "random" ->
        Enum.sort_by(members, &:erlang.phash2({thread, t.round + 1, &1}))

      _least_recent ->
        Enum.sort_by(members, &{at(t.last_post[&1]), &1})
    end
  end

  # A post's @mentions go first in the round it starts (gaia#59; the
  # witness, 2026-11-19: "@mention still starts a round, just with the @ed
  # person going first"), in the order they were named; the rest follow
  # as the ordering has them. Never narrowed: whoever is not named keeps
  # a turn.
  defp mentioned_first([], order), do: order

  defp mentioned_first(first, order) do
    named = Enum.filter(Enum.uniq(first), &(&1 in order))
    named ++ (order -- named)
  end

  defp at(nil), do: 0
  defp at(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)

  defp new_thread(order),
    do: %{
      round: 0,
      order: [],
      had: MapSet.new(),
      granted: MapSet.new(),
      output: false,
      stopped: false,
      optout: MapSet.new(),
      live: nil,
      residents: [],
      timeout: 300,
      ordering: order || "least_recent",
      last_post: %{},
      silent: false,
      expired: MapSet.new(),
      failed: MapSet.new(),
      stop_reason: nil
    }

  defp put_thread(r, thread, t), do: %{r | threads: Map.put(r.threads, thread, t)}

  defp update_thread(r, thread, fun),
    do: put_thread(r, thread, fun.(Map.get(r.threads, thread) || new_thread(nil)))

  # ---- apply ----

  def apply(%__MODULE__{} = r, %Events.RoundStarted{} = e) do
    r = %{r | id: e.id}

    update_thread(r, e.thread, fn t ->
      %{
        t
        | round: e.round,
          order: e.order,
          residents: e.residents || t.residents,
          timeout: e.timeout || t.timeout,
          ordering: e.ordering || t.ordering,
          had: MapSet.new(e.had),
          granted: MapSet.new(),
          output: e.had != [],
          stopped: false,
          live: nil,
          silent: false,
          expired: MapSet.new(),
          failed: MapSet.new(),
          stop_reason: nil,
          last_post: Enum.reduce(e.had, t.last_post, &Map.put(&2, &1, e.at))
      }
    end)
  end

  def apply(%__MODULE__{} = r, %Events.RoundTurnIssued{} = e) do
    r = %{
      r
      | live:
          Map.put(r.live, e.turn_id, %{
            thread: e.thread,
            resident_id: e.resident_id,
            round: e.round,
            expires_at: e.expires_at
          }),
        next_turn: String.to_integer(e.turn_id) + 1
    }

    update_thread(r, e.thread, &%{&1 | live: e.turn_id})
  end

  def apply(%__MODULE__{} = r, %Events.DirectTurnIssued{} = e),
    do: %{
      r
      | id: r.id || e.id,
        live:
          Map.put(r.live, e.turn_id, %{
            thread: e.thread,
            resident_id: e.resident_id,
            round: 0,
            expires_at: e.expires_at,
            direct: true
          }),
        next_turn: String.to_integer(e.turn_id) + 1
    }

  def apply(%__MODULE__{} = r, %Events.RoundTurnSpent{} = e) do
    direct? = match?(%{direct: true}, Map.get(r.live, e.turn_id))
    r = %{r | live: Map.delete(r.live, e.turn_id)}

    r =
      if e.outcome == "expired",
        do: %{
          r
          | closed:
              Map.put(r.closed, e.turn_id, %{
                thread: e.thread,
                resident_id: e.resident_id,
                round: e.round
              })
        },
        else: r

    # A single turn's end touches no round (gaia#65).
    if direct?, do: r, else: spent_in_round(r, e)
  end

  def apply(%__MODULE__{} = r, %Events.RoundWakeEndedLate{} = e) do
    r = %{r | closed: Map.delete(r.closed, e.turn_id)}
    r = if e.failed, do: failed_late(r, e), else: r

    if e.kept,
      do: %{
        r
        | kept:
            Map.put(r.kept, e.turn_id, %{
              thread: e.thread,
              resident_id: e.resident_id,
              posted: nil
            })
      },
      else: r
  end

  # Posted, it stays on the record as posted, so a second post of it is
  # refused by name.
  def apply(%__MODULE__{} = r, %Events.RoundKeptAnswerPosted{} = e),
    do: %{r | kept: Map.update(r.kept, e.turn_id, %{posted: e.number}, &%{&1 | posted: e.number})}

  def apply(%__MODULE__{} = r, %Events.RoundTurnsGranted{} = e),
    do: update_thread(r, e.thread, &Map.put(&1, :granted, MapSet.new(e.residents || [])))

  def apply(%__MODULE__{} = r, %Events.RoundsStopped{} = e),
    do:
      update_thread(
        r,
        e.thread,
        &Map.merge(&1, %{stopped: true, live: nil, stop_reason: e.reason})
      )

  def apply(%__MODULE__{} = r, %Events.RoundWakeFailureCounted{} = e),
    do: %{r | id: r.id || e.id, failing: Map.put(r.failing, e.resident_id, e.failures)}

  def apply(%__MODULE__{} = r, %Events.RoundsResidentSuspended{} = e),
    do: %{r | suspended: Map.put(r.suspended, e.resident_id, e.at)}

  def apply(%__MODULE__{} = r, %Events.RoundFailuresReset{} = e),
    do: %{
      r
      | failing: Map.delete(r.failing, e.resident_id),
        suspended: Map.delete(r.suspended, e.resident_id)
    }

  def apply(%__MODULE__{} = r, %Events.RoundsOptedOut{} = e),
    do:
      update_thread(
        %{r | id: e.id},
        e.thread,
        &%{&1 | optout: MapSet.put(&1.optout, e.resident_id)}
      )

  def apply(%__MODULE__{} = r, %Events.RoundsOptedIn{} = e),
    do: update_thread(r, e.thread, &%{&1 | optout: MapSet.delete(&1.optout, e.resident_id)})

  defp spent_in_round(r, e) do
    update_thread(r, e.thread, fn t ->
      posted = e.outcome == "posted"

      t
      |> Map.merge(%{
        had: MapSet.put(t.had, e.resident_id),
        output: t.output or posted,
        live: if(t.live == e.turn_id, do: nil, else: t.live),
        last_post: if(posted, do: Map.put(t.last_post, e.resident_id, e.at), else: t.last_post)
      })
      |> heard(e)
    end)
  end

  # What the round's end reads (gaia#78): a silent turn, an expiry still
  # without a late failure, or a failed wake, who failed.
  defp heard(t, %{outcome: outcome}) when outcome in ["skipped", "empty", "opted_out"],
    do: Map.put(t, :silent, true)

  defp heard(t, %{outcome: "expired"} = e),
    do: Map.put(t, :expired, MapSet.put(Map.get(t, :expired, MapSet.new()), e.turn_id))

  defp heard(t, %{outcome: "wake_failed"} = e),
    do: Map.put(t, :failed, MapSet.put(Map.get(t, :failed, MapSet.new()), e.resident_id))

  defp heard(t, _posted_or_void), do: t

  # A late failure on an expired turn of the round still running (or
  # stopped by it) makes that turn round-neutral; one recorded after a
  # later round began changes nothing there (gaia#78).
  defp failed_late(r, e) do
    case Map.get(r.threads, e.thread) do
      %{round: round} = t when round == e.round ->
        expired = Map.get(t, :expired, MapSet.new())

        if MapSet.member?(expired, e.turn_id),
          do:
            put_thread(r, e.thread, %{
              t
              | expired: MapSet.delete(expired, e.turn_id),
                failed: MapSet.put(Map.get(t, :failed, MapSet.new()), e.resident_id)
            }),
          else: r

      _other ->
        r
    end
  end
end
