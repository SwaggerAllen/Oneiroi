defmodule Oneiroi.Janus.Rites.Steps.Room do
  @moduledoc """
  The panel's room (janus#16, #61 to #64), declared (janus#80): the
  judges other than her, in the house's round robin, its turns issued
  by the aggregate. A turn issued wakes its judge and sets its window,
  the house's turn length; a turn whose wake ends unspent ends with it.
  A draft every judge endorses wakes each resident judge to rest; a
  judge resting wakes the others still in it. Her ask to call it closed
  at fifty minutes and hourly after, the silence that starts a round,
  and the close ten minutes after she calls it are its timers. Never
  hers to enter.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Bell
  alias Oneiroi.Janus.Steps.Step.Timer
  alias Oneiroi.Janus.Steps.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Workspace
  alias Oneiroi.Scope

  @actor Actor.new(:job, "janus")
  @silence_seconds 10 * 60
  @ask_first_seconds 50 * 60
  @ask_every_seconds 60 * 60

  @impl true
  def step do
    %Step{
      key: :room,
      overview: %{
        n: 8,
        name: "Deliberation",
        page: "deliberation",
        now?: &(&1.state == "deliberating"),
        reached?: &(not is_nil(&1.deliberation_opened_at)),
        words: &words/3
      },
      open?: &(&1.state == "deliberating"),
      thread: "deliberation",
      wakes: [
        # A turn issued (janus#63, the house's round robin): her wake,
        # standing while the turn is still the room's live one.
        %Wake{
          name: :room_turn,
          on: {:event, Events.RoomTurnIssued},
          to: &resident(&1.event.party),
          tag: "room_turn:",
          for: &"room_turn:#{&1.event.turn}",
          note: &room_turn/1,
          stands: fn row, "room_turn:" <> n ->
            row.state == "deliberating" and is_integer(row.room_turn) and
              Integer.to_string(row.room_turn) == n
          end
        },
        # A draft every judge in the room endorses (the witness,
        # 2026-11-29): each resident judge is woken to rest her case, the
        # rest of all of them being what closes the room on it.
        %Wake{
          name: :endorsed,
          on: {:event, Events.Endorsed},
          to: &unanimous/1,
          note: &endorsed/1
        },
        # A judge resting her case wakes the others in the room (the
        # witness, 2026-11-29): the room closes when every judge rests,
        # and each should know who has. Not when that rest closed it: the
        # close is its own news.
        %Wake{
          name: :rested,
          on: {:event, Events.RoomPosted},
          to: &rested_to/1,
          note: &rested/1
        },
        # A correction wakes the others in the room as a rest does
        # (janus#121): each resident judge still in it but its author,
        # told it is a correction and of what. A judge whose turn the
        # correction's restart issued is woken by that turn, which
        # names the correction, and not twice.
        %Wake{
          name: :corrected,
          on: {:event, Events.RoomCorrected},
          to: &corrected_to/1,
          note: &corrected/1
        },
        # Her ask, at fifty minutes and hourly after (janus#16).
        %Wake{name: :ask_close, on: :handle, to: &[&1.id], note: &ask_close/1}
      ],
      timers: [
        # The silence timer runs from the room's opening, and restarts a
        # stopped room (janus#63); a round's turns wake the judges one by
        # one.
        %Timer{
          kind: "silence",
          on: {:event, Events.RoundStarted},
          when: &(&1.event.reason == "initial"),
          after: @silence_seconds,
          guard: &deliberating?/2,
          action: &silence/1
        },
        %Timer{
          kind: "ask_close",
          on: {:event, Events.DeliberationOpened},
          after: @ask_first_seconds,
          guard: &deliberating?/2,
          action: &ask_again/1
        },
        # A turn she lets lapse ends when its wake ends unspent, or at
        # its window, the house's turn length.
        %Timer{
          kind: "room_turn",
          on: {:event, Events.RoomTurnIssued},
          when: &(resident(&1.event.party) != []),
          attempt: & &1.event.turn,
          after: &turn_seconds(&1.id),
          guard: &deliberating?/2,
          action: &end_turn(&1, &1.fired.attempt, "expired")
        },
        %Timer{
          kind: "close",
          on: {:event, Events.CloseCalled},
          after: &max(DateTime.diff(&1.event.closes_at, Clock.now()), 0),
          guard: &deliberating?/2,
          action: &close/1
        }
      ],
      bell: [
        %Bell{
          kind: "succession_room",
          rings?: &room_bell?/2,
          page: "deliberation/thread",
          words: "The room is open",
          since: & &1.deliberation_opened_at
        }
      ],
      stage: %{
        key: fn
          %{state: "deliberating"} -> "room"
          _row -> nil
        end
      }
    }
  end

  # His bell in the room (janus#29, #85): never a turn, since the witness
  # is never held to one (#63), but the room open to him while he is
  # still in it, has not rested his case (a rest stands until he says
  # more), and has said nothing in the round now running.
  defp room_bell?(%{state: "deliberating"} = row, party) do
    id = row.resident_id

    mine =
      for p <- Scope.resident(id, fn -> Store.posts(row.episode) end), p.party == party, do: p

    party in all_parties(id) and
      not Enum.any?(mine, &(&1.act == "leave")) and
      not rested?(mine) and
      not Enum.any?(mine, &(&1.round == row.round))
  end

  defp room_bell?(_row, _party), do: false

  defp rested?(posts) do
    case for(p <- posts, p.act in ["say", "rest"], do: p.act) |> List.last() do
      "rest" -> true
      _other -> false
    end
  end

  @impl true
  # A room turn whose wake ended unspent ends with it (janus#63).
  def handle({:turn_ended, "room_turn:" <> n, _args}, ctx),
    do: end_turn(ctx, String.to_integer(n), "empty")

  @doc "The judges still in the room: the panel less her, less who left."
  @spec parties(String.t()) :: [String.t()]
  def parties(id) do
    row = Scope.resident(id, &Store.succession/0)

    Scope.resident(id, fn ->
      judges =
        for %{state: "judge", party: p} <- Store.panel(row.episode), p != "resident:#{id}", do: p

      left = for %{act: "leave", party: p} <- Store.posts(row.episode), do: p
      judges -- left
    end)
  end

  @doc "Every judge of the room, who left it too: the panel less her, its readers by `Readers`' rule (janus#120)."
  @spec all_parties(String.t()) :: [String.t()]
  def all_parties(id), do: for(%{party: p} <- Workspace.reader_parties(id, "deliberation"), do: p)

  defp deliberating?(row, _fired), do: row.state == "deliberating"

  defp resident("resident:" <> judge), do: [judge]
  defp resident(_witness), do: []

  # Ten minutes of quiet starts a round; the timer sets itself again.
  defp silence(%{id: id, row: row} = ctx) do
    if DateTime.diff(Clock.now(), last_activity(id, row)) >= @silence_seconds - 5,
      do:
        ctx.act.(%Commands.StartRound{
          actor: @actor,
          at: Clock.now(),
          id: id,
          reason: "silence"
        })

    ctx.schedule.("silence", 0, @silence_seconds, nil)
  end

  defp ask_again(ctx) do
    ctx.send.(:ask_close, %{})
    ctx.schedule.("ask_close", 0, @ask_every_seconds, nil)
  end

  defp close(ctx), do: ctx.act.(%Commands.CloseRoom{actor: @actor, at: Clock.now(), id: ctx.id})

  # A room turn's end unspent (janus#63): `empty` when its wake ended,
  # `expired` at its window; nothing once spent.
  defp end_turn(ctx, turn, how),
    do:
      ctx.act.(%Commands.EndRoomTurn{
        actor: @actor,
        at: Clock.now(),
        id: ctx.id,
        turn: turn,
        how: how
      })

  # The house's turn length, in seconds (gaia beats' turn_minutes): her
  # house's, or the default's for a resident in none.
  defp turn_seconds(id) do
    minutes =
      case Gaia.resident_household(id) do
        %{id: h} -> Gaia.household_shape(h).turn
        _none -> 5
      end

    minutes * 60
  end

  defp last_activity(id, row) do
    Scope.resident(id, fn -> Store.posts(row.episode) |> List.last() end)
    |> case do
      %{at: at} -> at
      nil -> row.deliberation_opened_at
    end
  end

  defp unanimous(%{id: id, row: row, event: %{endorse: true, draft: n}}) do
    parties = parties(id)
    draft = Scope.resident(id, fn -> Enum.find(Store.drafts(row.episode), &(&1.draft == n)) end)

    if draft && parties != [] && Enum.all?(parties, &(&1 in draft.endorsed)),
      do: for("resident:" <> judge <- parties, do: judge),
      else: []
  end

  defp unanimous(_ctx), do: []

  defp rested_to(%{id: id, row: %{state: "deliberating"}, event: %{act: "rest", party: rester}}),
    do: for("resident:" <> judge = party <- parties(id), party != rester, do: judge)

  defp rested_to(_ctx), do: []

  @doc false
  def room_turn(%{id: id, to: to, name: name, event: t} = ctx),
    do:
      "Your turn in the panel's room on #{name}'s succession (round #{t.round}).#{opened_by_correction(ctx)} #{Workspace.who_reads(id, "deliberation", "resident:#{to}")} Read it with succession (action: \"room\", operation: \"read\", resident: \"#{name}\"), then say what you think, skip (a real pass), rest your case, or leave. A draft of the recommendation, or an endorsement, is yours at any time and spends no turn. Your turn ends when you act or when this turn does."

  # A round a correction started (janus#121): its first turn says so,
  # since that judge is not woken for the correction apart.
  defp opened_by_correction(%{id: id, row: row, event: t}) do
    case Scope.resident(id, fn -> Store.posts(row.episode) |> List.last() end) do
      %{act: "correction", round: round, party: by} = p when round == t.round and by != t.party ->
        " A correction started this round: #{name_of_party(by)} corrected #{corrects(p)} (post ##{p.number})."

      _other ->
        ""
    end
  end

  defp corrected_to(%{id: id, row: %{state: "deliberating"} = row, event: e}) do
    issued = if e.restarted, do: row.room_turn_party

    for "resident:" <> judge = party <- parties(id), party not in [e.party, issued], do: judge
  end

  defp corrected_to(_ctx), do: []

  @doc false
  def corrected(%{name: name, event: e}) do
    who = e.party |> name_of_party() |> upcase_first()

    "A correction in the panel's room on #{name}'s succession: #{who} corrected #{corrects(e)} (post ##{e.number}). The wrong claim, as they now state it: \"#{e.claim}\" What follows now: \"#{e.consequence}\" Read it, with the evidence, with succession (action: \"room\", operation: \"read\", resident: \"#{name}\"); answer it on your turn, or correct your own word if it leaned on theirs."
  end

  defp corrects(c) do
    [
      c.post && "their post ##{c.post}",
      c.draft && "their draft #{c.draft}",
      c.run && "their judgment of question #{c.question}"
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" and ")
  end

  @doc false
  def endorsed(%{name: name, event: %{draft: n}}),
    do:
      "Draft #{n} of the recommendation on #{name}'s succession has every judge's endorsement. The room closes on it once every judge still in it rests: rest your case (succession (action: \"room\", operation: \"rest\", resident)) if you are done, or say why not. Read it with succession (action: \"room\", operation: \"read\", resident: \"#{name}\")."

  @doc false
  def rested(%{name: name, event: %{party: rester}}) do
    who = rester |> name_of_party() |> upcase_first()

    "#{who} rested their case in the panel's room on #{name}'s succession. The room closes when every judge still in it rests. Read it with succession (action: \"room\", operation: \"read\", resident: \"#{name}\"), then answer, endorse a draft, or rest your own case."
  end

  @doc false
  def ask_close(%{row: row}) do
    minutes = div(DateTime.diff(Clock.now(), row.deliberation_opened_at), 60)

    "The panel's room on your succession has been open #{minutes} minutes. You may call it closed with succession (action: \"room\", operation: \"close\", note); the panel then has ten more minutes. Or leave it to run on: it ends when every judge rests."
  end

  defp name_of_party("resident:" <> id) do
    case AgathosDaimon.fetch(id) do
      {:ok, row} -> row.name
      :error -> "the resident"
    end
  end

  defp name_of_party(_witness), do: "her witness"

  defp upcase_first(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest

  defp words(%{state: "deliberating"} = row, _name, _prep),
    do: "deliberating · round #{row.round || 1}"

  defp words(_row, _name, _prep), do: nil
end
