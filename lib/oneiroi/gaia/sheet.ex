defmodule Oneiroi.Gaia.Sheet do
  @moduledoc """
  A house's sign-up sheet (gaia#70 to #75), on `sheet-<household id>`:
  the conversation setting's `sheet` arm, which replaced the beats.

  **One sheet a house** (gaia#70). An always-open queue of demands, no
  period, window or close. A resident holds at most one queued demand and
  at most one live turn; a second signup while one is queued is the same
  demand. The head is the demand whose resident posted least recently in
  the house's conversational threads, one who never posted first, ties
  by signup time, then by id; so the order is total and nobody waits for
  ever behind later demands. One live turn a house: a demand on an idle
  sheet issues at once, else the end of the live turn issues the next.

  **A turn** (gaia#71, #72). Issuing mints a turn with an id of its own
  and a window counted from now. It authorizes one reply a thread, one
  edit a document, one new document and one new thread (`ClaimSheetWrite`,
  a second refused naming the first), and ends at the first of her close,
  her wake's end, its window, a hold or a flip.

  **One delivery outcome a turn** (gaia#73): delivered, expired or
  undelivered, whichever records first; a later attempt is recorded as
  nothing done, naming the winner. An undelivered turn's demand is given
  back to its place once, the count on the stream; a second failure drops
  it.

  **Kept writes** (seshat#158). A write the window closed under is kept
  by target, one a target a turn, and posted only by her later.

  **Fenced** (gaia#75). A flip to round-robin voids the live turn and
  cancels every demand; while fenced nothing queues or issues.

  Pure: every instant, the window and the order's inputs arrive on the
  command. The service and its reads are `Oneiroi.Gaia.Sheets`.
  """

  import Kernel, except: [apply: 2]

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events

  @type t :: %__MODULE__{}

  defstruct id: nil,
            demands: %{},
            next_demand: 1,
            next_turn: 1,
            live: nil,
            turns: %{},
            fenced: false,
            # The demand each turn was issued from, kept to give it back
            # to its place (gaia#73).
            issued_from: %{},
            # Within one command alone: the events recorded so far.
            pending: []

  @kinds ~w(reply edit new_doc new_thread)

  # ---- execute ----

  def execute(%__MODULE__{} = s, %Commands.SignUpOnSheet{} = c), do: sign_up(s, c)
  def execute(%__MODULE__{} = s, %Commands.CloseSheetTurn{} = c), do: close(s, c)
  def execute(%__MODULE__{} = s, %Commands.EndSheetTurn{} = c), do: end_turn(s, c)
  def execute(%__MODULE__{} = s, %Commands.RecordSheetDelivery{} = c), do: delivery(s, c)
  def execute(%__MODULE__{} = s, %Commands.ApplySheetHold{} = c), do: hold(s, c)
  def execute(%__MODULE__{} = s, %Commands.ClaimSheetWrite{} = c), do: claim(s, c)
  def execute(%__MODULE__{} = s, %Commands.KeepSheetWrite{} = c), do: keep(s, c)
  def execute(%__MODULE__{} = s, %Commands.MarkSheetKeptPosted{} = c), do: kept_posted(s, c)
  def execute(%__MODULE__{} = s, %Commands.FenceSheet{} = c), do: fence(s, c)

  # A signup names nothing (gaia#70). Queued already: the same demand,
  # nothing recorded. During her own live turn it queues as her next.
  defp sign_up(s, c) do
    cond do
      not is_binary(c.resident_id) ->
        {:error, Error.new(:gaia_sheet_invalid, :gaia_sheet_signup_shape)}

      s.fenced ->
        {:error, Error.new(:gaia_sheet_fenced, :gaia_sheet_signup_fenced)}

      Map.has_key?(s.demands, c.resident_id) ->
        []

      true ->
        s |> queue(c, c.resident_id, c.via || "signup") |> issued(c)
    end
  end

  # Her close (gaia#71): with no write in the turn, a skip. `again` signs
  # her up for her next in the same call. A close past the window is
  # refused; the window's expiry ends the turn.
  defp close(s, c) do
    t = Map.get(s.turns, c.turn_id)

    cond do
      not hers?(t, c.resident_id) ->
        {:error, Error.new(:gaia_sheet_no_turn, :gaia_sheet_close_not_hers, turn_id: c.turn_id)}

      t.ending != nil ->
        {:error,
         Error.new(:gaia_sheet_turn_ended, :gaia_sheet_close_ended,
           turn_id: c.turn_id,
           named: t.ending
         )}

      past?(c.at, t) ->
        {:error,
         Error.new(:gaia_sheet_window_closed, :gaia_sheet_close_window,
           turn_id: c.turn_id,
           until: t.expires_at
         )}

      true ->
        ending = if t.writes == [], do: "skipped", else: "closed"
        ended = ended(s, c, t, ending, nil)

        if again?(s, c),
          do: ended |> queue(c, c.resident_id, "again") |> issued(c),
          else: issued(ended, c)
    end
  end

  # The platform's ends (gaia#71, #73, #75): her wake's end, its window
  # or a void (a hold is `ApplySheetHold`). A turn ended already takes no second end;
  # an expiry on a turn whose delivery outcome is recorded otherwise is
  # nothing done, naming the winner.
  defp end_turn(s, c) do
    t = Map.get(s.turns, c.turn_id)

    cond do
      c.ending not in ~w(ended expired void) ->
        {:error, Error.new(:gaia_sheet_invalid, :gaia_sheet_end_ending)}

      is_nil(t) ->
        []

      t.ending != nil and c.ending == "expired" ->
        nothing_done(s, c, t, "expired")

      t.ending != nil ->
        []

      c.ending == "expired" and not past?(c.at, t) ->
        []

      true ->
        s |> ended(c, t, c.ending, c.reason) |> issued(c)
    end
  end

  # The delivery outcome (gaia#73): the first to record wins.
  defp delivery(s, c) do
    t = Map.get(s.turns, c.turn_id)

    cond do
      c.outcome not in ~w(delivered undelivered) ->
        {:error, Error.new(:gaia_sheet_invalid, :gaia_sheet_delivery_outcome)}

      is_nil(t) ->
        []

      t.delivery != nil or t.ending != nil ->
        nothing_done(s, c, t, c.outcome)

      # Past its window before it was delivered: the expiry is its outcome,
      # and the attempt is nothing done (a wake late behind her backlog,
      # or one that failed only after the window, is hers as an expiry).
      past?(c.at, t) ->
        s
        |> ended(c, t, "expired", nil)
        |> nothing(c, t, c.outcome, "expired")
        |> issued(c)

      c.outcome == "delivered" ->
        s
        |> record(%Events.SheetTurnDelivered{
          actor: c.actor,
          at: c.at,
          id: s.id || c.id,
          turn_id: t.turn_id
        })
        |> events()

      true ->
        s |> undelivered(c, t) |> issued(c)
    end
  end

  # Voided, and its demand given back once, else dropped (gaia#73).
  defp undelivered(s, c, t) do
    id = s.id || c.id

    s =
      record(s, %Events.SheetTurnUndelivered{
        actor: c.actor,
        at: c.at,
        id: id,
        turn_id: t.turn_id,
        reason: c.reason
      })

    if t.redelivered < 1 do
      record(s, %Events.SheetDemandRedelivered{
        actor: c.actor,
        at: c.at,
        id: id,
        demand_id: t.demand_id,
        turn_id: t.turn_id,
        resident_id: t.resident_id,
        count: t.redelivered + 1
      })
    else
      record(s, %Events.SheetDemandDropped{
        actor: c.actor,
        at: c.at,
        id: id,
        demand_id: t.demand_id,
        turn_id: t.turn_id,
        resident_id: t.resident_id,
        reason:
          "its turn was undelivered again after one redelivery: #{c.reason || "the wake failed"}"
      })
    end
  end

  # A hold (gaia#74): her live turn ends at once, recorded expired with
  # the reason held, her queued demand is cancelled, and the next head
  # issues.
  defp hold(s, c) do
    live = s.live && Map.get(s.turns, s.live)
    s = %{s | id: s.id || c.id}

    s =
      if live && live.resident_id == c.resident_id,
        do: ended(s, c, live, "expired", "held"),
        else: s

    s =
      case Map.get(s.demands, c.resident_id) do
        nil -> s
        d -> cancel(s, c, c.resident_id, d, "held")
      end

    issued(s, c)
  end

  # A write in her live turn (gaia#71): hers, inside its window, once a
  # target; one new document and one new thread a turn.
  defp claim(s, c) do
    t = s.live && Map.get(s.turns, s.live)

    cond do
      c.kind not in @kinds or not is_binary(c.target) ->
        {:error, Error.new(:gaia_sheet_invalid, :gaia_sheet_claim_shape)}

      not hers?(t, c.resident_id) ->
        {:error, Error.new(:gaia_sheet_no_turn, :gaia_sheet_claim_no_turn)}

      past?(c.at, t) ->
        {:error,
         Error.new(:gaia_sheet_window_closed, :gaia_sheet_claim_window,
           turn_id: t.turn_id,
           until: t.expires_at
         )}

      first = first_write(t, c.kind, c.target) ->
        {:error,
         Error.new(:gaia_sheet_target_twice, :gaia_sheet_claim_twice,
           turn_id: t.turn_id,
           named: first
         )}

      true ->
        [
          %Events.SheetTurnWrote{
            actor: c.actor,
            at: c.at,
            id: s.id || c.id,
            turn_id: t.turn_id,
            kind: c.kind,
            target: c.target
          }
        ]
    end
  end

  defp hers?(nil, _resident_id), do: false
  defp hers?(t, resident_id), do: t.resident_id == resident_id

  # `again` on her close queues her next, unless fenced or queued already.
  defp again?(s, c),
    do: c.again == true and not s.fenced and not Map.has_key?(s.demands, c.resident_id)

  # The first write the turn already made of this kind to this target: a
  # reply in the thread, an edit of the document; any new document; any
  # new thread.
  defp first_write(t, kind, _target) when kind in ["new_doc", "new_thread"],
    do: Enum.find_value(t.writes, &(&1.kind == kind && &1.target))

  defp first_write(t, kind, target),
    do: Enum.find_value(t.writes, &((&1.kind == kind and &1.target == target) && &1.target))

  # A write the window closed under, kept (seshat#158): on her turn ended
  # by its window, one a target; a second to it refused naming the kept.
  defp keep(s, c) do
    t = Map.get(s.turns, c.turn_id)
    key = key(c.kind, c.target)

    cond do
      c.kind not in ["draft" | @kinds] ->
        {:error, Error.new(:gaia_sheet_invalid, :gaia_sheet_keep_shape)}

      is_nil(t) or t.resident_id != c.resident_id ->
        {:error, Error.new(:gaia_sheet_no_turn, :gaia_sheet_keep_not_hers, turn_id: c.turn_id)}

      not keepable?(t, c.kind) ->
        {:error,
         Error.new(:gaia_sheet_turn_ended, :gaia_sheet_keep_not_closed,
           turn_id: c.turn_id,
           named: t.ending || "live"
         )}

      Map.has_key?(t.kept, key) ->
        {:error,
         Error.new(:gaia_sheet_kept_twice, :gaia_sheet_keep_twice,
           turn_id: t.turn_id,
           named: key
         )}

      true ->
        [
          %Events.SheetWriteKept{
            actor: c.actor,
            at: c.at,
            id: s.id || c.id,
            turn_id: t.turn_id,
            resident_id: t.resident_id,
            key: key,
            kind: c.kind,
            target: c.target,
            title: c.title,
            content: c.content,
            ref: c.ref,
            base: c.base
          }
        ]
    end
  end

  # A late write keeps only on a turn its window closed; her closing words
  # (a draft, sunna#213) on a turn her wake ended or the window closed.
  defp keepable?(%{reason: "held"}, _kind), do: false
  defp keepable?(t, "draft"), do: t.ending in ["ended", "expired"]
  defp keepable?(t, _kind), do: t.ending == "expired"

  @doc "The key a kept item goes by: one a target, the new thread and the draft one a turn."
  def key("new_thread", _target), do: "new_thread"
  def key("draft", _target), do: "draft"
  def key(kind, target), do: "#{kind}:#{target}"

  defp kept_posted(s, c) do
    t = Map.get(s.turns, c.turn_id)
    k = t && Map.get(t.kept, c.key)

    cond do
      is_nil(k) ->
        {:error, Error.new(:gaia_sheet_no_kept, :gaia_sheet_posted_none, turn_id: c.turn_id)}

      t.resident_id != c.resident_id ->
        {:error,
         Error.new(:gaia_sheet_kept_not_hers, :gaia_sheet_posted_not_hers, turn_id: c.turn_id)}

      k.posted != nil ->
        {:error,
         Error.new(:gaia_sheet_kept_posted, :gaia_sheet_posted_twice,
           turn_id: c.turn_id,
           named: k.posted
         )}

      true ->
        [
          %Events.SheetKeptPosted{
            actor: c.actor,
            at: c.at,
            id: s.id || c.id,
            turn_id: c.turn_id,
            resident_id: c.resident_id,
            key: c.key,
            posted_as: c.posted_as
          }
        ]
    end
  end

  # A flip (gaia#75): fenced, the live turn void and every demand
  # cancelled, each recorded; open again, nothing more.
  defp fence(s, %{fenced: true} = c) do
    if s.fenced do
      []
    else
      s = %{s | id: s.id || c.id}
      live = s.live && Map.get(s.turns, s.live)
      s = if live, do: ended(s, c, live, "void", "the house's conversation changed"), else: s

      s =
        Enum.reduce(Enum.sort(s.demands), s, fn {rid, d}, acc ->
          cancel(acc, c, rid, d, "flip")
        end)

      s
      |> record(%Events.SheetFenced{
        actor: c.actor,
        at: c.at,
        id: s.id,
        fenced: true,
        note: c.note
      })
      |> events()
    end
  end

  defp fence(s, c) do
    if s.fenced,
      do: [
        %Events.SheetFenced{
          actor: c.actor,
          at: c.at,
          id: s.id || c.id,
          fenced: false,
          note: c.note
        }
      ],
      else: []
  end

  # ---- the steps every command shares ----

  # Events recorded so far ride on the state's `:pending`, applied as
  # they go, so a later step reads what an earlier one changed.
  defp record(s, event) do
    s = apply(s, event)
    %{s | pending: [event | s.pending]}
  end

  defp events(s), do: Enum.reverse(s.pending)

  defp queue(s, c, resident_id, via) do
    record(s, %Events.SheetDemandQueued{
      actor: c.actor,
      at: c.at,
      id: s.id || c.id,
      resident_id: resident_id,
      demand_id: Integer.to_string(s.next_demand),
      via: via
    })
  end

  defp cancel(s, c, resident_id, d, reason) do
    record(s, %Events.SheetDemandCancelled{
      actor: c.actor,
      at: c.at,
      id: s.id || c.id,
      resident_id: resident_id,
      demand_id: d.demand_id,
      reason: reason
    })
  end

  defp ended(s, c, t, ending, reason) do
    record(s, %Events.SheetTurnEnded{
      actor: c.actor,
      at: c.at,
      id: s.id || c.id,
      turn_id: t.turn_id,
      ending: ending,
      reason: reason
    })
  end

  defp nothing(s, c, t, attempted, winner) do
    record(s, %Events.SheetNothingDone{
      actor: c.actor,
      at: c.at,
      id: s.id || c.id,
      turn_id: t.turn_id,
      attempted: attempted,
      winner: winner
    })
  end

  defp nothing_done(s, c, t, attempted),
    do: s |> nothing(c, t, attempted, winner(t)) |> events()

  # What a turn's outcome is, for a later attempt to name: its delivery,
  # else how it ended.
  defp winner(%{delivery: "undelivered"}), do: "undelivered"
  defp winner(%{ending: "expired", delivery: nil}), do: "expired"
  defp winner(%{delivery: "delivered", ending: nil}), do: "delivered"
  defp winner(%{ending: ending}) when is_binary(ending), do: ending
  defp winner(%{delivery: delivery}), do: delivery

  # The next head issued when the sheet is idle (gaia#70), then every
  # event recorded.
  defp issued(s, c) do
    s
    |> issue(c)
    |> events()
  end

  defp issue(%{fenced: true} = s, _c), do: s
  defp issue(%{live: live} = s, _c) when is_binary(live), do: s
  defp issue(%{demands: demands} = s, _c) when map_size(demands) == 0, do: s

  defp issue(s, c) do
    {resident_id, d} = head(s.demands, c.posted || %{})

    record(s, %Events.SheetTurnIssued{
      actor: c.actor,
      at: c.at,
      id: s.id || c.id,
      turn_id: Integer.to_string(s.next_turn),
      resident_id: resident_id,
      demand_id: d.demand_id,
      expires_at: DateTime.add(c.at, window(c), :second),
      redelivered: d.redelivered
    })
  end

  defp window(%{window: w}) when is_integer(w) and w > 0, do: w
  defp window(_c), do: 300

  @doc """
  The sheet's head (gaia#70): least-recent poster first, one who never
  posted first of all, then the earliest signup, then the resident's id.
  `posted` maps a resident's id to her latest post, unix seconds or nil.
  """
  def head(demands, posted),
    do: Enum.min_by(demands, fn {rid, d} -> order_key(rid, d, posted) end)

  @doc "The demands in the order they would issue (gaia#70)."
  def ordered(demands, posted),
    do: Enum.sort_by(demands, fn {rid, d} -> order_key(rid, d, posted) end)

  defp order_key(rid, d, posted) do
    last =
      case Map.get(posted, rid) do
        n when is_integer(n) -> {1, n}
        _never -> {0, 0}
      end

    {last, DateTime.to_unix(d.at, :microsecond), rid}
  end

  defp past?(at, t), do: DateTime.compare(at, t.expires_at) != :lt

  # ---- apply ----

  def apply(%__MODULE__{} = s, %Events.SheetDemandQueued{} = e),
    do: %{
      s
      | id: e.id,
        demands:
          Map.put(s.demands, e.resident_id, %{
            demand_id: e.demand_id,
            at: e.at,
            via: e.via,
            redelivered: 0
          }),
        next_demand: s.next_demand + 1
    }

  def apply(%__MODULE__{} = s, %Events.SheetDemandCancelled{} = e),
    do: %{s | demands: Map.delete(s.demands, e.resident_id)}

  def apply(%__MODULE__{} = s, %Events.SheetTurnIssued{} = e) do
    d = Map.get(s.demands, e.resident_id)

    turn = %{
      turn_id: e.turn_id,
      resident_id: e.resident_id,
      demand_id: e.demand_id,
      signed_up_at: d && d.at,
      issued_at: e.at,
      expires_at: e.expires_at,
      redelivered: e.redelivered || 0,
      delivery: nil,
      delivered_at: nil,
      ending: nil,
      ended_at: nil,
      reason: nil,
      writes: [],
      kept: %{},
      nothing: [],
      # An undelivered turn's demand: given back to its place, or dropped
      # (gaia#73).
      demand: nil
    }

    %{
      s
      | id: e.id,
        live: e.turn_id,
        next_turn: s.next_turn + 1,
        demands: Map.delete(s.demands, e.resident_id),
        turns: Map.put(s.turns, e.turn_id, turn),
        issued_from: Map.put(s.issued_from, e.turn_id, d)
    }
  end

  def apply(%__MODULE__{} = s, %Events.SheetTurnDelivered{} = e),
    do: turn(s, e.turn_id, &%{&1 | delivery: "delivered", delivered_at: e.at})

  def apply(%__MODULE__{} = s, %Events.SheetTurnUndelivered{} = e) do
    s
    |> turn(
      e.turn_id,
      &%{&1 | delivery: "undelivered", ending: "undelivered", ended_at: e.at, reason: e.reason}
    )
    |> idle(e.turn_id)
  end

  def apply(%__MODULE__{} = s, %Events.SheetDemandRedelivered{} = e) do
    t = Map.get(s.turns, e.turn_id)
    from = Map.get(s.issued_from, e.turn_id)

    demand = %{
      demand_id: e.demand_id,
      at: (from && from.at) || (t && t.signed_up_at) || e.at,
      via: (from && from.via) || "signup",
      redelivered: e.count
    }

    %{s | demands: Map.put(s.demands, e.resident_id, demand)}
    |> turn(e.turn_id, &Map.put(&1, :demand, "given_back"))
  end

  def apply(%__MODULE__{} = s, %Events.SheetDemandDropped{} = e),
    do: turn(s, e.turn_id, &Map.put(&1, :demand, "dropped"))

  def apply(%__MODULE__{} = s, %Events.SheetTurnWrote{} = e),
    do: turn(s, e.turn_id, &%{&1 | writes: &1.writes ++ [%{kind: e.kind, target: e.target}]})

  def apply(%__MODULE__{} = s, %Events.SheetTurnEnded{} = e) do
    s
    |> turn(e.turn_id, fn t ->
      delivery = if e.ending == "expired" and is_nil(t.delivery), do: "expired", else: t.delivery
      %{t | ending: e.ending, ended_at: e.at, reason: e.reason, delivery: delivery}
    end)
    |> idle(e.turn_id)
  end

  def apply(%__MODULE__{} = s, %Events.SheetNothingDone{} = e),
    do:
      turn(
        s,
        e.turn_id,
        &%{&1 | nothing: &1.nothing ++ [%{attempted: e.attempted, winner: e.winner, at: e.at}]}
      )

  def apply(%__MODULE__{} = s, %Events.SheetWriteKept{} = e),
    do:
      turn(s, e.turn_id, fn t ->
        kept = %{
          key: e.key,
          kind: e.kind,
          target: e.target,
          title: e.title,
          content: e.content,
          ref: e.ref,
          base: e.base,
          at: e.at,
          posted: nil
        }

        %{t | kept: Map.put(t.kept, e.key, kept)}
      end)

  def apply(%__MODULE__{} = s, %Events.SheetKeptPosted{} = e),
    do:
      turn(s, e.turn_id, fn t ->
        %{t | kept: Map.update!(t.kept, e.key, &%{&1 | posted: e.posted_as})}
      end)

  def apply(%__MODULE__{} = s, %Events.SheetFenced{} = e), do: %{s | id: e.id, fenced: e.fenced}

  defp turn(s, turn_id, fun) do
    case Map.get(s.turns, turn_id) do
      nil -> s
      t -> %{s | turns: Map.put(s.turns, turn_id, fun.(t))}
    end
  end

  defp idle(%{live: live} = s, turn_id) when live == turn_id, do: %{s | live: nil}
  defp idle(s, _turn_id), do: s
end
