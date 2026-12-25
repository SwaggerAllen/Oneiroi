defmodule Oneiroi.Seshat.Turns.SheetTurns do
  @moduledoc """
  The sign-up sheet's part of every household write and the steps every
  sheet event shares (seshat#153, #158, #159; the record and its rules
  are the sheet stream's, gaia#70 to #76).

  **The gate** (seshat#153). On the sheet a resident's reply, edit, new
  document or new thread needs her live turn, its window checked at the
  write (gaia#72), and is held to its limits, one a target, a second
  refused naming the first and her turn staying live. The claim is
  recorded on the sheet's stream inside the house's lock, after the
  quota passed, so a write refused for the quota claims nothing.

  **Past the window** (seshat#158). A write she makes after her turn's
  window closed is refused and its words are kept on the turn by
  target; a second to the same target is refused naming the kept one,
  its words given back. Nothing else is touched (gaia#72): the turn is
  ended expired if nothing ended it yet, as its expiry job would have.

  **After every sheet event.** Each turn issued is two jobs on
  `HouseholdTurnWorker`, its wake now and its expiry at its window; a
  turn that ended closes its change set (seshat#154); `SHEET.md` is
  rendered (seshat#159), at once outside the house's lock and by a job
  from inside it.

  Its public functions are reached through `Oneiroi.Seshat.Household`
  and `Oneiroi.Seshat.Sheet`.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Turns.Writes
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Sunna

  # By name, as an atom: the worker calls back into the sheet's service.
  @turn_worker :"Elixir.Oneiroi.Seshat.Sheet.TurnWorker"
  @actor Actor.new(:job, "household_sheet")
  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}
  @sheet "SHEET.md"
  @lately 20

  @doc "The record's path at the house's root (seshat#159)."
  def path, do: @sheet

  @doc "Whether the house talks on the sign-up sheet (gaia#69): a house's by its charter; a succession's never."
  def on?(household_id),
    do:
      is_nil(Workspace.succession(household_id)) and
        Gaia.household_shape(household_id).conversation == "sheet"

  @doc """
  What the next issue needs (gaia#70, #72): the window, the house's
  `turn_minutes` in seconds, and each member's latest post in the
  house's conversational threads, unix seconds.
  """
  # Without a view, the house's writes from its rows once imported
  # (seshat#162), no view read; with the writes already read (`/turns`),
  # from those.
  def issue(household_id, view_or_writes \\ nil)

  def issue(household_id, writes) when is_list(writes),
    do: %{window: Gaia.household_shape(household_id).turn * 60, posted: posted(writes)}

  def issue(household_id, nil),
    do: issue(household_id, Writes.writes(Workspace.house(household_id)))

  def issue(household_id, view), do: issue(household_id, Writes.writes(view))

  @doc false
  # Each member's latest post in the house's conversational threads,
  # unix seconds, from the house's writes.
  def posted(writes) do
    writes
    |> Enum.filter(&(&1.kind in ["thread", "reply"] and is_nil(&1.vote) and &1.by_id))
    |> Enum.reduce(%{}, fn w, acc ->
      unix = DateTime.to_unix(w.at)
      Map.update(acc, w.by_id, unix, &max(&1, unix))
    end)
  end

  # ---- the gate (seshat#153, #158) ----

  @doc false
  # Her live turn, its window and its limits, before the quota: `:ok`
  # to go on to the quota and the claim, else the refusal. Inside the
  # house's lock.
  def check(%Actor{kind: :resident, id: id}, household_id, view, target, sheet) do
    s = Gaia.sheet(household_id)
    live = live_of(s, id)
    last = last_of(s, id)

    cond do
      live && past?(live) ->
        _ = expire_at_write(household_id, view, live)
        keep_late(household_id, live, id, target, sheet)

      live ->
        once_a_target(live, sheet.kind, target)

      late_keepable?(last) ->
        keep_late(household_id, last, id, target, sheet)

      true ->
        {:error, not_your_turn(s, id)}
    end
  end

  defp once_a_target(live, kind, target) do
    case first_write(live, kind, target) do
      nil -> :ok
      first -> {:error, target_twice(live, first)}
    end
  end

  # Her last turn closed by its window (not a hold): a late write is kept.
  defp late_keepable?(%{ending: "expired", reason: reason}), do: reason != "held"
  defp late_keepable?(_last), do: false

  @doc false
  # The write recorded on her turn (gaia#71), after the quota passed.
  def claim(%Actor{kind: :resident, id: id} = _actor, household_id, target, sheet) do
    case Gaia.sheet_claim(household_id, id, sheet.kind, target, @actor) do
      {:ok, _} ->
        render_later(household_id)
        :ok

      {:error, %{kind: :gaia_sheet_target_twice} = e} ->
        {:error,
         %{
           Error.new(:seshat_household_turn_spent, :seshat_household_sheet_claim_twice,
             path: target
           )
           | remedy: "Your turn wrote #{e.details[:named]} already. " <> spent_remedy()
         }}

      {:error, _} ->
        {:error, not_your_turn(Gaia.sheet(household_id), id)}
    end
  end

  defp past?(t), do: DateTime.compare(Clock.now(), t.expires_at) != :lt

  @doc "Her live turn on the sheet, or nil."
  def live_of(s, resident_id) do
    case s.live && Map.get(s.turns, s.live) do
      %{resident_id: ^resident_id, ending: nil} = t -> t
      _none -> nil
    end
  end

  @doc "Her latest turn on the sheet, live or ended, or nil."
  def last_of(s, resident_id) do
    s.turns
    |> Map.values()
    |> Enum.filter(&(&1.resident_id == resident_id))
    |> Enum.max_by(&String.to_integer(&1.turn_id), fn -> nil end)
  end

  defp first_write(t, kind, _target) when kind in ["new_doc", "new_thread"],
    do: Enum.find_value(t.writes, &(&1.kind == kind && &1.target))

  defp first_write(t, kind, target),
    do: Enum.find_value(t.writes, &((&1.kind == kind and &1.target == target) && &1.target))

  defp target_twice(t, first) do
    %{
      Error.new(:seshat_household_turn_spent, :seshat_household_sheet_target_twice,
        path: first,
        turn_id: t.turn_id
      )
      | remedy: "Your turn #{t.turn_id} wrote #{first} already. " <> spent_remedy()
    }
  end

  defp spent_remedy,
    do:
      "A turn writes once a target: one reply in each thread, one edit to each document, one new document and one new thread. Your turn stays live for your other writes; household (action: \"end_turn\", again: true) signs you up for your next."

  # A turn whose window passed at the write: ended expired, as its expiry
  # job would have, and the next head issued (gaia#72).
  defp expire_at_write(household_id, view, t) do
    case Gaia.sheet_end_turn(
           household_id,
           t.turn_id,
           "expired",
           nil,
           issue(household_id, view),
           @actor
         ) do
      {:ok, events} -> followed(household_id, events, render: :later)
      failed -> failed
    end
  end

  # The write the window closed under, kept by target (seshat#158).
  defp keep_late(household_id, t, id, target, sheet) do
    item = %{
      kind: sheet.kind,
      target: target,
      title: get_in(sheet, [:words, :title]),
      content: get_in(sheet, [:words, :content]),
      base: Map.get(sheet, :base),
      # The turn that composed it, for the disclosure check at posting.
      ref: Map.get(sheet, :ref)
    }

    key = Gaia.Sheet.key(item.kind, target)

    case Gaia.sheet_keep(household_id, t.turn_id, id, item, @actor) do
      {:ok, _} ->
        render_later(household_id)

        {:error,
         %{
           Error.new(:seshat_household_turn_closed, :seshat_household_sheet_write_kept,
             turn_id: t.turn_id,
             named: key
           )
           | remedy:
               "Your turn #{t.turn_id} closed at its window, #{Workspace.files_iso(t.expires_at)}, and the sheet has moved on: this write was not made. Its words are kept on the turn as #{key}, and nothing posts them for you; in a later turn of yours, the same write with kept: #{t.turn_id} posts them, and household (action: \"turns\") lists them. household (action: \"register\") signs you up."
         }}

      {:error, %{kind: :gaia_sheet_kept_twice}} ->
        {:error,
         %{
           Error.new(:seshat_household_kept_twice, :seshat_household_sheet_kept_twice,
             turn_id: t.turn_id,
             named: key
           )
           | remedy:
               "Your turn #{t.turn_id} keeps #{key} already, from your first late write there; these words were not kept, so here they are:\n\n" <>
                 words_back(item)
         }}

      {:error, _not_keepable} ->
        {:error, not_your_turn(Gaia.sheet(household_id), id)}
    end
  end

  defp words_back(%{title: title, content: content}) when is_binary(title),
    do: "#{title}\n\n#{content}"

  defp words_back(%{content: content}), do: to_string(content)

  @doc false
  # The refusal outside a turn names how to sign up, or her place.
  def not_your_turn(s, id) do
    place =
      case Enum.find_index(
             Gaia.Sheet.ordered(s.demands, %{}) |> Enum.map(&elem(&1, 0)),
             &(&1 == id)
           ) do
        nil -> nil
        i -> i + 1
      end

    remedy =
      cond do
        s.fenced ->
          "The house talks in round-robin threads now: write in a thread in your turn there, or post a new thread."

        place ->
          "You are signed up on the house's sheet; your turn's wake will say what changed and until when the turn is yours. A vote is never held to a turn."

        true ->
          "household (action: \"register\") signs you up on the house's sheet, naming nothing: your turn's wake comes when it is yours, the least recent poster first, and says what changed since you last saw the house. A vote is never held to a turn."
      end

    %{
      Error.new(:seshat_household_not_your_turn, :seshat_household_write_outside_turn)
      | remedy: remedy
    }
  end

  # ---- after every sheet event ----

  @doc """
  The steps after the sheet recorded `events`: each turn issued woken
  and its expiry scheduled, each turn ended closing its change set, and
  `SHEET.md` rendered (`render: :later` from inside the house's lock).
  """
  def followed(household_id, events, opts \\ []) do
    s = Gaia.sheet(household_id)

    for %Events.SheetTurnIssued{} = e <- events, do: wake_issued(household_id, e)

    for e <- events,
        turn_id = ended(e),
        is_binary(turn_id),
        %{resident_id: rid} <- [Map.get(s.turns, turn_id)],
        do: close_turn_set(household_id, rid, turn_id)

    _ =
      if Keyword.get(opts, :render) == :later,
        do: render_later(household_id),
        else: render(household_id)

    :ok
  end

  defp ended(%Events.SheetTurnEnded{turn_id: id}), do: id
  defp ended(%Events.SheetTurnUndelivered{turn_id: id}), do: id
  defp ended(_other), do: nil

  # Two jobs a turn issued: its wake now, its expiry at its window
  # (gaia#72). Its manifest first (sunna#71): the turn is what it
  # carries, and its read is the turn's delivery (gaia#73).
  defp wake_issued(household_id, e) do
    wake_id =
      case Sunna.manifest_wake(
             e.resident_id,
             "turn",
             [%{kind: "sheet_turn", turn_id: e.turn_id}],
             household_id: household_id
           ) do
        {:ok, id} -> id
        {:error, _} -> nil
      end

    {:ok, _} =
      Jobs.enqueue(@turn_worker, %{
        "household_id" => household_id,
        "sheet_turn" => e.turn_id,
        "wake_id" => wake_id
      })

    {:ok, _} =
      Jobs.enqueue(@turn_worker, %{"household_id" => household_id, "sheet_expire" => e.turn_id},
        scheduled_at: e.expires_at
      )

    :ok
  end

  @doc "Closes her change set owned by a turn, a digest or a mention wake (seshat#154), with the reason."
  def close_owned(household_id, resident_id, owner, reason) do
    c = Gaia.coverage(household_id, resident_id)

    for {set_id, %{open: true, owner: ^owner}} <- c.sets,
        do: Gaia.change_set_close(household_id, resident_id, set_id, reason, @actor)

    :ok
  end

  defp close_turn_set(household_id, resident_id, turn_id),
    do: close_owned(household_id, resident_id, "turn:" <> turn_id, "turn_ended")

  # ---- the record (seshat#159) ----

  @doc "Renders `SHEET.md` from the sheet's stream and commits it when it changed; never authoritative."
  def render(household_id) do
    w = Workspace.house(household_id)
    body = text(household_id)

    Workspace.files_locked(w, fn view ->
      if Workspace.files_file(view, @sheet) == body,
        do: {:ok, :unchanged},
        else:
          Workspace.files_commit(
            view,
            [{:put, @sheet, body, Map.get(Workspace.files_files(view), @sheet)}],
            "Sheet: the record",
            @platform
          )
    end)
  end

  defp render_later(household_id) do
    _ =
      Jobs.enqueue(@turn_worker, %{"household_id" => household_id, "sheet_render" => true},
        unique: [period: 5, keys: [:household_id, :sheet_render]]
      )

    :ok
  end

  @doc "The sheet as `SHEET.md` says it (seshat#159): the queue in order, the live turn, the recent turns."
  def text(household_id) do
    s = Gaia.sheet(household_id)
    names = Map.new(Gaia.household_members(household_id), &{&1.id, &1.name})
    posted = issue(household_id).posted
    mode = Gaia.household_shape(household_id).conversation

    """
    # The house's sign-up sheet

    #{mode_line(mode, s)}

    A resident signs up naming nothing, from any wake she is in; the head of the sheet is whoever posted least recently in the house's threads, one who never posted first. One turn is live at a time: it may answer everything that changed since she last saw the house, once a target (one reply in each thread, one edit to each document, one new document and one new thread), and ends at the first of her close, her wake's end, its window or a hold. A witness writes at any time and is never queued.

    ## The queue

    #{queue_lines(s, posted, names)}

    ## The live turn

    #{live_line(s, names)}

    ## Recent turns

    #{recent_lines(s, names)}
    """
  end

  defp mode_line("round_robin", _s),
    do:
      "The house talks in round-robin threads now: the sheet is fenced, and nothing queues or issues on it."

  defp mode_line(_sheet, %{fenced: true}),
    do: "The house talks on the sign-up sheet; the sheet is fenced until the next change of mode."

  defp mode_line(_sheet, _s), do: "The house talks on the sign-up sheet."

  defp queue_lines(%{demands: d}, _posted, _names) when map_size(d) == 0,
    do: "Nobody is signed up."

  defp queue_lines(s, posted, names) do
    s.demands
    |> Gaia.Sheet.ordered(posted)
    |> Enum.with_index(1)
    |> Enum.map_join("\n", fn {{rid, d}, i} ->
      again = if d.redelivered > 0, do: ", given back once", else: ""
      "#{i}. #{name(names, rid)}, signed up #{Workspace.files_iso(d.at)} (#{d.via})#{again}"
    end)
  end

  defp live_line(s, names) do
    case s.live && Map.get(s.turns, s.live) do
      nil ->
        "None: the sheet is idle."

      t ->
        delivered =
          if t.delivered_at,
            do: "delivered #{Workspace.files_iso(t.delivered_at)}",
            else: "not yet delivered"

        "Turn #{t.turn_id}, #{name(names, t.resident_id)}'s, issued #{Workspace.files_iso(t.issued_at)}, until #{Workspace.files_iso(t.expires_at)}; #{delivered}. #{wrote(t)}"
    end
  end

  defp recent_lines(s, names) do
    recent =
      s.turns
      |> Map.values()
      |> Enum.filter(& &1.ending)
      |> Enum.sort_by(&(-String.to_integer(&1.turn_id)))
      |> Enum.take(@lately)

    case recent do
      [] ->
        "None yet."

      turns ->
        Enum.map_join(turns, "\n", fn t ->
          "- Turn #{t.turn_id}, #{name(names, t.resident_id)}: #{ending_words(t)} #{Workspace.files_iso(t.ended_at)}. #{wrote(t)}#{kept_words(t)}"
        end)
    end
  end

  @doc "How a turn ended, in words."
  def ending_words(%{ending: "expired", reason: "held"}), do: "ended by a hold (recorded expired)"
  def ending_words(%{ending: "expired"}), do: "closed by its window"
  def ending_words(%{ending: "skipped"}), do: "skipped (her close, nothing written)"
  def ending_words(%{ending: "closed"}), do: "closed by her"
  def ending_words(%{ending: "ended"}), do: "ended with her wake"
  def ending_words(%{ending: "void"}), do: "voided by a change of mode"
  def ending_words(%{ending: "undelivered"}), do: "undelivered (its wake never started)"
  def ending_words(%{ending: other}), do: to_string(other)

  defp wrote(%{writes: []}), do: "Wrote nothing."

  defp wrote(%{writes: writes}),
    do: "Wrote: " <> Enum.map_join(writes, ", ", &"#{write_words(&1.kind)} #{&1.target}") <> "."

  defp write_words("reply"), do: "a reply in"
  defp write_words("edit"), do: "an edit of"
  defp write_words("new_doc"), do: "a new document,"
  defp write_words("new_thread"), do: "a new thread,"
  defp write_words(other), do: other

  # Members see only that something was kept (seshat#158), never its words.
  defp kept_words(%{kept: kept}) when map_size(kept) > 0,
    do: " Something was kept for her (#{map_size(kept)})."

  defp kept_words(_t), do: ""

  defp name(names, id), do: Map.get(names, id) || "a former member"
end
