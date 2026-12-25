defmodule Oneiroi.Sunna.Coder.Coders do
  @moduledoc """
  What her coder's conversations owe the queue (sunna#218, #219), each
  from the conversation's own event (`Oneiroi.Sunna.Coder.Reactions`) or
  the platform's sweep (`Oneiroi.Sunna.Coder.Worker`):

  - the primary's usage limit (kumbukumbu#171): the set is the steps
    bound, live or ended, to the limited conversation and handed off or
    active when the limit is recorded, fixed then; each blocked by one
    command naming the turn, idempotent on the step and the turn; a
    refused block recorded on its step; one bell a settlement;
  - the conversation's end: its live bindings ended, after any limit
    settlement it holds (the settlement applies first);
  - its resumption: its ended bindings live again;
  - a wake answered by a conversation the daemon started, or a
    conversation of her primary opened by hand: her pending bindings
    settled on it (sunna#221);
  - a limited secondary whose reset time came, cleared, and the old
    `coding-agent` adapter renamed, both at boot and on the sweep.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna.Rules.Assignee
  alias Oneiroi.Sunna.Coder.Bindings
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Commands.WorkRouter

  # How long a conversation's end waits on a limit settlement it holds
  # before it applies anyway.
  @settlement_wait_seconds 600

  # ---- the primary's limit (sunna#219) ----

  @doc """
  Blocks each step bound to the limited conversation, once, and rings one
  bell for the settlement. Answers the blocked and the refused.
  """
  @spec limit_reported(map()) :: %{blocked: [String.t()], refused: [map()]}
  def limit_reported(%{resident_id: id, session_key: key, turn_ref: turn} = e) do
    runtime = e.runtime || runtime_of(id, key)
    reason = limit_reason(runtime, e.reset)

    source = %{
      "kind" => "limit",
      "session_key" => key,
      "turn_ref" => turn,
      "runtime" => runtime,
      "reset" => e.reset && DateTime.to_iso8601(e.reset)
    }

    steps = if Kumbukumbu.coder_supersession(id, key), do: [], else: limited_steps(id, key, turn)

    results =
      for s <- steps do
        {s, Service.block_for_limit(s.household_id, s.task, s.act, reason, source)}
      end

    blocked = for {s, {:ok, how}} <- results, how in [:blocked, :already], do: s.act

    refused =
      for {s, result} <- results, why = refused(result), do: %{"step" => s.act, "reason" => why}

    notice(id, "coder_limit", "#{key}/#{turn}", %{
      "runtime" => runtime,
      "turn_ref" => turn,
      "session_key" => key,
      "reset" => source["reset"],
      "blocked" => blocked,
      "refused" => refused
    })

    %{blocked: blocked, refused: refused}
  end

  @doc "A limit block's reason (sunna#219): `<Runtime> usage limit; resets <time>` or `…; no reset given`."
  @spec limit_reason(String.t() | nil, DateTime.t() | nil) :: String.t()
  def limit_reason(runtime, nil),
    do: "#{AgathosDaimon.runtime_name(runtime)} usage limit; no reset given"

  def limit_reason(runtime, %DateTime{} = reset),
    do:
      "#{AgathosDaimon.runtime_name(runtime)} usage limit; resets #{Calendar.strftime(reset, "%Y-%m-%d %H:%M")} UTC"

  # ---- the conversation's end, resumption and a wake answered ----

  @doc """
  The conversation's end (sunna#219): its live bindings ended, once any
  limit settlement it holds has settled, or `{:snooze, seconds}` while it
  waits for one, up to #{@settlement_wait_seconds} seconds from `since`.
  """
  @spec session_ended(String.t(), String.t(), String.t() | nil, DateTime.t()) ::
          :ok | {:snooze, pos_integer()} | {:error, term()}
  def session_ended(resident_id, key, reason, since) do
    Kumbukumbu.with_coder_slot_lock(resident_id, fn ->
      if Kumbukumbu.coder_supersession(resident_id, key) do
        Kumbukumbu.recover_coder_sweeps(resident_id)
      else
        end_bindings(resident_id, key, reason, since)
      end
    end)
  end

  defp end_bindings(resident_id, key, reason, since) do
    if Kumbukumbu.settlement_pending?(resident_id, key) and
         DateTime.diff(Clock.now(), since) < @settlement_wait_seconds do
      {:snooze, 15}
    else
      for s <- Bindings.bound_to(key, ["live"]), do: Bindings.end_binding(s, key, reason)
      :ok
    end
  end

  @doc "The same session resumed after its end: its ended bindings live again (sunna#219)."
  @spec session_resumed(String.t()) :: :ok
  def session_resumed(key) do
    for s <- Bindings.bound_to(key, ["ended"]), do: Bindings.resume_binding(s, key)
    :ok
  end

  @doc """
  A wake answered (kumbukumbu#169): when the conversation is her
  primary's, her pending bindings settle on it, with their letters
  (sunna#219, #221).
  """
  @spec wake_answered(String.t(), String.t(), String.t() | nil) :: :ok
  def wake_answered(resident_id, key, wake_id) do
    case Kumbukumbu.conversation(resident_id, key) do
      %{adapter: adapter} -> settle_on(resident_id, key, adapter, wake_id)
      nil -> :ok
    end
  end

  @doc """
  A conversation opened (sunna#221): when it is her primary's, every
  pending binding of hers settles on it, as a wake's answer does with no
  wake named, however it was started. Idempotent: settling moves only
  pending bindings.
  """
  @spec session_opened(String.t(), String.t(), String.t() | nil) :: :ok
  def session_opened(resident_id, key, adapter)
      when is_binary(resident_id) and is_binary(key),
      do: settle_on(resident_id, key, adapter, nil)

  def session_opened(_resident_id, _key, _adapter), do: :ok

  # Her primary's conversation is one opened with her primary runtime's
  # coder adapter's token, read against her roles as they are now; the
  # session's runtime alone never decides it (sunna#221): an adapter
  # bound to no runtime records whichever runtime its request names. An
  # opening or an answer handled after the conversation ended settles
  # nothing: the bindings wait for her primary's next live one.
  defp settle_on(resident_id, key, adapter, wake_id) do
    primary = AgathosDaimon.coders(resident_id).primary

    if is_binary(primary) and is_binary(adapter) and
         AgathosDaimon.adapter_runtime(adapter) == primary and
         Enum.any?(
           Kumbukumbu.open_coder_conversations(resident_id, primary),
           &(&1.session_key == key)
         ) do
      for s <- Bindings.pending_for(resident_id),
          do: settled(Bindings.settle(resident_id, s, key, wake_id))
    end

    :ok
  end

  defp settled(:ok), do: :ok
  defp settled({:error, error}), do: log(error)

  # ---- a step resting on its question (sunna#225) ----

  @doc """
  A turn of her coder's conversation ended, other than by the next turn
  starting (sunna#225): each step of her coder's bound live to it and in
  play (active, or handed off) rests if one of its own questions is
  open. Nothing for any other step.
  """
  @spec turn_closed(String.t(), String.t(), String.t() | nil) :: :ok
  def turn_closed(resident_id, key, turn) do
    coder = Assignee.print(Assignee.coder(resident_id))

    for s <- Bindings.bound_to(key, ["live"]), s.assignee == coder, in_play?(s) do
      case Service.rest_step(s.household_id, s.task, s.act, "#{key}/#{turn}") do
        {:ok, _} -> :ok
        {:error, error} -> log(error)
      end
    end

    :ok
  end

  @doc """
  A letter to her coder citing a step (sunna#219), from her or her
  witness: the step's rest on its question lifted (sunna#225). The
  platform's own letters (a question's answer or withdrawal) lift
  nothing by themselves: what they carry closes the question.
  """
  @spec letter_for_step(map(), map() | nil) :: :ok
  def letter_for_step(%{"household" => h, "task" => task, "act" => act}, %{kind: kind})
      when kind in [:resident, :witness] and is_binary(h) and is_integer(task) do
    case Service.lift_rest(h, task, [act], "letter") do
      {:ok, _} -> :ok
      {:error, error} -> log(error)
    end
  end

  def letter_for_step(_step, _actor), do: :ok

  # ---- the sweep ----

  @doc "Every limited secondary whose reset time came, cleared (`reset`); each clear rings its bell."
  @spec clear_resets() :: :ok
  def clear_resets do
    for l <- AgathosDaimon.coder_limits_due(Clock.now()) do
      case AgathosDaimon.clear_secondary_limited(
             l.resident_id,
             l.runtime,
             "reset",
             Actor.platform()
           ) do
        :ok -> :ok
        {:error, error} -> log(error)
      end
    end

    :ok
  end

  @doc "The old `coding-agent` adapters renamed `coder-claude-code`, their tokens kept (sunna#217)."
  @spec rename_coding_agents() :: :ok
  def rename_coding_agents do
    _renamed = AgathosDaimon.rename_coding_agents()
    :ok
  end

  # ---- the bell's records ----

  @doc "Records a bell her coder owes, once by its ref (sunna#218, #219)."
  @spec notice(String.t(), String.t(), String.t(), map()) :: :ok
  def notice(resident_id, kind, ref, about) do
    case record_notice(resident_id, kind, ref, about) do
      :ok -> :ok
      {:error, error} -> log(error)
    end
  end

  @doc "Records a coder bell and returns an error if the record could not be written."
  @spec record_notice(String.t(), String.t(), String.t(), map()) :: :ok | {:error, term()}
  def record_notice(resident_id, kind, ref, about) do
    with {:ok, _} <-
           WorkRouter.dispatch_sited(%Commands.RecordCoderNotice{
             actor: Actor.platform(),
             at: Clock.now(),
             id: resident_id,
             kind: kind,
             ref: ref,
             about: about
           }),
         do: :ok
  end

  # The settlement's set: her coder's steps bound, live or ended, to the
  # limited conversation, handed off or active, and those it already blocked.
  defp limited_steps(id, key, turn) do
    coder = Assignee.print(Assignee.coder(id))

    for s <- Bindings.bound_to(key, ~w(live ended)),
        s.assignee == coder,
        in_play?(s) or blocked_by?(s, turn),
        do: s
  end

  defp in_play?(%{status: "active"}), do: true
  defp in_play?(%{status: "pending", handed_off: true}), do: true
  defp in_play?(_step), do: false

  # A step this settlement already blocked: the same event again answers
  # it as blocked, once (sunna#219's idempotency on step and turn).
  defp blocked_by?(%{status: "blocked", source: %{"kind" => "limit", "turn_ref" => turn}}, turn),
    do: true

  defp blocked_by?(_step, _turn), do: false

  defp runtime_of(resident_id, key) do
    case Kumbukumbu.conversation(resident_id, key) do
      %{runtime: runtime} -> runtime
      nil -> nil
    end
  end

  defp refused({:ok, {:refused, why}}), do: why
  defp refused({:error, error}), do: words(error)
  defp refused(_blocked), do: nil

  defp words(%{meaning: meaning}) when is_binary(meaning), do: meaning
  defp words(other), do: inspect(other)

  defp log(error) do
    Logger.warning("sunna: a coder reaction was not recorded: #{words(error)}",
      component: "sunna"
    )

    :ok
  end
end
