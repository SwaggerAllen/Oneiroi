defmodule Oneiroi.Kumbukumbu.Coders do
  @moduledoc """
  Memory's service functions for her coder's conversations
  (kumbukumbu#169-#171): the turn start with its lease and its speaker,
  how a turn and a conversation end, the delegations registered against
  a lease, the local attempt record and its settlement, the wakes and
  Stop continuations issued for letters, and the letters for a step,
  routed to its binding's key.

  The command edge: lease and nonce values are made here and only their
  SHA-256 is recorded; the limit patterns are read here from the
  runtime's fixture, so the aggregate that applies them stays pure.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu.Conversation,
      Oneiroi.Kumbukumbu.MemoryStream,
      Oneiroi.Kumbukumbu.ConversationStore,
      Oneiroi.Kumbukumbu.MemoryStore,
      Oneiroi.Kumbukumbu.Sessions,
      Oneiroi.Kumbukumbu.Error
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :coders

  alias Oneiroi.Kumbukumbu.Coders.CoderSlots
  alias Oneiroi.Kumbukumbu.Coders.Service

  defexport(attempts(arg1, arg2, arg3), do: Service.attempts(arg1, arg2, arg3))

  defexport(close_turn(arg1, arg2, arg3, arg4, arg5),
    do: Service.close_turn(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(coder_slots_complete(arg1, arg2), do: CoderSlots.complete(arg1, arg2))
  defexport(coder_slots_key(arg1, arg2), do: CoderSlots.key(arg1, arg2))
  defexport(coder_slots_locked(arg1, arg2), do: CoderSlots.locked(arg1, arg2))

  defexport(coder_slots_move_letters(arg1, arg2, arg3),
    do: CoderSlots.move_letters(arg1, arg2, arg3)
  )

  defexport(coder_slots_recover(arg1), do: CoderSlots.recover(arg1))
  defexport(coder_slots_recover_holder(arg1, arg2), do: CoderSlots.recover_holder(arg1, arg2))

  defexport(coder_slots_supersede_wakes(arg1, arg2, arg3),
    do: CoderSlots.supersede_wakes(arg1, arg2, arg3)
  )

  defexport(coder_slots_superseded_wake?(arg1, arg2), do: CoderSlots.superseded_wake?(arg1, arg2))
  defexport(coder_slots_supersession(arg1, arg2), do: CoderSlots.supersession(arg1, arg2))
  defexport(coder_slots_heard_at(arg1, arg2), do: CoderSlots.heard_at(arg1, arg2))
  defexport(coder_slots_silent?(arg1, arg2), do: CoderSlots.silent?(arg1, arg2))
  defexport(coder_slots_take(arg1, arg2, arg3), do: CoderSlots.take(arg1, arg2, arg3))
  defexport(coder_slots_take(arg1, arg2, arg3, arg4), do: CoderSlots.take(arg1, arg2, arg3, arg4))
  defexport(coder_slots_unfinished(arg1), do: CoderSlots.unfinished(arg1))
  defexport(continuation(arg1, arg2, arg3), do: Service.continuation(arg1, arg2, arg3))
  defexport(conversation(arg1, arg2), do: Service.conversation(arg1, arg2))
  defexport(delegation(arg1, arg2), do: Service.delegation(arg1, arg2))

  defexport(delegations_for_step(arg1, arg2, arg3, arg4),
    do: Service.delegations_for_step(arg1, arg2, arg3, arg4)
  )

  defexport(end_delegation(arg1, arg2, arg3, arg4),
    do: Service.end_delegation(arg1, arg2, arg3, arg4)
  )

  defexport(end_session(arg1, arg2, arg3, arg4), do: Service.end_session(arg1, arg2, arg3, arg4))
  defexport(held_coder_routes(arg1, arg2), do: Service.held_coder_routes(arg1, arg2))
  defexport(held_letters(arg1, arg2), do: Service.held_letters(arg1, arg2))
  defexport(issue_wake(arg1, arg2, arg3, arg4), do: Service.issue_wake(arg1, arg2, arg3, arg4))
  defexport(lease_check(arg1, arg2), do: Service.lease_check(arg1, arg2))
  defexport(letter_status(arg1, arg2), do: Service.letter_status(arg1, arg2))
  defexport(mark_abandoned(arg1, arg2, arg3), do: Service.mark_abandoned(arg1, arg2, arg3))

  defexport(open_coder_conversations(arg1, arg2),
    do: Service.open_coder_conversations(arg1, arg2)
  )

  defexport(open_delegations(arg1), do: Service.open_delegations(arg1))
  defexport(pending_letters(arg1, arg2), do: Service.pending_letters(arg1, arg2))

  defexport(record_attempts(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Service.record_attempts(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(record_permission(arg1, arg2, arg3, arg4),
    do: Service.record_permission(arg1, arg2, arg3, arg4)
  )

  defexport(resume_session(arg1, arg2, arg3), do: Service.resume_session(arg1, arg2, arg3))

  defexport(route_letters(arg1, arg2, arg3, arg4),
    do: Service.route_letters(arg1, arg2, arg3, arg4)
  )

  defexport(settlement(arg1, arg2, arg3), do: Service.settlement(arg1, arg2, arg3))
  defexport(settlement_pending?(arg1, arg2), do: Service.settlement_pending?(arg1, arg2))
  defexport(sha(arg1), do: Service.sha(arg1))
  defexport(start_delegation(arg1, arg2, arg3), do: Service.start_delegation(arg1, arg2, arg3))

  defexport(start_turn(arg1, arg2, arg3, arg4, arg5),
    do: Service.start_turn(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(step_map(arg1), do: Service.step_map(arg1))
  defexport(turn(arg1, arg2, arg3), do: Service.turn(arg1, arg2, arg3))
  defexport(turn_open?(arg1, arg2, arg3), do: Service.turn_open?(arg1, arg2, arg3))
  defexport(turn_ref_of(arg1, arg2, arg3), do: Service.turn_ref_of(arg1, arg2, arg3))
  defexport(turns(arg1, arg2), do: Service.turns(arg1, arg2))
  defexport(wake_line(arg1), do: Service.wake_line(arg1))

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_lease_unknown,
       "no open turn of her primary coder was given that lease: it is missing, garbled, unknown, or minted for another resident (kumbukumbu#170)",
       remedy:
         "pass the lease the current turn's context gives, on the line `Delegation lease for this turn:`"},
      {:kumbukumbu_lease_stale,
       "the lease's turn has ended, so it registers nothing more (kumbukumbu#170)",
       remedy:
         "start the run from the turn now open, with that turn's lease; a run started in the background after its turn ended is refused"},
      {:kumbukumbu_superseded_wake,
       "this wake belongs to a coder conversation displaced by the primary's current holder (kumbukumbu#179)",
       remedy: "let the current holder receive the letter"},
      {:kumbukumbu_continuation_refused,
       "no Stop continuation is issued: no letter for this conversation waits (nothing_waiting), or its hour's bound is spent (bound_exceeded) (kumbukumbu#169)",
       remedy:
         "let the turn end; the letter is read at the next turn, or the conversation is woken for it"},
      # A coder's conversation (kumbukumbu#169-#171). Each refusal's
      # short word rides in `details.refusal`.
      {:kumbukumbu_runtime_mismatch,
       "a coder adapter is bound to its runtime at registration, and the request named another (kumbukumbu#169)",
       remedy:
         "send the runtime the adapter's token is bound to, or none; a second runtime is its own adapter, registered for it"},
      {:kumbukumbu_no_such_delegation,
       "no delegation with that id was registered for the resident (kumbukumbu#170)",
       remedy: "end the run under the id its registration gave back"}
    ]
  end

  # A system registry (apsu#93): the settings this subsystem reads,
  # gathered into `Oneiroi.Kumbukumbu.config/0`; read as
  # `Config.fetch!(:kumbukumbu, key)` as before.
  @doc false
  def config do
    [
      {:coder_sweep_port, "KUMBUKUMBU_CODER_SWEEP_PORT",
       cast: &__MODULE__.cast_coder_sweep_port/1,
       default: "truss",
       usage: "the integration that recovers coder slot sweeps (kumbukumbu#179)"},
      {:coder_silent_minutes, "KUMBUKUMBU_CODER_SILENT_MINUTES",
       cast: :integer,
       default: "60",
       tag: :bound,
       usage:
         "how long nothing heard from a coder's conversation makes it silent (kumbukumbu/coders#3): a displaced conversation's turn takes the slot back from a holder this silent, and an unread hand-off to one says so; an hour, a guess, longer than a working session's pauses"}
    ]
  end

  @doc false
  @spec cast_coder_sweep_port(String.t()) :: {:ok, module()} | {:error, String.t()}
  def cast_coder_sweep_port("truss"), do: {:ok, :"Elixir.Oneiroi.Truss.CoderSweepPort"}

  # oneiroi:allow error_site: config casts return a configuration report line
  def cast_coder_sweep_port(other), do: {:error, "is #{inspect(other)}, expected \"truss\""}
end
