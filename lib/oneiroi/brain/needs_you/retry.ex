defmodule Oneiroi.Brain.NeedsYou.Retry do
  @moduledoc """
  A failed turn run again (brain#89; the witness, 2026-11-13: "errors
  like that should always come with an action the user can take other
  than dismiss, so missing free time should allow free time to fire off
  immediately"). A capture failure records its conversation, not its
  purpose, so the purpose is read back from where it ran: free time and a
  round by their conversation's kind, a check-in by the exact turn reference
  on its recorded step run; anything else in the main chat (a letter's
  wake, or a message of his) is a wake of the chat with a note saying so.

  A check-in claims its retry before settling the failure. Other retries
  settle the failure as `retried` first, then run the
  turn on the brain's turn supervisor: a turn takes minutes and the
  click answers at once. A credit refusal's entry runs every refused
  turn again, each purpose once.

  One failure is one record with two views, the chat's line and the
  bell's entry (brain/needs_you#4, which superseded brain#143; the
  witness, 2026-12-01: acting on the chat's did not clear the bell's,
  and clearing them ran duplicate turns). So a retry settles, with its
  failure, every other open failure the same turn would answer (the
  same purpose: the main chat's wake of one seal, one check-in, free
  time, a round), and runs that turn once, sealed as its failures were;
  and a second
  retry of a failure already settled, from either view, is refused in
  words (`brain_failure_retried`, `brain_failure_dismissed`), never run.
  The settling is the aggregate's, one stream at a time, so two clicks
  at once cannot both pass it.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Bookmarks
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Live
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna

  @tasks :brain_turns

  @doc """
  What running a failed turn again would do, for the bell's button:
  `{:free_time, label}`, `{:round, label}`, `{:checkin, key, label}` or
  `{:chat, label}`.
  """
  @spec action(String.t(), map(), %{optional(String.t()) => String.t()}) :: tuple()
  def action(_resident_id, %{feedback_settlement: true}, _kinds),
    do: {:feedback, "Retry memory feedback"}

  def action(resident_id, failure, kinds) do
    case Map.get(kinds, failure.session_key) do
      "free_time" ->
        {:free_time, "Run free time now"}

      "round" ->
        {:round, "Run a round now"}

      _main_or_other ->
        case checkin(resident_id, failure) do
          %{key: key, label: label} -> {:checkin, key, "Run the #{label || key} check-in now"}
          nil -> {:chat, "Wake her now"}
        end
    end
  end

  defp checkin(id, failure) do
    Sunna.checkin_for_turn(id, Map.get(failure, :turn_ref)) ||
      if Map.get(failure, :surface_kind) in [:checkin, "checkin"],
        do: %{key: "legacy", label: "legacy"}
  end

  @doc "Runs one failed turn again: settled as retried, then started; `{:ok, label}`."
  @spec one(String.t(), String.t(), Actor.t()) :: {:ok, String.t()} | {:error, term()}
  def one(resident_id, turn_ref, %Actor{} = actor) do
    with {:ok, failure} <- open_failure(resident_id, turn_ref), do: retry(failure, actor)
  end

  defp retry(%{feedback_settlement: true} = failure, actor) do
    %{resident_id: id, session_key: key, turn_ref: ref} = failure

    with :ok <- settle_one(failure, actor, "retry memory feedback", "retry_feedback") do
      relabel_feedback(id, ref)
      Live.broadcast(id, key, {:turn_settled, ref})
      {:ok, label(action(id, failure, %{}))}
    end
  end

  defp retry(failure, actor) do
    %{resident_id: resident_id, turn_ref: turn_ref} = failure
    kinds = kinds(resident_id)
    what = action(resident_id, failure, kinds)

    with :ok <- reopen(resident_id, what, actor),
         :ok <- settle_one(failure, actor, "run again") do
      # The others the same turn answers, settled with it (brain#143).
      # One another click settled first is passed over: it is settled.
      for other <- open_failures(resident_id),
          other.turn_ref != turn_ref,
          purpose(action(resident_id, other, kinds), other) == purpose(what, failure),
          do: settle_one(other, actor, "answered by the run again of #{turn_ref}")

      start(resident_id, what, failure, actor)
      {:ok, label(what)}
    end
  end

  defp relabel_feedback(id, ref) do
    with {:ok, %{used: used}} <- Kumbukumbu.turn_learning({:resident, id}, id, ref),
         true <- Enum.any?(used, &(&1.source in ["list", "both"])) do
      Bookmarks.relabel(%{resident_id: id, turn_ref: ref})
    end
  end

  @doc "Runs every turn the provider refused for credit again, each purpose once; `{:ok, labels}`."
  @spec credits(String.t(), Actor.t()) :: {:ok, [String.t()]} | {:error, term()}
  def credits(resident_id, %Actor{} = actor) do
    failures = Enum.filter(open_failures(resident_id), &credits?(&1.reason))

    kinds = kinds(resident_id)

    with :ok <- reopen_all(resident_id, failures, kinds, actor),
         {:ok, _settled} <- settle(failures, actor) do
      # Each turn runs from a failure of its own group, so it carries
      # that group's seal.
      whats =
        failures
        |> Enum.map(&{action(resident_id, &1, kinds), &1})
        |> Enum.uniq_by(fn {what, failure} -> purpose(what, failure) end)

      for {what, failure} <- whats, do: start(resident_id, what, failure, actor)
      {:ok, Enum.map(whats, fn {what, _} -> label(what) end)}
    end
  end

  defp reopen_all(id, failures, kinds, actor) do
    Enum.reduce_while(failures, :ok, fn f, _ ->
      case reopen(id, action(id, f, kinds), actor) do
        :ok -> {:cont, :ok}
        err -> {:halt, err}
      end
    end)
  end

  # What one turn answers. For a chat failure its seal is part of it
  # (brain/needs_you#4): a sealed failure and an unsealed one, or two
  # sealed to different parties, are never answered by one turn.
  defp purpose({:chat, _label}, failure), do: {:chat, seal(failure)}
  defp purpose({:checkin, key, _label}, _failure), do: {:checkin, key}
  defp purpose({kind, _label}, _failure), do: kind

  @doc """
  A failure's seal, the one reading of it a retry makes (task #260's
  B2): the parties its row keeps; her alone when it is marked sealed and
  they are not known (a failure recorded before they were kept, or two
  seals on one turn); nil when it is not sealed.
  """
  @spec seal(map()) :: [String.t()] | nil
  def seal(failure) do
    case Map.get(failure, :sealed_parties) do
      [_ | _] = parties -> parties
      _none -> if Map.get(failure, :sealed) == true, do: ["resident:" <> failure.resident_id]
    end
  end

  defp label({:checkin, _key, label}), do: label
  defp label({_kind, label}), do: label

  defp reopen(id, {:checkin, key, _}, actor), do: Sunna.retry_checkin(id, key, actor)
  defp reopen(_, _, _), do: :ok

  defp start(_, {:checkin, _, _}, _, _), do: :ok

  defp start(resident_id, what, failure, actor) do
    Task.Supervisor.start_child(@tasks, fn -> run(resident_id, what, failure, actor) end)
  end

  defp run(resident_id, {:free_time, _}, _reason, actor),
    do: Sunna.retry_free_time(resident_id, actor)

  defp run(resident_id, {:round, _}, _reason, actor), do: Sunna.retry_round(resident_id, actor)

  # The rerun is sealed as the failed turn was (kumbukumbu/letters#3),
  # and its note says so.
  defp run(resident_id, {:chat, _}, failure, actor) do
    seal = seal(failure)
    surface = [surface_kind: Tools.normalize_surface_kind(Map.get(failure, :surface_kind))]

    Sunna.wake_main_now(
      resident_id,
      rerun_note(failure, seal),
      actor,
      if(seal, do: [{:sealed, seal} | surface], else: surface)
    )
  end

  @sealed_note "The turn that failed was answering a sealed letter, so this one is sealed too: your witness sees that it ran, never what it says. Nothing you say here is sent as a reply. To answer, use letter (action: send), with to as your housemate's name and in_reply_to as the letter's number; letter (action: list) shows your letters, the ones already read included."

  @doc "The note a main-chat rerun wakes her with: B4's words follow it when the rerun is sealed (brain/needs_you#4)."
  @spec rerun_note(map(), [String.t()] | nil) :: String.t()
  def rerun_note(failure, seal) do
    note =
      "A turn here failed earlier and your witness asked for it again (the failure: #{String.slice(failure.reason || "unknown", 0, 200)}). Pick up where it left off."

    if seal, do: note <> "\n\n" <> @sealed_note, else: note
  end

  defp settle(failures, actor) do
    results = for f <- failures, do: settle_one(f, actor, "run again")

    case Enum.find(results, &(&1 != :ok)) do
      nil -> {:ok, length(failures)}
      failed -> failed
    end
  end

  # Settled as retried, or refused in words when it already was.
  defp settle_one(f, actor, note, how \\ "retried") do
    case Kumbukumbu.resolve_failure(
           f.resident_id,
           f.session_key,
           f.turn_ref,
           how,
           note,
           actor
         ) do
      :ok -> :ok
      {:error, %{kind: :kumbukumbu_failure_settled}} -> settled(f.resident_id, f.turn_ref)
      {:error, _} = failed -> failed
    end
  end

  defp open_failure(resident_id, turn_ref) do
    case Enum.find(open_failures(resident_id), &(&1.turn_ref == turn_ref)) do
      nil -> settled(resident_id, turn_ref)
      f -> {:ok, f}
    end
  end

  # Why a failure is not open: run again or dismissed already, said so;
  # or never one.
  defp settled(resident_id, turn_ref) do
    case Kumbukumbu.failure(resident_id, turn_ref) do
      %{resolved_at: %DateTime{}, how: "retried"} ->
        {:error,
         Error.new(:brain_failure_retried, :brain_retry_failure_retried, turn_ref: turn_ref)}

      %{resolved_at: %DateTime{}} ->
        {:error,
         Error.new(:brain_failure_dismissed, :brain_retry_failure_dismissed, turn_ref: turn_ref)}

      _none ->
        {:error,
         Error.new(:brain_no_such_failure, :brain_retry_failure_absent, turn_ref: turn_ref)}
    end
  end

  defp open_failures(resident_id),
    do:
      {:resident, resident_id}
      |> Kumbukumbu.failures()
      |> Enum.filter(&(&1.resident_id == resident_id))

  defp kinds(resident_id),
    do: Map.new(Kumbukumbu.sessions({:resident, resident_id}), &{&1.key, &1.kind})

  @doc "Whether a failure's reason is the provider refusing for credit: a 402 that says so."
  @spec credits?(String.t() | nil) :: boolean()
  def credits?(reason) when is_binary(reason),
    do: String.contains?(reason, "402") and String.contains?(String.downcase(reason), "credit")

  def credits?(_reason), do: false
end
