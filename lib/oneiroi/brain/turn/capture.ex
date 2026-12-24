defmodule Oneiroi.Brain.Turn.Capture do
  @moduledoc """
  A turn's endings (brain#61): the reply captured with what it used, a
  stop kept as far as it went, a budget's stop and a failure said in
  words; and what the turn marks told once it lands.
  """

  alias Oneiroi.Nisaba.Provider.Result
  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.History
  alias Oneiroi.Brain.SafeWord
  alias Oneiroi.Brain.Surface
  alias Oneiroi.Brain.SurfaceKind
  alias Oneiroi.Brain.Tools.Bookmarks
  alias Oneiroi.Brain.Turn.CallRecords
  alias Oneiroi.Brain.Turn.Live
  alias Oneiroi.Brain.Turn.Presentations
  alias Oneiroi.Brain.Uses
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Prompt
  alias Oneiroi.Seshat

  # The rows that fingerprint a turn's input rather than name something
  # it drew on (kumbukumbu#120): never counted as drawn on.
  @fingerprints ["withheld", "context"]

  # What the witness said this turn, in the order said: the batch's
  # earlier messages, then the opening.
  defp said(turn), do: Map.get(turn, :earlier, []) ++ [turn.opening]

  # A stopped turn (brain#61): what was said up to the stop is kept as
  # the reply, and a line says who stopped it, so the next turn knows.
  # It ran nothing after the stop, and nothing carries it on.
  def conclude({{:stopped, by, text}, turn}, _original) do
    said = %{
      role: :assistant,
      content: if(String.trim(text) == "", do: "(stopped before any words)", else: text),
      sent_at: Clock.now(),
      actor: Actor.new(:resident, turn.resident_id, turn.model),
      refusal: false
    }

    note = %{
      role: :system,
      content: SafeWord.line(by, turn),
      sent_at: Clock.now(),
      actor: Actor.platform()
    }

    with {:ok, captured} <-
           finish(
             put_in(turn.feedback.answer, nil),
             turn.notices ++ said(turn) ++ turn.tools ++ [said, note]
           ) do
      Live.broadcast(turn.resident_id, turn.session_key, {:stopped, turn.turn_ref, by})
      CallRecords.record(turn, "stopped")
      {:ok, captured |> Map.put(:rounds_spent, false) |> Map.put(:stopped, by)}
    end
  end

  # A reply, refusal included, is an ordinary turn.
  def conclude({{:ok, %Result{} = result}, turn}, _original) do
    reply = %{
      role: :assistant,
      content: History.unstamp(result.content) || "",
      sent_at: Clock.now(),
      actor: Actor.new(:resident, turn.resident_id, result.model || turn.model),
      refusal: result.refusal?
    }

    # Whether the turn ran out of tool rounds rather than finishing: a
    # free-time pass that did is woken again (sunna#26).
    messages = if String.trim(reply.content) == "", do: [], else: [reply | spoken(turn, reply)]

    with {:ok, captured} <-
           finish(turn, turn.notices ++ said(turn) ++ turn.tools ++ messages, reply.actor.model) do
      count_co_use(turn)
      CallRecords.record(turn, "captured")
      {:ok, Map.put(captured, :rounds_spent, Map.get(turn, :rounds_spent, false))}
    end
  end

  # A budget stop: the message and an honest notice, kept where both read.
  # The captured turn rides the error's details because the caller answers
  # with it (the 402 shows the witness what was kept), not to be logged:
  # `Oneiroi.Error.metadata/1` carries the kind, the site and the cause.
  def conclude({{:error, %Nisaba.Error{kind: :nisaba_budget_exceeded} = stop}, turn}, _original) do
    notice = %{
      role: :system,
      content: Prompt.render!("budget_stop", stop_assigns(stop)),
      sent_at: Clock.now(),
      actor: Actor.platform()
    }

    case finish(turn, turn.notices ++ said(turn) ++ turn.tools ++ [notice]) do
      {:ok, captured} ->
        CallRecords.record(turn, "stopped")

        {:error,
         Error.caught(:brain_budget_stopped, :brain_turn_budget_stopped, stop,
           stop: stop,
           turn: captured
         )}

      other ->
        other
    end
  end

  # A provider failure: the witness's words are captured alone, so a
  # message is never lost with the reply (brain#45), and the failure is
  # recorded for the witness to resolve. A wake's note is the core's,
  # and is not kept as if someone had said it.
  def conclude({{:error, failure}, turn}, _original) do
    reason = failure_reason(failure)

    if turn.as == :user, do: capture(turn, said(turn), turn.model)

    if evidence = reach_evidence(turn) do
      Kumbukumbu.record_context(
        turn.resident_id,
        turn.session_key,
        turn.turn_ref,
        [],
        turn.resident,
        reach_evidence: %{evidence | complete: false}
      )
    end

    Kumbukumbu.fail_capture(
      turn.resident_id,
      turn.session_key,
      turn.turn_ref,
      reason,
      turn.resident,
      surface_kind: surface_name(turn)
    )

    Live.broadcast(turn.resident_id, turn.session_key, {:failed, turn.turn_ref, reason})
    # The calls that ran stay with the failed turn (kumbukumbu#257).
    CallRecords.record(turn, "failed")

    e =
      Error.caught(:brain_turn_failed, :brain_turn_provider_failed, failure,
        turn_ref: turn.turn_ref,
        reason: reason
      )

    # Said in the log as well as to the stream (brain#54): a witness away
    # from the page misses the broadcast, and the log is where the
    # operator looks. The class, the ref and the provider's own status and
    # message as the stream has them (Nisaba.Error.text/1: its message
    # only, cut, never its metadata), never the turn's words.
    # A stalled stream's upstream rides beside the reason (nisaba#32):
    # which provider, how alive, how long; never content.
    upstream = Nisaba.Error.upstream_text(failure)

    Logger.warning(
      "brain: a turn failed (#{turn.purpose}, #{turn.turn_ref}): #{reason}" <>
        if(upstream, do: " (#{upstream})", else: ""),
      [component: "brain"] ++ Oneiroi.Error.metadata(e)
    )

    {:error, e}
  end

  defp count_co_use(turn) do
    Surface.turn_end(turn.resident_id, %{
      consent: SurfaceKind.consent_of(turn),
      kind: SurfaceKind.kind_of(turn),
      families: SurfaceKind.families_of(turn),
      marker: turn.turn_ref,
      opened_at: SurfaceKind.opened_at(turn),
      ended_at: Clock.now(),
      count?: Map.get(turn, :mode) in [:chat, :housekeeping]
    })
  end

  defp reach_evidence(%{reach: %{actions: []}}), do: nil

  defp reach_evidence(%{reach: %{actions: actions, context: context}}) when is_map(context) do
    {filings, reaches} =
      actions |> Enum.reverse() |> Enum.split_with(&Map.has_key?(&1, :filing_number))

    context
    |> Map.put(:reaches, reaches)
    |> Map.put(:filing_numbers, Enum.map(filings, & &1.filing_number))
  end

  defp reach_evidence(_turn), do: nil

  defp finish(turn, messages, model \\ nil) do
    %{resident_id: resident_id, session_key: key, turn_ref: ref, resident: resident} = turn

    with :ok <- capture(turn, messages, model || turn.model),
         :ok <-
           Kumbukumbu.record_context(resident_id, key, ref, turn.injections, resident,
             reach_evidence: reach_evidence(turn)
           ) do
      captured = %{
        turn_ref: ref,
        messages: Enum.map(messages, &public_message/1),
        drew_on: Enum.count(turn.injections, &(&1[:label] not in @fingerprints))
      }

      # First contact (spec §6.2): the first captured turn outside a
      # regression session; the command is idempotent, so every turn says
      # so and only the first is recorded.
      :ok = Oneiroi.AgathosDaimon.first_contact(resident_id, key, ref, resident)
      if turn.notices != [], do: :ok = Oneiroi.AgathosDaimon.model_told(resident_id, resident)

      if turn.told.letters != [],
        do:
          :ok =
            Oneiroi.AgathosDaimon.deliver_self_letters(
              resident_id,
              turn.told.letters,
              turn.model,
              resident
            )

      if turn.told.reacts,
        do: :ok = Kumbukumbu.tell_reacts(resident_id, turn.told.reacts, key)

      # The household's marker for her, to the highest number the
      # captured line carried (brain#189).
      with {household_id, through} <- Map.get(turn.told, :house_reacts),
           do: :ok = Oneiroi.Seshat.tell_house_reacts(household_id, resident_id, through, key)

      if turn.told.proposals,
        do:
          :ok =
            Oneiroi.AgathosDaimon.proposals_told(resident_id, turn.told.proposals, resident)

      if turn.told.lapse, do: :ok = Oneiroi.Nisaba.lapse_told(resident_id, resident)
      if turn.told.import, do: :ok = Oneiroi.AgathosDaimon.import_told(resident_id, resident)
      Live.broadcast(resident_id, key, {:turn, ref, witnessed(captured, turn)})
      settle(turn, messages)
      {:ok, captured}
    end
  end

  defp settle(turn, messages) do
    %{resident_id: resident_id, session_key: key, turn_ref: ref, resident: resident} = turn
    feedback = turn.feedback.answer

    outputs =
      if Enum.any?(messages, &(&1.role == :assistant)),
        do: [%{kind: "reply", ref: ref} | turn.feedback.outputs],
        else: turn.feedback.outputs

    case Kumbukumbu.record_retrieval(resident_id, key, ref, uses(turn, messages), resident,
           feedback: feedback,
           feedback_record: %{present: Uses.present(turn.injections), outputs: outputs}
         ) do
      :ok ->
        relabel(turn, feedback)
        Live.broadcast(resident_id, key, {:turn_settled, ref})

      {:error, error} ->
        Logger.warning("brain: turn feedback could not be settled", Oneiroi.Error.metadata(error))
    end
  end

  defp relabel(turn, %{used: [_ | _]}) do
    case Bookmarks.relabel(turn) do
      :ok ->
        :ok

      {:error, error} ->
        Logger.warning("brain: turn labels could not be updated", Oneiroi.Error.metadata(error))
    end
  end

  defp relabel(_turn, _feedback), do: :ok

  defp capture(turn, messages, model) do
    Kumbukumbu.capture(
      turn.resident_id,
      turn.session_key,
      turn.turn_ref,
      turn.started_at,
      messages,
      turn.resident,
      sealed: turn.sealed,
      model: model,
      presentations: Presentations.store(turn),
      surface_kind: surface_name(turn)
    )
  end

  defp surface_name(turn),
    do: turn |> SurfaceKind.kind_of() |> Atom.to_string()

  # What the witness's channel is pushed (kumbukumbu#95): a sealed turn
  # lands without its words.
  defp witnessed(captured, %{sealed: [_ | _]}),
    do: %{captured | messages: Enum.map(captured.messages, &sealed_message/1)}

  # And each refusal's finding as the finding rule gives it to her
  # witness (kumbukumbu#254).
  defp witnessed(captured, turn) do
    messages =
      Enum.map(captured.messages, fn
        %{content: content} = m when is_binary(content) ->
          %{
            m
            | content:
                Kumbukumbu.finding_seen(:witness, turn.resident_id, turn.session_key, content)
          }

        m ->
          m
      end)

    %{captured | messages: messages}
  end

  # Her forward is the one line of a sealed turn he reads (kumbukumbu#98).
  defp sealed_message(m) do
    if Kumbukumbu.public_forward?(m), do: m, else: Map.put(m, :content, Kumbukumbu.sealed_words())
  end

  # The witness's devices are told when she writes in the chat without
  # being written to (gaia#15): a check-in, a letter that woke the chat, a
  # round's word arriving there. A turn he started he is waiting on, and
  # a solo session (free time, a round) is not his to be told of. Nothing
  # of what she said is in the push.

  # What retrieval did this turn: what the sections carried, what the
  # tools returned and opened, and what the replies cited.
  defp uses(turn, messages) do
    replies =
      messages
      |> Enum.filter(&(&1.role in [:assistant, "assistant"]))
      |> Enum.flat_map(&Uses.from_reply(&1.content, turn.slug))

    Uses.from_injections(turn.injections, present: true) ++
      turn.uses ++
      replies ++
      Uses.feedback(turn.feedback.answer, turn.turn_ref)
  end

  # The speech surface (seshat#148, brain#180): one line after her turn
  # naming each citation she said that does not resolve, with its reason,
  # each short form with its full form, and each section number several
  # headings carry with its notice (seshat#171). Her words stand; the line
  # refuses nothing and authorizes nothing.
  defp spoken(turn, %{content: content}) do
    case Seshat.spoken_citations(Actor.new(:resident, turn.resident_id), content) do
      [] ->
        []

      said ->
        lines =
          Enum.map_join(said, "; ", fn
            %{notice: true} = s -> "#{s.citation} resolves with a notice: #{s.words}"
            %{form: nil} = s -> "#{s.citation} does not resolve: #{s.words}"
            s -> "#{s.citation} is short for #{s.form}"
          end)

        [
          %{
            role: :system,
            content: Prompt.render!("citations_spoken", %{lines: lines}),
            sent_at: Clock.now(),
            actor: Actor.platform()
          }
        ]
    end
  end

  defp public_message(m) do
    %{
      role: m.role,
      content: m.content,
      sent_at: m.sent_at,
      actor: %{kind: m.actor.kind, id: m.actor.id, model: m.actor.model},
      refusal: Map.get(m, :refusal, false)
    }
  end

  defp stop_assigns(%Nisaba.Error{details: details}) do
    %{
      purpose: Keyword.get(details, :purpose, "chat"),
      period: Keyword.get(details, :period, "month")
    }
  end

  # The provider's own words, by the one rule `Nisaba.Error.text/1` keeps
  # (brain#39).
  defp failure_reason(error), do: Nisaba.Error.text(error)
end
