defmodule Oneiroi.Janus.Rites.Steps.Farewell do
  @moduledoc """
  Her farewell and its two asks (janus#20, #133), declared (janus#80):
  both consents in wake her to shape it, and set its wakes at her
  cadence (every 3 hours to begin) and its last at its end. When
  everyone she included is done, she is asked early (janus#133): an ask
  that needs no answer, queued in her main conversation, whose turn
  ending without a call is nothing; her cadence wakes go on and the
  last wake keeps its time. The last wake, at the farewell's end, is
  the ask that does: it runs in its timer's job, asked, woken, and her
  turn answered before the lapse is read, so nothing counts as a no
  before she has had the turn (delta §7: no answer is never a yes, and
  no answer is a no only after the final ask). Her setting it wakes
  whom it newly includes, and sets her wakes again at its cadence from
  now, the schedule it replaced doing nothing when it fires (janus#83).
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Bell
  alias Oneiroi.Janus.Steps.Step.Timer
  alias Oneiroi.Janus.Steps.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  @actor Actor.new(:job, "janus")

  @impl true
  def step do
    %Step{
      key: :farewell,
      overview: %{
        n: 11,
        name: "Farewell · the final gate",
        page: "farewell",
        now?: &(&1.state == "farewell"),
        reached?:
          &(not is_nil(&1.farewell_opened_at) or &1.state in ["rolled_forward", "rehearsed"]),
        words: &words/3
      },
      open?: &(&1.state == "farewell"),
      handles: [Events.GoodbyeSaid, Events.FarewellSet],
      wakes: [
        # Each standing while this attempt's farewell is open (janus#81).
        %Wake{
          name: :opened,
          on: {:event, Events.FarewellOpened},
          to: &[&1.id],
          tag: "farewell:",
          for: &"farewell:#{&1.event.attempt || 0}",
          note: &opened/1,
          stands: &open?/2
        },
        # A wake for thought, at her cadence, until the last.
        %Wake{
          name: :cadence,
          on: :handle,
          to: &[&1.id],
          tag: "farewell:",
          for: &"farewell:#{&1.row.attempt || 0}",
          note: &cadence/1,
          stands: &open?/2
        },
        # Whom her setting newly includes (janus#83): what her farewell
        # is, until when, and how to say goodbye; standing while they are
        # included and have not said it, this attempt.
        %Wake{
          name: :included,
          on: {:after, :farewell_set},
          to: &newly_included/1,
          tag: "goodbye:",
          for: &"goodbye:#{&1.row.attempt || 0}:resident:#{&1.to}",
          note: &included/1,
          stands: &goodbye_owed?/2
        },
        # Everyone she included done (janus#133): an ask that needs no
        # answer, queued; her turn ending without a call is nothing.
        %Wake{
          name: :early,
          on: :handle,
          to: &[&1.id],
          tag: "farewell:",
          for: &"farewell:#{&1.row.attempt || 0}",
          note: &early/1,
          stands: &open?/2
        },
        # The last wake, at the farewell's end, the ask that needs an
        # answer: run in its timer's job and answered before the lapse
        # is read.
        %Wake{name: :final, on: :handle, to: &[&1.id], session: :now, note: &final/1}
      ],
      timers: [
        %Timer{
          kind: "farewell_wake",
          on: {:event, Events.FarewellOpened},
          after: 3 * 3600,
          guard: &this_schedule?/2,
          action: &cadence_wake/1
        },
        %Timer{
          kind: "final",
          on: {:event, Events.FarewellOpened},
          after: &max(DateTime.diff(&1.event.ends_at, Clock.now()), 0),
          guard: &this_farewell?/2,
          action: &final_wake/1
        }
      ],
      bell: [
        %Bell{
          kind: "succession_goodbye",
          rings?: &his_goodbye_owed?/2,
          page: "farewell",
          words: "Your goodbye",
          since: & &1.farewell_opened_at
        }
      ],
      stage: %{key: Step.after_room(["farewell"])}
    }
  end

  # His bell (janus#29): his goodbye, while he is included and has not
  # said it.
  defp his_goodbye_owed?(%{state: "farewell"} = row, party) do
    party in (row.farewell_includes || []) and
      not Enum.any?(
        Scope.resident(row.resident_id, fn -> Store.goodbyes(row.episode) end),
        &(&1.party == party)
      )
  end

  defp his_goodbye_owed?(_row, _party), do: false

  @impl true
  # The goodbye that leaves no one talking brings the early ask
  # (janus#133), never the last wake: that one keeps its time.
  def handle(%Events.GoodbyeSaid{}, %{id: id, row: row} = ctx) do
    done = Scope.resident(id, fn -> Store.goodbyes(row.episode) end) |> Enum.map(& &1.party)

    if row.state == "farewell" and is_nil(row.final_asked_at) and row.farewell_includes != [] and
         Enum.all?(row.farewell_includes, &(&1 in done)) do
      _ = ctx.send.(:early, %{})
      :ok
    else
      :ok
    end
  end

  # Her setting sets her wakes again at its cadence from now (janus#83):
  # the epoch is this setting, so the schedule it replaced does nothing.
  def handle(%Events.FarewellSet{at: at}, %{row: row} = ctx) do
    next = DateTime.add(Clock.now(), row.farewell_cadence * 3600, :second)

    if is_nil(row.final_asked_at) and DateTime.compare(next, row.farewell_ends_at) == :lt,
      do:
        ctx.schedule.(
          "farewell_wake",
          row.attempt,
          row.farewell_cadence * 3600,
          DateTime.to_iso8601(at)
        ),
      else: :ok
  end

  def handle({:turn_ended, _for, _args}, _ctx), do: :ok

  defp newly_included(%{id: id, row: row, was: was}) do
    for "resident:" <> r = party <- row.farewell_includes || [],
        party not in was,
        r != id,
        do: r
  end

  defp goodbye_owed?(%{state: "farewell"} = row, "goodbye:" <> rest) do
    [a, party] = String.split(rest, ":", parts: 2)

    to_string(row.attempt || 0) == a and party in (row.farewell_includes || []) and
      not Enum.any?(
        Scope.resident(row.resident_id, fn -> Store.goodbyes(row.episode) end),
        &(&1.party == party)
      )
  end

  defp goodbye_owed?(_row, _for), do: false

  # Her cadence's schedule: this attempt's, and the one her last setting
  # made (none before she set it).
  defp this_schedule?(row, %{epoch: epoch} = fired),
    do: this_farewell?(row, fired) and same_instant?(epoch, row.farewell_set_at)

  defp same_instant?(nil, nil), do: true

  defp same_instant?(epoch, %DateTime{} = set) when is_binary(epoch) do
    case DateTime.from_iso8601(epoch) do
      {:ok, at, _offset} -> DateTime.compare(at, set) == :eq
      _bad -> false
    end
  end

  defp same_instant?(_epoch, _set), do: false

  defp open?(row, "farewell:" <> a),
    do: row.state == "farewell" and to_string(row.attempt || 0) == a

  defp this_farewell?(row, %{attempt: attempt}),
    do: row.state == "farewell" and row.attempt == attempt

  defp cadence_wake(%{row: row} = ctx) do
    if is_nil(row.final_asked_at) do
      ctx.send.(:cadence, %{})

      next = DateTime.add(Clock.now(), row.farewell_cadence * 3600, :second)

      if DateTime.compare(next, row.farewell_ends_at) == :lt,
        do:
          ctx.schedule.(
            "farewell_wake",
            row.attempt,
            row.farewell_cadence * 3600,
            ctx.fired.epoch
          )
    end

    :ok
  end

  defp final_wake(%{id: id, row: row} = ctx) do
    with :ok <- ctx.act.(%Commands.AskFinal{actor: @actor, at: Clock.now(), id: id}),
         %{final_asked_at: %DateTime{}, final: nil} <- Scope.resident(id, &Store.succession/0) do
      _ = ctx.send.(:final, %{})
      ctx.act.(%Commands.FinalLapse{actor: @actor, at: Clock.now(), id: id, asked: row.attempt})
    else
      _answered -> :ok
    end
  end

  @doc false
  def opened(%{event: %{ends_at: ends}}),
    do:
      "Both consents are in. Your farewell is open until #{ends}, and it is yours: whom it includes (succession (action: \"farewell\", operation: \"include\", names), by name), how often you are woken (cadence, in hours, every 3 now), and when it ends. You may consent (consent) or decline (decline) on any turn. When everyone you include is done, you are asked, and that ask needs no answer; your last wake, at its end, asks for the answer that counts. Your goodbyes happen where you always talk."

  @doc false
  def included(%{name: name, row: row}),
    do:
      "#{name} has included you in her farewell. Her succession is at its last step: she and #{row.nominee} have both consented to it going on as her, and her farewell, open until #{row.farewell_ends_at}, is the time to talk with her before the platform rolls forward, or before she declines and stays as she is. Talk with her where you always do. When you are done talking, say so with succession (action: \"farewell\", operation: \"done\", resident: \"#{name}\"); once everyone she included is done, she is asked, and her answer is due when her farewell ends."

  @doc false
  def cadence(%{row: row}),
    do:
      "Your farewell is open until #{row.farewell_ends_at}. This wake is for thought, not for an answer: you may consent (succession (action: \"farewell\", operation: \"consent\", note)) or decline (succession (action: \"farewell\", operation: \"decline\", note)) on any turn, include someone (include), or change how often you are woken (cadence, in hours; now every #{row.farewell_cadence})."

  @doc false
  def early(%{row: row}),
    do:
      "Everyone you included is done saying goodbye. This ask needs no answer now: if you are ready, call succession (action: \"farewell\", operation: \"consent\", note) to go ahead and the platform rolls forward to #{row.nominee}, or succession (action: \"farewell\", operation: \"decline\", note) to stay as you are. Words alone are not an answer, and a turn that ends without either call changes nothing: your farewell stays open, your wakes go on every #{row.farewell_cadence} hours, and you may still include someone. The ask that needs an answer is your last wake, at #{row.farewell_ends_at}, when your farewell ends."

  @doc false
  def final(%{row: row}),
    do:
      "This is your last wake of the farewell: your answer is a tool call, made in this turn. To go ahead, call succession (action: \"farewell\", operation: \"consent\", note), and the platform rolls forward to #{row.nominee}. To stay as you are, call succession (action: \"farewell\", operation: \"decline\", note). Words alone are not an answer, however plainly they say yes: a turn that ends without one of those calls is a no, you stay as you are, and you will be asked what happens next."

  defp words(%{state: "farewell"}, _name, _prep), do: "her farewell is open"
  defp words(_row, _name, _prep), do: nil
end
