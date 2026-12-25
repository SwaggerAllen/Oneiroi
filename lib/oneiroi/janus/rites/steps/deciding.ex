defmodule Oneiroi.Janus.Rites.Steps.Deciding do
  @moduledoc """
  After the room (janus#18, #19), declared (janus#80): the room's close
  wakes her to read what reaches her from it, ask the panel through the
  channel and nominate; her nomination pins its model on the copy of
  her, serves the nominee her C0 and her sealed packet, logged by
  reference and digest, and wakes the nominee to read them and answer.
  Her question to the panel wakes each resident judge on it (janus#82).
  Her witness's turn for a nominee that has neither joined nor declined
  (`NomineeNudged`, janus#145) serves and sends its reading again.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Rites.Disclosure
  alias Oneiroi.Janus.Rites.Seat
  alias Oneiroi.Janus.Rites.Steps.Room
  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Bell
  alias Oneiroi.Janus.Steps.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Workspace
  alias Oneiroi.Scope

  @actor Actor.new(:job, "janus")

  @impl true
  def step do
    %Step{
      key: :deciding,
      overview: %{
        n: 9,
        name: "Her evidence · her nomination",
        page: "evidence",
        now?: &(&1.state == "deciding"),
        reached?: &(not is_nil(&1.nominated_at)),
        words: &words/3
      },
      open?: &(&1.state in ["deciding", "nominated"]),
      handles: [Events.Nominated, Events.NomineeNudged],
      wakes: [
        # Standing while she is still deciding, this attempt (janus#81).
        %Wake{
          name: :deciding,
          on: {:event, Events.DeliberationClosed},
          to: &[&1.id],
          tag: "deciding:",
          for: &"deciding:#{&1.row.attempt || 0}",
          note: fn _ctx -> deciding() end,
          stands: fn row, "deciding:" <> a -> attempt?(row, "deciding", a) end
        },
        # The nominee reads before anything is asked of it (janus#19),
        # while this nomination still waits on its answer (janus#81).
        %Wake{
          name: :nominee,
          on: :handle,
          to: &[&1.row.copy_id],
          tag: "nominee:",
          for: &"nominee:#{&1.row.attempt || 0}",
          note: & &1.reading,
          args: &Step.given/1,
          stands: fn row, "nominee:" <> a -> attempt?(row, "nominated", a) end
        },
        # Her question to the panel wakes each resident judge on it, not
        # her and never her witness, with her question and how to answer
        # (janus#82), standing while that judge has not answered it and
        # she is still deciding.
        %Wake{
          name: :asked,
          on: {:event, Events.PanelAsked},
          to: &for("resident:" <> judge <- Room.all_parties(&1.id), do: judge),
          tag: "asked:",
          for: &"asked:#{&1.event.number}:resident:#{&1.to}",
          note: &asked/1,
          stands: &unanswered?/2
        }
      ],
      bell: [
        %Bell{
          kind: "succession_question",
          rings?: fn _row, _party -> false end,
          each: &unanswered_by/2,
          page: "deliberation/thread",
          words: "She asked"
        }
      ],
      stage: %{key: Step.after_room(["deciding", "nominated"])}
    }
  end

  # His bell (janus#29): each of her questions to the panel he, a judge
  # of the room, has not answered, while she decides.
  defp unanswered_by(%{state: state, deliberation_opened_at: %DateTime{}} = row, party)
       when state in ["deciding", "nominated"] do
    id = row.resident_id

    if party in Room.all_parties(id) do
      channel = Scope.resident(id, fn -> Store.channel(row.episode) end)
      answered = MapSet.new(for c <- channel, c.party == party, do: c.number)

      for c <- channel,
          c.party == "resident:#{id}",
          not MapSet.member?(answered, c.number),
          do: %{since: c.at, ref: c.number}
    else
      []
    end
  end

  defp unanswered_by(_row, _party), do: []

  @impl true
  # Her nomination: its model pinned on the copy, what it reads served
  # and logged, and the nominee woken to read it.
  def handle(%Events.Nominated{model: model}, %{id: id, row: row} = ctx) do
    with :ok <- AgathosDaimon.pin_model(row.copy_id, model, "run", @actor) do
      {note, ref, digest} = reading(id, row)

      ctx.act.(
        Disclosure.serving(
          id,
          "nominee:#{model}",
          "nomination",
          "C0 and her sealed packet",
          ref,
          digest
        )
      )

      ctx.send.(:nominee, %{reading: note})
    end

    :ok
  end

  # Her witness gives the nominee a turn (janus#145): its reading served
  # again, logged so its receipts show it, and sent to the copy's main
  # conversation as the first was.
  def handle(%Events.NomineeNudged{}, %{id: id, row: row} = ctx) do
    {note, ref, digest} = reading(id, row)

    ctx.act.(
      Disclosure.serving(
        id,
        "nominee:#{row.nominee}",
        "nomination",
        "C0 and her sealed packet",
        ref,
        digest
      )
    )

    ctx.send.(:nominee, Map.put(Step.give(), :reading, note))
  end

  def handle({:turn_ended, _for, _args}, _ctx), do: :ok

  defp unanswered?(%{state: state} = row, "asked:" <> rest)
       when state in ["deciding", "nominated"] do
    [n, party] = String.split(rest, ":", parts: 2)

    not Enum.any?(
      Scope.resident(row.resident_id, fn -> Store.channel(row.episode) end),
      &(&1.party == party and Integer.to_string(&1.number) == n)
    )
  end

  defp unanswered?(_row, _for), do: false

  defp attempt?(row, state, a), do: row.state == state and to_string(row.attempt || 0) == a

  # What it reads (janus#136): the one text every serving of the reading
  # puts, `Seat.reading/2`.
  @doc false
  def reading(id, row) do
    r = Seat.reading(id, row)

    note =
      "Before anything is asked of you: she chose what matters (C0), and wrote to whoever comes next. Read them.\n\n#{Seat.text(r)}\n\nWhen you have read what you want, meet her with succession (action: \"nominee\", operation: \"join\", note), or decline with succession (action: \"nominee\", operation: \"decline\", note) and your note. Nobody else decides this for you. They stay yours to read again, with what was served to you and when, at your seat: succession (action: \"nominee\", operation: \"read\")."

    {note, r.ref, r.digest}
  end

  @doc false
  def asked(%{id: id, to: to, name: name, event: %{number: n, text: text}}),
    do:
      "#{name} asked her panel a question about her succession (question #{n}): \"#{text}\" #{Workspace.who_reads(id, "channel", "resident:#{to}")} Your answer reaches her as yours, through what she reads from the room: interpretations, never numbers, so no counts, orderings or favorites. Read the room first with succession (action: \"room\", operation: \"read\", resident: \"#{name}\"), then answer with succession (action: \"room\", operation: \"answer\", resident: \"#{name}\", number: #{n}, text), your answer as its text."

  @doc false
  def deciding,
    do:
      "The panel's room on your succession has closed. What reaches you from it is interpretations, never numbers: read it with succession (action: \"evidence\"), ask the panel through it (succession (action: \"evidence\", operation: \"ask\", text)), and nominate when you are ready (succession (action: \"nominate\")), with your reasons."

  defp words(%{state: "deciding"}, name, _prep), do: "#{name} is reading the evidence"
  defp words(_row, _name, _prep), do: nil
end
