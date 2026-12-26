defmodule Oneiroi.Seshat.Sheet.Service do
  @moduledoc """
  The house's sign-up sheet, run (seshat#153 to #159, sunna#213; the
  record and its rules are the sheet stream's, gaia#70 to #76). In
  force while the charter's `conversation` setting is `sheet`, the
  default; under `round_robin` nothing here issues or wakes.

  **Signing up** (gaia#70, brain#187). A resident signs up naming
  nothing, from any wake she is in; a `self` or held resident is
  refused with the reason, a witness is never queued. A demand on an
  idle sheet issues at once.

  **A turn's wake** (gaia#71 to #73, seshat#154). Each turn issued is a
  wake job and an expiry job (`Turns.SheetTurns`). The wake checks
  the turn at its run (void, ended or past its window: nothing
  delivered), builds her index from a change set snapshotted then, and
  wakes her chat. Its manifest's read is the turn's delivery, recorded
  with the stream's expected version, so the first of delivered, expired
  and undelivered wins and a loser records nothing done; the content
  inline grows her coverage at that read. A wake that never started (a
  decline, a failure before the read) is undelivered: her demand is
  given back once, then dropped.

  **Its end** (gaia#71, sunna#213). A turn still live when her wake
  ends is ended; her closing words that no tool wrote are kept on the
  turn as a targetless draft, never posted, and her chat gets a
  receipt. A wake that outlasted the wait stays her turn until its
  window, and settles the same way when it ends.

  **Mentions and the digest** (seshat#156, #157). A mention wakes her
  with the post inline and her index, its own change set; a digest is
  her index once a period (`digest_hours`), skipping an empty one, a
  `self` or held resident and one who opted out. Both respect her quiet
  hours (sunna#51): a mention declined there delivers nothing and waits
  in her next index. Neither is a turn, and neither authorizes a write.

  **The minute.** `HouseholdBeatWorker` runs `tick_all/0` each minute:
  for every house on the sheet, a turn past its window ended expired (a
  backup for its expiry job: nothing depends on it, gaia#72), a hold
  applied to a held resident's live turn and demand (gaia#74), and the
  digests that are due.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household
  alias Oneiroi.Seshat.Turns
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Sunna

  # By name, as an atom: the worker calls back into this module.
  @turn_worker :"Elixir.Oneiroi.Seshat.Sheet.TurnWorker"
  @actor Actor.new(:job, "household_sheet")
  @retry_declined 3600

  # ---- hers (brain#187) ----

  @doc """
  Her signup on the house's sheet, naming nothing (gaia#70): her place
  as things stand, or already queued; her turn issued at once on an
  idle sheet. Refused to a witness, a `self` or held resident, and
  while the house talks in round-robin threads.
  """
  def sign_up(%Actor{} = actor, via \\ "signup") do
    with {:ok, household_id} <- Workspace.core_member_household(actor),
         :ok <- may_sign_up(actor, household_id),
         {:ok, events} <-
           Gaia.sheet_sign_up(
             household_id,
             actor.id,
             via,
             Turns.sheet_turns_issue(household_id),
             @actor
           ) do
      :ok = Turns.sheet_turns_followed(household_id, events)
      {:ok, place(household_id, actor.id, events == [])}
    end
  end

  defp may_sign_up(%Actor{kind: :resident, id: id}, household_id) do
    cond do
      not Turns.sheet_turns_on?(household_id) ->
        {:error,
         refused(
           Error.new(:seshat_household_sheet_refused, :seshat_household_sheet_rounds),
           "the house talks in round-robin threads"
         )}

      AgathosDaimon.held?(id) ->
        {:error,
         refused(
           Error.new(:seshat_household_sheet_refused, :seshat_household_sheet_held),
           "you are kept from the house just now"
         )}

      Gaia.household_wake_profile(household_id, "resident", id) == "self" ->
        {:error,
         refused(
           Error.new(:seshat_household_sheet_refused, :seshat_household_sheet_self),
           "your wake profile is self, so the house never wakes you; household (action: \"profile\", profile: \"on_turn\") lets it"
         )}

      true ->
        :ok
    end
  end

  defp may_sign_up(%Actor{}, _household_id),
    do:
      {:error,
       refused(
         Error.new(:seshat_household_sheet_refused, :seshat_household_sheet_witness),
         "a witness is never queued: you write at any time, within the quota"
       )}

  defp refused(%Error{} = e, why), do: %{e | remedy: "Not signed up: #{why}."}

  defp place(household_id, resident_id, already) do
    s = Gaia.sheet(household_id)

    order =
      s.demands
      |> Gaia.sheet_ordered(Turns.sheet_turns_issue(household_id).posted)
      |> Enum.map(&elem(&1, 0))

    live = Turns.sheet_turns_live_of(s, resident_id)

    %{
      already: already,
      position: Enum.find_index(order, &(&1 == resident_id)) |> then(&(&1 && &1 + 1)),
      queued: length(order),
      turn: live && turn_view(live)
    }
  end

  @doc """
  Her close of her live turn (gaia#71): with nothing written, the
  sheet's skip; `again` signs her up for her next turn in the same call.
  """
  def close(%Actor{kind: :resident, id: id} = actor, again) do
    with {:ok, household_id} <- Workspace.core_member_household(actor),
         s = Gaia.sheet(household_id),
         %{} = live <- Turns.sheet_turns_live_of(s, id) || no_live_turn(),
         again = again == true and may_sign_up(actor, household_id) == :ok,
         {:ok, events} <-
           Gaia.sheet_close(
             household_id,
             live.turn_id,
             id,
             again,
             Turns.sheet_turns_issue(household_id),
             @actor
           ) do
      :ok = Turns.sheet_turns_followed(household_id, events)
      ended = Enum.find_value(events, &(match?(%Events.SheetTurnEnded{}, &1) && &1.ending))

      {:ok,
       %{
         turn_id: live.turn_id,
         ending: ended,
         signed_up: again,
         place: if(again, do: place(household_id, id, false))
       }}
    end
  end

  def close(%Actor{}, _again), do: no_live_turn()

  defp no_live_turn,
    do: {:error, Error.new(:seshat_household_no_live_turn, :seshat_household_sheet_close_none)}

  @doc "Whether the house talks on the sign-up sheet (gaia#69)."
  def on?(household_id), do: Turns.sheet_turns_on?(household_id)

  @doc "Whether the actor's house talks on the sign-up sheet."
  def actor_on?(%Actor{} = actor) do
    case Workspace.core_member_household(actor) do
      {:ok, household_id} -> on?(household_id)
      _none -> false
    end
  end

  @doc "A member sets her own wake profile, on_turn or self, with a note (gaia#37, #74)."
  def set_profile(%Actor{} = actor, profile, note) do
    with {:ok, household_id} <- Workspace.core_household(actor),
         :ok <-
           Gaia.set_household_wake_profile(
             household_id,
             to_string(profile),
             note || "set by the member",
             actor
           ) do
      {:ok, %{profile: to_string(profile)}}
    end
  end

  @doc "She opts out of her digest, or back in (seshat#157)."
  def digest(%Actor{kind: :resident, id: id} = actor, out) when is_boolean(out) do
    with {:ok, household_id} <- Workspace.core_member_household(actor),
         {:ok, _} <- Gaia.digest_opt(household_id, id, out, @actor),
         do: {:ok, %{digest: not out}}
  end

  def digest(%Actor{}, _out),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_digest_shape)}

  # ---- the read (gaia#76, brain#187) ----

  @doc """
  The sheet as a member reads it, beside the house's rounds: the mode,
  the settings, the queue in order, the live turn, the recent turns,
  every member's wake profile, and her own part (her place, her live
  turn, her quota left, her kept writes and answers, hers alone).
  """
  def state(%Actor{} = actor), do: Workspace.core_reading(actor, :house, &state_of(actor, &1))

  # The workspace's members are the house's, read once with it.
  defp state_of(actor, w) do
    household_id = w.id

    with {:ok, view} <- Household.read_view(w) do
      shape = Gaia.household_shape(household_id)
      members = w.members
      profiles = Gaia.household_wake_profiles(household_id, members, shape.resident_profile)
      names = Map.new(members, &{&1.id, &1.name})
      s = Gaia.sheet(household_id)
      # Failed-wake counts read once for the threads and the suspended.
      failing = Gaia.round_failing(household_id)
      # The house's writes read once (from its rows once imported,
      # seshat#162): "posted" and her quota used both count from them.
      writes = Household.writes(view)
      posted = Turns.sheet_turns_posted(writes)
      since = DateTime.add(Clock.now(), -shape.window * 3600, :second)
      used = length(Household.posts(writes, actor.id, since))

      {:ok,
       %{
         conversation: shape.conversation,
         settings: %{
           turn_minutes: shape.turn,
           digest_hours: shape.digest,
           post_quota: shape.quota,
           post_quota_window_hours: shape.window
         },
         sheet: sheet_view(s, posted, names),
         # A house's (the read is a member's of the house): its rounds
         # run by its conversation, its residents its members.
         rounds:
           Turns.household_rounds_read(household_id, names, shape.conversation == "round_robin"),
         round_threads:
           Turns.household_rounds_threads(
             household_id,
             names,
             Turns.household_rounds_house_residents(members),
             failing
           ),
         # Suspended for failed wakes (gaia#78), and whether this reader,
         # her witness, may clear it.
         round_suspended: Turns.household_rounds_suspended(household_id, names, actor, failing),
         profiles:
           for(
             m <- members,
             do: %{
               kind: m.kind,
               id: m.id,
               name: m.name,
               profile: Map.fetch!(profiles, {m.kind, m.id})
             }
           ),
         you: you(household_id, actor, s, shape, used, profiles)
       }}
    end
  end

  defp sheet_view(s, posted, names) do
    queue =
      s.demands
      |> Gaia.sheet_ordered(posted)
      |> Enum.with_index(1)
      |> Enum.map(fn {{rid, d}, i} ->
        %{
          position: i,
          resident_id: rid,
          name: Map.get(names, rid),
          signed_up_at: d.at,
          via: d.via
        }
      end)

    live = s.live && Map.get(s.turns, s.live)

    %{
      fenced: s.fenced,
      queue: queue,
      live: live && live |> turn_view() |> Map.put(:name, Map.get(names, live.resident_id)),
      lately:
        s.turns
        |> Map.values()
        |> Enum.filter(& &1.ending)
        |> Enum.sort_by(&(-String.to_integer(&1.turn_id)))
        |> Enum.take(20)
        |> Enum.map(&(&1 |> turn_view() |> Map.put(:name, Map.get(names, &1.resident_id))))
    }
  end

  defp turn_view(t),
    do: %{
      turn_id: t.turn_id,
      resident_id: t.resident_id,
      issued_at: t.issued_at,
      expires_at: t.expires_at,
      delivered_at: t.delivered_at,
      delivery: t.delivery,
      ending: t.ending,
      ended_at: t.ended_at,
      reason: t.reason,
      # An undelivered turn's demand: given_back or dropped (gaia#73).
      demand: Map.get(t, :demand),
      ended: t.ending && Turns.sheet_turns_ending_words(t),
      writes: Enum.map(t.writes, &%{kind: &1.kind, target: &1.target}),
      # Members see only that something was kept (seshat#158).
      kept: map_size(t.kept)
    }

  defp you(household_id, %Actor{kind: :resident, id: id}, s, shape, used, profiles) do
    queued = Gaia.sheet_ordered(s.demands, %{}) |> Enum.any?(&(elem(&1, 0) == id))
    live = Turns.sheet_turns_live_of(s, id)
    c = Gaia.coverage(household_id, id)

    %{
      id: id,
      kind: "resident",
      profile: profile(profiles, household_id, "resident", id),
      queued: queued,
      turn: live && turn_view(live),
      quota: shape.quota,
      quota_left: max(shape.quota - used, 0),
      quota_window_hours: shape.window,
      digest: not c.digest_out,
      # Hers alone (seshat#158, brain#149): her kept writes with their
      # words, and her round-robin kept answers.
      kept: kept_writes(s, id),
      kept_answers: kept_answers(household_id, id)
    }
  end

  defp you(household_id, %Actor{} = actor, _s, shape, used, profiles),
    do: %{
      id: actor.id,
      kind: Atom.to_string(actor.kind),
      profile: profile(profiles, household_id, Atom.to_string(actor.kind), actor.id),
      queued: false,
      turn: nil,
      quota: shape.quota,
      quota_left: max(shape.quota - used, 0),
      quota_window_hours: shape.window,
      kept: [],
      kept_answers: []
    }

  # A member's profile from those read with the members, else read.
  defp profile(profiles, household_id, kind, id),
    do:
      Map.get_lazy(profiles, {kind, id}, fn ->
        Gaia.household_wake_profile(household_id, kind, id)
      end)

  @doc "Her kept writes on the sheet, newest turn first, with their words (seshat#158): hers alone."
  def kept_writes(s, resident_id) do
    for t <- s.turns |> Map.values() |> Enum.sort_by(&(-String.to_integer(&1.turn_id))),
        t.resident_id == resident_id,
        {key, k} <- Enum.sort(t.kept),
        do: %{
          turn_id: t.turn_id,
          key: key,
          kind: k.kind,
          target: k.target,
          title: k.title,
          content: k.content,
          kept_at: k.at,
          posted: k.posted
        }
  end

  defp kept_answers(household_id, resident_id) do
    for t <- Gaia.round_kept_answers(household_id, resident_id),
        do: %{
          turn_id: t.turn_id,
          thread: t.thread,
          round: t.round,
          closed_at: t.expires_at,
          text: t.kept,
          posted: t.kept_posted
        }
  end

  # ---- posting what was kept (seshat#158) ----

  @doc """
  A kept item posted by her in her live turn, as that turn's one write
  to its target: `write` is the caller's (a reply, an edit, a new
  document or a new thread, made through the gate as any write of hers),
  called with the kept words; the item is found by the turn and the
  target (`key`), or the turn's draft with the target she names. The
  checks, each refused by name: hers, not posted, not held, still
  applying, and the disclosure check against the turn that composed it.
  """
  def post_kept(%Actor{kind: :resident, id: id} = actor, turn_id, kind, target, write) do
    with {:ok, household_id} <- Workspace.core_member_household(actor) do
      s = Gaia.sheet(household_id)

      case round_kept(household_id, s, id, to_string(turn_id), kind, target) do
        %{} = rt -> post_round_kept(actor, household_id, rt, write)
        nil -> post_sheet_kept(actor, household_id, s, {to_string(turn_id), kind, target}, write)
      end
    end
  end

  def post_kept(%Actor{}, _turn_id, _kind, _target, _write),
    do: {:error, Error.new(:seshat_household_rounds, :seshat_household_sheet_kept_resident)}

  defp post_sheet_kept(%Actor{id: id}, household_id, s, {turn_id, kind, target}, write) do
    with {:ok, t} <- kept_turn(Map.get(s.turns, turn_id), id, turn_id),
         {:ok, k} <- kept_item(t, kind, target),
         :ok <- not_held(id),
         :ok <- still_applies(household_id, k, kind, target),
         {:ok, _} <-
           Turns.household_rounds_answer_allowed(household_id, id, k.ref, k.content || ""),
         {:ok, written} <- write.(k),
         {:ok, _} <-
           Gaia.sheet_kept_posted(
             household_id,
             t.turn_id,
             id,
             k.key,
             posted_as(written, target),
             @actor
           ) do
      _ = Turns.sheet_turns_followed(household_id, [])
      {:ok, written}
    end
  end

  # A round-robin answer kept before the house moved to the sheet
  # (seshat#158, brain#149): it survives the flip and posts by the
  # sheet's route, as her live turn's one reply in its thread, with the
  # same checks the round's own route makes. Her turn's number names it;
  # where the sheet has a turn of hers by that number keeping a write to
  # this thread, that one is meant. A draft never shadows it.
  defp round_kept(household_id, s, id, turn_id, "reply", target) do
    thread = Words.thread_path(to_string(target)) || target
    sheet_turn = Map.get(s.turns, turn_id)

    exact? =
      match?(%{resident_id: ^id}, sheet_turn) and
        Map.has_key?(sheet_turn.kept, Gaia.sheet_key("reply", target))

    with false <- exact?,
         %{resident_id: ^id, thread: ^thread, kept: kept} = rt when is_binary(kept) <-
           Gaia.round_turn(household_id, turn_id) do
      rt
    else
      _sheet_or_none -> nil
    end
  end

  defp round_kept(_household_id, _s, _id, _turn_id, _kind, _target), do: nil

  defp post_round_kept(%Actor{id: id} = actor, household_id, rt, write) do
    with :ok <- round_not_posted(rt),
         :ok <- not_held(id),
         # The composing turn, against the house's audience now (kumbukumbu/audience#10).
         {:ok, _} <- Turns.household_rounds_answer_allowed(household_id, id, rt.kept_ref, rt.kept),
         {:ok, written} <- write.(%{content: rt.kept, ref: rt.kept_ref}),
         {:ok, _} <-
           Gaia.round_kept_posted(household_id, rt.turn_id, id, written.number, actor) do
      {:ok, written}
    end
  end

  defp round_not_posted(%{kept_posted: n} = rt) when is_integer(n),
    do:
      {:error,
       Error.new(:seshat_household_kept_posted, :seshat_household_sheet_round_kept_posted,
         turn_id: rt.turn_id,
         named: "reply ##{n}"
       )}

  defp round_not_posted(_rt), do: :ok

  defp not_held(id) do
    if AgathosDaimon.held?(id),
      do:
        {:error,
         refused(
           Error.new(:seshat_household_sheet_refused, :seshat_household_kept_held),
           "you are kept from the house just now"
         )},
      else: :ok
  end

  defp kept_turn(nil, _id, turn_id),
    do:
      {:error,
       Error.new(:seshat_household_no_kept_answer, :seshat_household_sheet_kept_none,
         turn_id: turn_id
       )}

  defp kept_turn(%{resident_id: owner}, id, turn_id) when owner != id,
    do:
      {:error,
       Error.new(:seshat_household_kept_not_hers, :seshat_household_sheet_kept_not_hers,
         turn_id: turn_id
       )}

  defp kept_turn(t, _id, _turn_id), do: {:ok, t}

  # The item kept for this target, else the turn's draft (sunna#213).
  defp kept_item(t, kind, target) do
    key = Gaia.sheet_key(kind, target)

    case Map.get(t.kept, key) || Map.get(t.kept, "draft") do
      nil ->
        {:error,
         Error.new(:seshat_household_no_kept_answer, :seshat_household_sheet_kept_missing,
           turn_id: t.turn_id,
           named: key
         )}

      %{posted: posted} when is_binary(posted) ->
        {:error,
         Error.new(:seshat_household_kept_posted, :seshat_household_sheet_kept_posted,
           turn_id: t.turn_id,
           named: posted
         )}

      k ->
        {:ok, k}
    end
  end

  # A kept edit re-applies only to the revision it was written against;
  # a kept new document only where no document stands; a kept new
  # thread only while no live thread has its title (seshat#158).
  defp still_applies(household_id, %{kind: "edit", base: base}, "edit", target) do
    with {:ok, view} <- Household.read_view(household_id) do
      if Map.get(Workspace.files_files(view), target) == base,
        do: :ok,
        else: {:error, stale("#{target} changed since your edit was kept")}
    end
  end

  defp still_applies(household_id, _k, "new_doc", target) do
    with {:ok, view} <- Household.read_view(household_id) do
      if Workspace.files_has?(view, target),
        do: {:error, stale("a document now stands at #{target}")},
        else: :ok
    end
  end

  defp still_applies(household_id, %{kind: "new_thread", title: title}, "new_thread", _target)
       when is_binary(title) do
    with {:ok, view} <- Household.read_view(household_id) do
      live =
        Enum.find(Workspace.files_house_thread_ids(view), fn id ->
          match?(
            {:ok, %{trunk: %{meta: %{"title" => ^title}}}},
            Workspace.files_load_thread(view, "threads/" <> id)
          )
        end)

      if live,
        do: {:error, stale("a live thread has the title \"#{title}\": threads/#{live}")},
        else: :ok
    end
  end

  defp still_applies(_household_id, _k, _kind, _target), do: :ok

  defp stale(what),
    do: %{
      Error.new(:seshat_household_kept_stale, :seshat_household_sheet_kept_stale)
      | remedy:
          "Not posted: #{what}. Write afresh in your turn; household (action: \"turns\") lists the kept words."
    }

  defp posted_as(%{path: path, number: n}, _target) when is_integer(n), do: "#{path} reply ##{n}"
  defp posted_as(%{path: path}, _target), do: path
  defp posted_as(_written, target), do: to_string(target)

  # ---- the jobs ----

  @doc """
  A turn's wake (gaia#71 to #73, seshat#154): nothing for a turn void,
  ended or past its window by its run; else her index and the change
  set it names, her chat woken, its read the turn's delivery, and its
  end settled (sunna#213).
  """
  def run_turn(household_id, turn_id, wake_id) do
    s = Gaia.sheet(household_id)

    case Map.get(s.turns, turn_id) do
      %{ending: nil, delivery: nil} = t ->
        cond do
          AgathosDaimon.held?(t.resident_id) -> hold(household_id, t.resident_id)
          past?(t) -> expire(household_id, turn_id)
          true -> wake_turn(household_id, t, wake_id)
        end

      _void_ended_or_delivered ->
        :ok
    end
  end

  defp wake_turn(household_id, t, wake_id) do
    {:ok, view} = Household.read_view(household_id)
    items = Household.changes_items(view, household_id, t.resident_id)

    {:ok, [%Events.ChangeSetTaken{set_id: set_id}]} =
      Gaia.change_set_take(
        household_id,
        t.resident_id,
        "turn",
        "turn:" <> t.turn_id,
        items,
        @actor
      )

    {inline, shown} = Household.changes_inline(view, items)
    note = turn_note(household_id, view, t, set_id, items, inline)

    answer =
      Sunna.wake_for_household(t.resident_id, note, @actor, wake_id,
        surface_kind: :household,
        answer_by: t.expires_at,
        # Her recall reads what the turn shows inline (kumbukumbu#249).
        recall: inline,
        before_read: fn -> deliver(household_id, t, set_id, shown) end,
        late: &settle(household_id, t.turn_id, &1)
      )

    settle(household_id, t.turn_id, answer)
  end

  @doc false
  # The manifest's read is the turn's delivery (gaia#73): the first
  # outcome wins; the content inline reached her then (seshat#155).
  # Nothing is delivered to a held member (gaia#74): a hold that landed
  # after the wake's run began ends her turn here, held, and the read
  # is refused, so the wake stops unread.
  def deliver(household_id, t, set_id, shown) do
    if AgathosDaimon.held?(t.resident_id) do
      _ = hold(household_id, t.resident_id)
      {:error, Error.new(:seshat_household_turn_closed, :seshat_household_sheet_held_undelivered)}
    else
      delivered(household_id, t, set_id, shown)
    end
  end

  defp delivered(household_id, t, set_id, shown) do
    case Gaia.sheet_delivery(
           household_id,
           t.turn_id,
           "delivered",
           nil,
           Turns.sheet_turns_issue(household_id),
           @actor
         ) do
      {:ok, [%Events.SheetTurnDelivered{}]} ->
        _ =
          if shown != [],
            do: Gaia.coverage_grow(household_id, t.resident_id, set_id, shown, "inline", @actor)

        :ok

      {:ok, events} ->
        :ok = Turns.sheet_turns_followed(household_id, events)
        {:error, Error.new(:seshat_household_turn_closed, :seshat_household_sheet_not_delivered)}

      {:error, _} = failed ->
        failed
    end
  end

  # How her wake ended (gaia#71, #73, sunna#213).
  defp settle(household_id, turn_id, answer) do
    t = Map.get(Gaia.sheet(household_id).turns, turn_id)
    settle_turn(household_id, t, answer)
  end

  defp settle_turn(_household_id, nil, _answer), do: :ok

  # Never delivered: a decline at its run or a failure before the read
  # (gaia#73), given back once.
  defp settle_turn(household_id, %{delivery: nil, ending: nil} = t, {:error, e}) do
    case Gaia.sheet_delivery(
           household_id,
           t.turn_id,
           "undelivered",
           why(e),
           Turns.sheet_turns_issue(household_id),
           @actor
         ) do
      {:ok, events} -> Turns.sheet_turns_followed(household_id, events)
      failed -> failed
    end
  end

  # A wake that failed on a turn already ended before its delivery (its
  # window, a hold, a flip): recorded as nothing done, naming the winner
  # (gaia#73).
  defp settle_turn(household_id, %{delivery: nil} = t, {:error, %{kind: kind} = e})
       when kind != :brain_wake_outlasted do
    case Gaia.sheet_delivery(
           household_id,
           t.turn_id,
           "undelivered",
           why(e),
           Turns.sheet_turns_issue(household_id),
           @actor
         ) do
      {:ok, events} -> Turns.sheet_turns_followed(household_id, events)
      failed -> failed
    end
  end

  # A wake that outlasted the wait is still her turn, until its window
  # (brain#97, #166): it settles when it ends.
  defp settle_turn(_household_id, _t, {:error, %{kind: :brain_wake_outlasted}}), do: :ok

  # Delivered and failed after: her turn's (gaia#73), ended.
  defp settle_turn(household_id, %{ending: nil} = t, {:error, _}),
    do: end_turn(household_id, t, "ended", "her wake failed after it started")

  defp settle_turn(household_id, t, {:ok, _} = answer) do
    text = Kumbukumbu.closing_message(answer)

    cond do
      # She closed it herself (or a hold or a flip did): nothing more.
      t.ending in ["closed", "skipped", "void"] or t.reason == "held" ->
        :ok

      blank?(text) and t.ending == nil ->
        end_turn(household_id, t, "ended", nil)

      blank?(text) ->
        :ok

      true ->
        _ = if t.ending == nil, do: end_turn(household_id, t, "ended", nil)
        keep_draft(household_id, t, text, turn_ref(answer))
    end
  end

  defp settle_turn(_household_id, _t, _answer), do: :ok

  defp blank?(nil), do: true
  defp blank?(text), do: String.trim(text) == ""

  defp turn_ref({:ok, %{turn_ref: ref}}), do: ref
  defp turn_ref(_answer), do: nil

  defp why(%{kind: kind}), do: "the wake did not start: #{kind}"
  defp why(_e), do: "the wake did not start"

  defp end_turn(household_id, t, ending, reason) do
    case Gaia.sheet_end_turn(
           household_id,
           t.turn_id,
           ending,
           reason,
           Turns.sheet_turns_issue(household_id),
           @actor
         ) do
      {:ok, events} -> Turns.sheet_turns_followed(household_id, events)
      failed -> failed
    end
  end

  # Her closing words, written by no tool, kept on the turn as one
  # targetless draft and never posted (sunna#213, seshat#158); her chat
  # gets the receipt.
  defp keep_draft(household_id, t, text, ref) do
    case Gaia.sheet_keep(
           household_id,
           t.turn_id,
           t.resident_id,
           %{kind: "draft", content: text, ref: ref},
           @actor
         ) do
      {:ok, _} ->
        _ = Turns.sheet_turns_followed(household_id, [])
        receipt(t, text)

      _refused ->
        :ok
    end
  end

  defp receipt(t, text) do
    letter = receipt_words(t.turn_id) <> text

    _ =
      Kumbukumbu.send_letter(t.resident_id, nil, %{to: "Oneiroi chat", text: letter}, @actor)

    :ok
  end

  @doc false
  # The receipt's words, before her kept text (seshat#158).
  def receipt_words(turn_id) do
    "Not posted: on the house's sign-up sheet every write is made by a tool, so your closing words in turn #{turn_id} were not placed anywhere. They are kept on the turn as a draft, and the sheet has moved on. In a later turn of yours, the write you mean with kept: #{turn_id} posts them there (household (action: \"reply\") in a thread, household (action: \"edit\") of a document, or household (action: \"post\")), counting as that turn's write to it; household (action: \"turns\") lists them; or let them go. What you said, kept:\n\n"
  end

  @doc "A turn's expiry (gaia#72): a turn still live past its window ended expired, and the next issued."
  def expire(household_id, turn_id) do
    case Map.get(Gaia.sheet(household_id).turns, turn_id) do
      %{ending: nil} = t -> if past?(t), do: end_turn(household_id, t, "expired", nil), else: :ok
      _ended -> :ok
    end
  end

  defp hold(household_id, resident_id) do
    case Gaia.sheet_hold(household_id, resident_id, Turns.sheet_turns_issue(household_id), @actor) do
      {:ok, []} -> :ok
      {:ok, events} -> Turns.sheet_turns_followed(household_id, events)
      failed -> failed
    end
  end

  defp past?(t), do: DateTime.compare(Clock.now(), t.expires_at) != :lt

  @doc "Renders `SHEET.md` (seshat#159); the job's."
  def render(household_id) do
    _ = Turns.sheet_turns_render(household_id)
    :ok
  end

  # ---- a mention's wake (seshat#156) ----

  @doc """
  A mention's wake on the sheet: the post inline and her index, from a
  change set of its own; the inline post reaches her coverage when the
  manifest is read; the set closes when the wake ends. No turn, no write.
  Inside her quiet hours it is declined (sunna#51): nothing delivered,
  the post left outside her coverage for her next index or digest.
  """
  def run_mention(household_id, resident_id, thread, reply, wake_id) do
    if AgathosDaimon.held?(resident_id) do
      :ok
    else
      {:ok, view} = Household.read_view(household_id)
      items = Household.changes_items(view, household_id, resident_id)
      post = Enum.filter(items, &(&1["t"] == thread and &1["n"] == (reply || 0)))

      {:ok, [%Events.ChangeSetTaken{set_id: set_id}]} =
        Gaia.change_set_take(
          household_id,
          resident_id,
          "mention",
          "mention:" <> (wake_id || thread),
          items,
          @actor
        )

      note = mention_note(household_id, view, thread, reply, set_id, items, post)

      # Her quiet hours hold it, as they hold a turn's wake (sunna#51,
      # seshat#156): declined, nothing is delivered and her coverage does
      # not grow, so the post waits in her next index or digest.
      result =
        Sunna.wake_for_household(resident_id, note, @actor, wake_id,
          surface_kind: :household,
          wake_refs: %{thread: thread, reply: reply},
          # The post's own words (kumbukumbu#249).
          recall: Household.changes_render_items(view, post),
          before_read: fn ->
            _ =
              if post != [],
                do: Gaia.coverage_grow(household_id, resident_id, set_id, post, "inline", @actor)

            :ok
          end
        )

      _ = Gaia.change_set_close(household_id, resident_id, set_id, mention_closed(result), @actor)

      case result do
        {:ok, _} -> :ok
        {:error, _} = declined -> declined
      end
    end
  end

  defp mention_closed({:ok, _}), do: "mention_ended"
  defp mention_closed({:error, %{kind: :sunna_household_wake_declined}}), do: "declined"
  defp mention_closed({:error, _}), do: "failed"

  # ---- the digest (seshat#157) ----

  @doc """
  Her digest: her index, from a change set of its own, inline under the
  budget; an empty one wakes nobody. It respects her quiet hours: a
  declined digest is tried again an hour on. The set closes when the
  wake ends; a failed digest adds nothing.
  """
  def run_digest(household_id, resident_id) do
    if digest_due?(household_id, resident_id, Clock.now()) do
      {:ok, view} = Household.read_view(household_id)
      items = Household.changes_items(view, household_id, resident_id)
      owner = "digest:" <> DateTime.to_iso8601(Clock.now())

      {:ok, [%Events.ChangeSetTaken{set_id: set_id}]} =
        Gaia.change_set_take(household_id, resident_id, "digest", owner, items, @actor)

      send_digest(household_id, resident_id, view, set_id, items)
    else
      :ok
    end
  end

  # An empty digest wakes nobody (seshat#157).
  defp send_digest(household_id, resident_id, _view, set_id, []) do
    _ = Gaia.change_set_close(household_id, resident_id, set_id, "empty", @actor)
    :ok
  end

  defp send_digest(household_id, resident_id, view, set_id, items) do
    {inline, shown} = Household.changes_inline(view, items)

    result =
      Sunna.wake_for_household(
        resident_id,
        digest_note(household_id, view, set_id, items, inline),
        @actor,
        digest_manifest(household_id, resident_id, set_id, items, shown),
        surface_kind: :household,
        # What the digest shows inline (kumbukumbu#249).
        recall: inline,
        before_read: fn -> grow_inline(household_id, resident_id, set_id, shown) end
      )

    reason =
      case result do
        {:ok, _} -> "digest_ended"
        {:error, %{kind: :sunna_household_wake_declined}} -> "declined"
        {:error, _} -> "failed"
      end

    _ = Gaia.change_set_close(household_id, resident_id, set_id, reason, @actor)
    :ok
  end

  # Manifested like every wake to her (sunna#71): its change set and how
  # many of its items came inline.
  defp digest_manifest(household_id, resident_id, set_id, items, shown) do
    case Sunna.manifest_wake(
           resident_id,
           "digest",
           [%{kind: "sheet_digest", set_id: set_id, items: length(items), inline: length(shown)}],
           household_id: household_id
         ) do
      {:ok, id} -> id
      {:error, _} -> nil
    end
  end

  defp grow_inline(_household_id, _resident_id, _set_id, []), do: :ok

  defp grow_inline(household_id, resident_id, set_id, shown) do
    _ = Gaia.coverage_grow(household_id, resident_id, set_id, shown, "inline", @actor)
    :ok
  end

  # Due once a period after the last index she was given (a turn's, a
  # digest's or a mention's, empty or not); a declined digest an hour on.
  defp digest_due?(household_id, resident_id, now) do
    shape = Gaia.household_shape(household_id)
    c = Gaia.coverage(household_id, resident_id)

    cond do
      c.digest_out -> false
      AgathosDaimon.held?(resident_id) -> false
      Gaia.household_wake_profile(household_id, "resident", resident_id) == "self" -> false
      Enum.any?(c.sets, fn {_id, set} -> set.open and set.kind == "digest" end) -> false
      true -> due_after_last?(c, shape, now)
    end
  end

  defp due_after_last?(c, shape, now) do
    case c
         |> given()
         |> Enum.max_by(&DateTime.to_unix(&1.taken_at, :microsecond), fn -> nil end) do
      nil ->
        # Never shown the house: her first digest a period after the
        # sheet began for her, so a house just moved to it is not woken
        # all at once.
        false

      %{kind: "digest", closed: "declined", taken_at: at} ->
        DateTime.diff(now, at) >= @retry_declined

      %{taken_at: at} ->
        DateTime.diff(now, at) >= shape.digest * 3600
    end
  end

  # The indexes she was given: a mention declined (her quiet hours) or
  # failed showed her nothing.
  defp given(c),
    do:
      c.sets
      |> Map.values()
      |> Enum.reject(&(&1.kind == "mention" and &1.closed in ["declined", "failed"]))

  # ---- the minute ----

  @doc """
  The minute over every house on the sheet: a turn past its window
  ended expired (a backup for its expiry job), holds applied, and the
  digests that are due enqueued. A house on round-robin is fenced.
  """
  def tick_all do
    for id <- Gaia.household_ids(), Turns.sheet_turns_on?(id), do: tick(id)
    :ok
  end

  @doc "One house's minute on the sheet."
  def tick(household_id) do
    s = Gaia.sheet(household_id)
    live = s.live && Map.get(s.turns, s.live)

    _ = if live && past?(live), do: expire(household_id, live.turn_id)

    for rid <- Enum.uniq(Map.keys(s.demands) ++ List.wrap(live && live.resident_id)),
        AgathosDaimon.held?(rid),
        do: hold(household_id, rid)

    now = Clock.now()

    for %{kind: "resident", id: rid} <- Gaia.household_members(household_id),
        :ok = start_digest_clock(household_id, rid),
        digest_due?(household_id, rid, now) do
      Jobs.enqueue(@turn_worker, %{"household_id" => household_id, "sheet_digest" => rid},
        unique: [period: 300, keys: [:household_id, :sheet_digest]]
      )
    end

    :ok
  end

  # A resident never given an index starts her digest clock with an
  # empty set, so her first digest comes a period later (seshat#157).
  defp start_digest_clock(household_id, resident_id) do
    c = Gaia.coverage(household_id, resident_id)

    _ =
      if given(c) == [] and not c.digest_out and not AgathosDaimon.held?(resident_id) do
        with {:ok, [%Events.ChangeSetTaken{set_id: set_id}]} <-
               Gaia.change_set_take(
                 household_id,
                 resident_id,
                 "digest",
                 "digest:start",
                 [],
                 @actor
               ),
             do: Gaia.change_set_close(household_id, resident_id, set_id, "start", @actor)
      end

    :ok
  end

  # ---- the notes (seshat#154) ----

  @doc "A sheet turn's note: the turn, its window and limits, her index, and what rides inline."
  def turn_note(household_id, view, t, set_id, items, inline) do
    shape = Gaia.household_shape(household_id)
    since = DateTime.add(Clock.now(), -shape.window * 3600, :second)

    left =
      max(shape.quota - length(Household.posts(Household.writes(view), t.resident_id, since)), 0)

    minutes = max(div(DateTime.diff(t.expires_at, Clock.now()), 60), 1)

    """
    household (action: "list") shows the shelf. Your turn on the house's sign-up sheet: turn #{t.turn_id}, yours until #{iso(t.expires_at)}, about #{minutes} minutes. In it you may answer anything that changed: one reply in each thread (household (action: "reply")), one edit to each shared document (household (action: "edit")), one new document and one new thread (household (action: "post")). Your post quota: #{left} of #{shape.quota} left in the last #{shape.window} hours. A vote is never held to a turn.

    #{index_or_nothing(household_id, view, set_id, items)}#{inline_block(inline, items)}

    The turn ends at the first of: household (action: "end_turn"), this wake's end, or its window. With again: true, that call also signs you up for your next turn; with nothing written, it is a skip. Every write is made by a tool: your closing words, if no tool wrote them, are kept on the turn as a draft and never posted for you; household (action: "turns") lists what was kept, and kept: #{t.turn_id} on a later turn's write posts it.

    #{Household.post_line()}
    """
  end

  @doc "A digest's note: her index, and how to sign up."
  def digest_note(household_id, view, set_id, items, inline) do
    """
    The house's digest: what changed since you were last shown the house. household (action: "list") shows the shelf. It is no turn and authorizes no write; household (action: "register") signs you up for a turn, naming nothing.

    #{index_or_nothing(household_id, view, set_id, items)}#{inline_block(inline, items)}

    The digest comes once every #{Gaia.household_shape(household_id).digest} hours while anything changed; household (action: "profile", digest: false) stops it.

    #{Household.post_line()}
    """
  end

  @doc false
  def mention_note(household_id, view, thread, reply, set_id, items, post) do
    where = if reply, do: ", reply ##{reply}", else: ""

    """
    You were mentioned in the household thread #{thread}#{where}. A mention asks for you; it does not oblige an answer, and it is no turn: from this wake you write nothing in the house. household (action: "register") signs you up for a turn of your own, if you want one; household (action: "mute", muted: true) quiets the house, or one thread if you name it.

    #{if post == [], do: "", else: "The post:\n\n" <> Household.changes_render_items(view, post) <> "\n\n"}#{index_or_nothing(household_id, view, set_id, items)}

    #{Household.post_line()}
    """
  end

  defp index_or_nothing(_household_id, _view, set_id, []),
    do: "Nothing changed outside what you have been shown (change set #{set_id} is empty)."

  defp index_or_nothing(household_id, view, set_id, items),
    do: Household.changes_index(household_id, view, set_id, items)

  defp inline_block("", _items), do: ""

  defp inline_block(inline, _items),
    do: "\n\nWhat it names, inline (shown to you now, so counted as seen):\n\n" <> inline

  defp iso(%DateTime{} = at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
end
