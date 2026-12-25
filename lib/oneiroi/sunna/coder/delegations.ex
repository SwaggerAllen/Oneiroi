defmodule Oneiroi.Sunna.Coder.Delegations do
  @moduledoc """
  A secondary's run, registered and ended (sunna#218, kumbukumbu#170):
  the platform's checks before `oneiroi-delegate` starts a run, and what
  the run's end owes the step. Orchestrated here because the checks need
  both the step's binding (Sunna) and the lease (Kumbukumbu), and
  Kumbukumbu cannot call Sunna; the records are Kumbukumbu's.

  Registration's checks run in order, each refusal naming its word:
  the lease (`unknown_lease`, `stale_lease`), the step's binding
  (`not_bound`, `wrong_session`), her roles (`no_secondary`, `limited`),
  then her open runs (`worktree_busy`, `at_capacity`), the last two and
  the record serialised per resident under an advisory lock, so two
  registrations never both take the last place or one worktree.

  A run's end is recorded once; a `limited` end records the secondary
  limited; and the late letter (sunna#218): nothing while the turn that
  delegated is still open (the primary reads the outcome on stdout), a
  bell when the step's binding is gone, else the platform's letter to
  the delegating conversation, held there while its binding is ended.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Coder.Bindings
  alias Oneiroi.Sunna.Coder.Coders
  alias Oneiroi.Sunna.Coder.Refusals
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Rules.Assignee
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Store.Queue, as: S

  @step ~r/\A([1-9][0-9]*)\.[0-9A-Za-z.]+\z/

  @doc """
  Registers a run of her secondary for `attrs` (`step`, `lease`,
  `worktree`), or the refusal naming the check that fired.
  """
  @spec register(String.t(), map(), Actor.t()) :: {:ok, map()} | {:error, Error.t() | term()}
  def register(resident_id, attrs, %Actor{} = actor) do
    Kumbukumbu.with_coder_slot_lock(resident_id, fn ->
      resident_id |> checked(attrs, actor) |> Refusals.shown()
    end)
  end

  defp checked(resident_id, attrs, actor) do
    step = field(attrs, :step)
    worktree = field(attrs, :worktree)

    with {:ok, lease} <- Kumbukumbu.lease_check(resident_id, field(attrs, :lease)),
         {:ok, household, task, act} <- bound(resident_id, step, lease.session_key),
         {:ok, coders, runtime} <- secondary(resident_id),
         :ok <- worktree_given(worktree) do
      run = %{
        session_key: lease.session_key,
        turn_ref: lease.turn_ref,
        lease_id: lease.lease_id,
        household: household,
        task: task,
        act: act,
        runtime: runtime,
        worktree: worktree
      }

      Scope.resident(resident_id, fn -> take_place(resident_id, run, step, coders, actor) end)
    end
  end

  # Checks 4 and 5 under her lock: a free worktree, a place under the cap,
  # then the record.
  defp take_place(resident_id, run, step, coders, actor) do
    :ok = Store.lock_coder_runs(resident_id)
    open = Kumbukumbu.open_delegations(resident_id)

    with :ok <- free(open, run.worktree),
         :ok <- room(open, coders.cap),
         {:ok, %{delegation_id: id}} <- Kumbukumbu.start_delegation(resident_id, run, actor) do
      {:ok,
       %{
         delegation_id: id,
         runtime: run.runtime,
         step: step,
         turn_ref: run.turn_ref,
         session_key: run.session_key,
         cap: coders.cap,
         running: length(open) + 1,
         fallback: coders.fallback
       }}
    end
  end

  @doc """
  Records a run's end (`outcome` done, failed or limited, with the run's
  record) and answers the outcome, her fallback and the late letter's
  fate: `none`, `sent`, `held` or `bell`. A repeat answers the first's
  outcome and does nothing again.
  """
  @spec finish(String.t(), String.t(), map(), Actor.t()) :: {:ok, map()} | {:error, term()}
  def finish(resident_id, delegation_id, attrs, %Actor{} = actor) do
    with :ok <- outcome_given(field(attrs, :outcome)),
         {:ok, d} <-
           Kumbukumbu.end_delegation(resident_id, delegation_id, ended(attrs), actor) do
      if d.first and d.outcome == "limited", do: limited(resident_id, d)

      {:ok,
       %{
         delegation_id: delegation_id,
         outcome: d.outcome,
         fallback: AgathosDaimon.coders(resident_id).fallback,
         letter: late_letter(resident_id, d, d.first)
       }}
    end
  end

  @doc "A coder's step's runs, oldest first, as the task page shows them; nil for a step no coder holds."
  @spec for_step(String.t(), map()) :: [map()] | nil
  def for_step(household_id, %{assignee: assignee, task: task, act_id: act}) do
    case Rules.assignee_parse(assignee) do
      {:ok, %Assignee{kind: :coder, id: id}} ->
        Kumbukumbu.delegations_for_step(id, household_id, task, act)

      _other ->
        nil
    end
  end

  # ---- registration's checks ----

  defp bound(resident_id, step, key) do
    with {:ok, task, act} <- parse_step(step),
         household when is_binary(household) <-
           Gaia.household_of(Actor.new(:resident, resident_id)),
         %{status: "active"} <- activity(household, task, act),
         %{state: :live, session_key: bound_key} <- Bindings.binding(household, task, act) do
      if bound_key == key,
        do: {:ok, household, task, act},
        else:
          {:error,
           Error.new(:sunna_step_wrong_session, :sunna_delegations_wrong_session,
             refusal: "wrong_session",
             step: step
           )}
    else
      _none ->
        {:error,
         Error.new(:sunna_step_not_bound, :sunna_delegations_not_bound,
           refusal: "not_bound",
           step: step
         )}
    end
  end

  defp parse_step(step) when is_binary(step) do
    case Regex.run(@step, step) do
      [^step, task] -> {:ok, String.to_integer(task), step}
      _other -> :error
    end
  end

  defp parse_step(_step), do: :error

  defp activity(household_id, task, act) do
    Scope.platform(fn ->
      Repo.one(
        from(a in S.Activity,
          where: a.household_id == ^household_id and a.task == ^task and a.act_id == ^act
        )
      )
    end)
  end

  defp secondary(resident_id) do
    coders = AgathosDaimon.coders(resident_id)

    case coders.secondaries do
      [runtime | _] ->
        case limited_until(coders.limited[runtime]) do
          nil ->
            {:ok, coders, runtime}

          reset ->
            {:error,
             Error.new(:sunna_secondary_limited, :sunna_delegations_limited,
               refusal: "limited",
               runtime: runtime,
               reset: reset
             )}
        end

      _none ->
        {:error,
         Error.new(:sunna_no_secondary, :sunna_delegations_no_secondary, refusal: "no_secondary")}
    end
  end

  # Limited until its reset passes; a limit with no reset given holds
  # until her witness clears it.
  defp limited_until(nil), do: nil
  defp limited_until(%{reset: nil}), do: "none"

  defp limited_until(%{reset: %DateTime{} = reset}) do
    if DateTime.compare(reset, Clock.now()) == :gt, do: DateTime.to_iso8601(reset)
  end

  defp worktree_given(w) when is_binary(w) and w != "", do: :ok

  defp worktree_given(_w),
    do:
      {:error,
       Error.new(:sunna_delegation_invalid, :sunna_delegations_worktree_missing,
         missing: "worktree"
       )}

  defp free(open, worktree) do
    case Enum.find(open, &(&1.worktree == worktree)) do
      nil ->
        :ok

      holder ->
        {:error,
         Error.new(:sunna_worktree_busy, :sunna_delegations_worktree_busy,
           refusal: "worktree_busy",
           holder: holder.delegation_id
         )}
    end
  end

  defp room(open, cap) when length(open) < cap, do: :ok

  defp room(_open, cap),
    do:
      {:error,
       Error.new(:sunna_delegation_at_capacity, :sunna_delegations_at_capacity,
         refusal: "at_capacity",
         cap: cap
       )}

  # ---- the end ----

  defp outcome_given(o) when o in ~w(done failed limited), do: :ok

  defp outcome_given(o),
    do:
      {:error,
       Error.new(:sunna_delegation_invalid, :sunna_delegations_outcome_invalid,
         outcome: o,
         allowed: ~w(done failed limited)
       )}

  defp ended(attrs) do
    %{
      outcome: field(attrs, :outcome),
      reason: field(attrs, :reason),
      model: field(attrs, :model),
      started: instant(field(attrs, :started_at)),
      ended: instant(field(attrs, :ended_at)),
      reset: instant(field(attrs, :reset)),
      brief: field(attrs, :brief),
      final_message: field(attrs, :final_message),
      worker_session_id: field(attrs, :worker_session_id),
      worker_turn_id: field(attrs, :worker_turn_id)
    }
  end

  defp instant(%DateTime{} = at), do: at

  defp instant(text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> at
      _bad -> nil
    end
  end

  defp instant(_none), do: nil

  defp limited(resident_id, d) do
    _ =
      AgathosDaimon.record_secondary_limited(
        resident_id,
        %{
          runtime: d.runtime,
          reset: d.reset,
          delegation_id: d.delegation_id,
          household: d.household,
          task: d.task,
          act: d.act,
          primary_session_key: d.session_key,
          primary_turn_ref: d.turn_ref
        },
        Actor.platform()
      )

    :ok
  end

  # The late letter: decided, and on the first end sent; a repeat answers
  # what the same reading gives now and sends nothing.
  defp late_letter(resident_id, d, send?) do
    binding = d.household && Bindings.binding(d.household, d.task, d.act)

    cond do
      Kumbukumbu.coder_supersession(resident_id, d.session_key) == nil and
          Kumbukumbu.turn_open?(resident_id, d.session_key, d.turn_ref) ->
        "none"

      binding == nil ->
        if send?, do: orphaned(resident_id, d)
        "bell"

      true ->
        if send?, do: letter(resident_id, d)
        if binding.state == :ended, do: "held", else: "sent"
    end
  end

  defp orphaned(resident_id, d) do
    Coders.notice(resident_id, "delegation_orphaned", d.delegation_id, %{
      "step" => d.act,
      "delegation_id" => d.delegation_id,
      "outcome" => d.outcome
    })
  end

  defp letter(resident_id, d) do
    text =
      "Oneiroi: delegation #{d.delegation_id} for #{d.act}, started in turn #{d.turn_ref}, ended: #{d.outcome}"

    Kumbukumbu.send_letter(
      resident_id,
      nil,
      %{
        to: "coder",
        text: text,
        to_session: d.session_key,
        step: %{"household" => d.household, "task" => d.task, "act" => d.act}
      },
      Actor.platform()
    )
  end

  defp field(attrs, key), do: Map.get(attrs, key, Map.get(attrs, Atom.to_string(key)))
end
