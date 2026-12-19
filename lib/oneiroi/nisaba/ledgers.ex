defmodule Oneiroi.Nisaba.Ledgers do
  @moduledoc """
  The ledger's service functions: the command edge, where instants and
  the call's own id are made, and the metered call itself.

  A metered call is five steps in order, and the order is the design:
  the purpose is checked, the witness found, the key fetched, the budget
  line checked, and only then the provider called; the record is written
  after, and a record that fails to write is reported as a failure of
  the call, loudly, because a model call the ledger cannot explain is
  the one thing `non-asks.md` forbids.
  """
  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Config.Secret
  alias Oneiroi.Nisaba.Commands
  alias Oneiroi.Nisaba.Error
  alias Oneiroi.Nisaba.Halt
  alias Oneiroi.Nisaba.Insurance
  alias Oneiroi.Nisaba.Period
  alias Oneiroi.Nisaba.Provider.{Embedding, Request, Result, Usage}
  alias Oneiroi.Nisaba.Purpose
  alias Oneiroi.Nisaba.Router
  alias Oneiroi.Nisaba.Store
  alias Oneiroi.Scope

  # A record that did not write is sent again this many times in all,
  # under its own ref (nisaba#29): a bound, not measured.
  @record_tries 3

  # What a record's dispatch waits on (`Oneiroi.Nisaba.Router`, nisaba#28).
  @record_waits_on "the nisaba_ledger projection"

  def set_budget(resident_id, purpose, cap_nanos, period, %Actor{} = actor) do
    cond do
      purpose not in Purpose.all() ->
        {:error,
         Error.new(:nisaba_unknown_purpose, :nisaba_ledgers_budget_purpose, purpose: purpose)}

      period not in Period.all() ->
        {:error,
         Error.new(:nisaba_budget_period_invalid, :nisaba_ledgers_budget_period, purpose: purpose)}

      not (is_nil(cap_nanos) or (is_integer(cap_nanos) and cap_nanos >= 0)) ->
        {:error, Error.new(:nisaba_cap_invalid, :nisaba_ledgers_budget_cap, purpose: purpose)}

      true ->
        command = %Commands.SetBudget{
          actor: actor,
          at: Clock.now(),
          id: resident_id,
          purpose: purpose,
          cap_nanos: cap_nanos,
          period: period
        }

        case Router.dispatch(command) do
          {:ok, _} ->
            :ok

          {:error, reason} ->
            {:error,
             Error.caught(:nisaba_dispatch_failed, :nisaba_ledgers_set_budget_dispatch, reason)}
        end
    end
  end

  def budgets(resident_id, view) when view in [:witness, :resident] do
    now = Clock.now()

    Scope.resident(resident_id, fn ->
      lines = Map.new(Store.budgets(), &{&1.purpose, &1})

      windows =
        for purpose <- visible(view) do
          line = Map.get(lines, Atom.to_string(purpose))
          period = (line && Period.parse(line.period)) || :month
          {from, to} = Period.range(period, now)
          {purpose, line, period, from, to}
        end

      # Every purpose's spend in one read rather than one each.
      spent =
        Store.spent_each(for {p, _l, _period, f, t} <- windows, do: {Atom.to_string(p), f, t})

      for {purpose, line, period, _from, _to} <- windows do
        key = Period.key(period, now)

        %{
          purpose: purpose,
          cap_nanos: line && line.cap_nanos,
          period: period,
          period_key: key,
          spent_nanos: Map.fetch!(spent, Atom.to_string(purpose)),
          exceeded: line != nil and line.exceeded_period_key == key,
          set_at: line && line.set_at
        }
      end
    end)
  end

  def spend(resident_id, view, by, %DateTime{} = since)
      when view in [:witness, :resident] and by in [:purpose, :model, :actor] do
    purposes = Enum.map(visible(view), &Atom.to_string/1)
    Scope.resident(resident_id, fn -> Store.spend_by(by, since, purposes) end)
  end

  def call(resident_id, purpose, %Request{} = request, %Actor{} = actor) do
    request = tag(request, resident_id)
    metered(resident_id, purpose, actor, fn provider, key -> provider.complete(request, key) end)
  end

  def stream(resident_id, purpose, %Request{} = request, %Actor{} = actor, sink)
      when is_function(sink, 1) do
    request = tag(request, resident_id)
    Halt.clear()

    metered(resident_id, purpose, actor, fn provider, key ->
      provider.stream(request, key, sink)
    end)
  end

  @doc "Embeds the texts under `purpose` (`embeddings` but for a regression trial's retrieval) on the platform-pinned model; metered and recorded like a call."
  def embed(resident_id, model, texts, %Actor{} = actor, purpose)
      when is_binary(model) and is_list(texts) do
    metered(resident_id, purpose, actor, fn provider, key ->
      provider.embed(model, texts, key)
    end)
  end

  # The resident rides on the request's metadata so a provider can tell
  # whose call it is: the fake finds a per-resident script by it, and the
  # OpenRouter adapter does not send metadata at all.
  defp tag(%Request{metadata: metadata} = request, resident_id),
    do: %{request | metadata: Map.put(metadata || %{}, :resident_id, resident_id)}

  defp metered(resident_id, purpose, actor, run) do
    with :ok <- purpose_ok(purpose),
         {:ok, witness} <- witness_of(resident_id),
         {:ok, secret} <- Oneiroi.Gaia.key_for(witness),
         :ok <- within_budget(resident_id, purpose),
         {:ok, %{usage: %Usage{}} = result} <- taxonomy(run.(provider(), Secret.unwrap(secret))),
         :ok <- record(resident_id, purpose, result, actor) do
      {:ok, result}
    end
  end

  @doc "Whether a turn under `purpose` may run now: her line for it, or the lapse's policy, not spent (brain#160's fourth answer, for a runner's turn)."
  def check_budget(resident_id, purpose) do
    with :ok <- purpose_ok(purpose), do: within_budget(resident_id, purpose)
  end

  defp purpose_ok(purpose) do
    if purpose in Purpose.all(),
      do: :ok,
      else:
        {:error,
         Error.new(:nisaba_unknown_purpose, :nisaba_ledgers_call_purpose, purpose: purpose)}
  end

  defp witness_of(resident_id) do
    case Oneiroi.AgathosDaimon.fetch(resident_id) do
      {:ok, %{account_id: id}} when is_binary(id) -> {:ok, id}
      _other -> {:error, Error.new(:nisaba_no_witness, :nisaba_ledgers_witness_absent)}
    end
  end

  # No line for the purpose means no limit: the creation flow's "their
  # means" gift sets the lines, and a resident whose witness set none is
  # spending the witness's own key with the witness's own silence.
  defp within_budget(resident_id, purpose) do
    now = Clock.now()
    name = Atom.to_string(purpose)

    Scope.resident(resident_id, fn ->
      case {Store.subscription(), Store.budget(name)} do
        {%{state: "lapsed"} = sub, _line} ->
          under_policy(name, sub, now)

        {_sub, %{cap_nanos: cap, period: period}} when is_integer(cap) ->
          under_cap(name, cap, period, now)

        _no_cap ->
          :ok
      end
    end)
  end

  # Under a lapse the insurance policy is the budget (spec §6.11): the
  # witness's turns and free time each a week's bucket, nothing else
  # covered. The lines the witness set no longer apply; the floor does.
  defp under_policy(name, sub, now) do
    policy =
      Insurance.resolve(%{
        model: sub.policy_model,
        witness: sub.policy_witness,
        free_time: sub.policy_free_time,
        term: sub.policy_term
      })

    case name do
      "chat" ->
        under_cap(name, policy.witness_nanos_week || 0, "week", now)

      "free_time" ->
        under_cap(name, policy.free_time_nanos_week || 0, "week", now)

      _other ->
        {:error, Error.new(:nisaba_lapsed, :nisaba_ledgers_lapsed_uncovered, purpose: name)}
    end
  end

  defp under_cap(name, cap, period, now) do
    {from, to} = Period.range(Period.parse(period) || :month, now)

    if Store.spent(name, from, to) >= cap,
      do:
        {:error,
         Error.new(:nisaba_budget_exceeded, :nisaba_ledgers_budget_spent,
           purpose: name,
           period: period
         )},
      else: :ok
  end

  defp provider, do: Config.fetch!(:nisaba, :provider)

  defp taxonomy({:ok, %Result{}} = ok), do: ok
  defp taxonomy({:ok, %Embedding{}} = ok), do: ok

  # The adapters answer sited errors; they pass. A reply a test scripts
  # in the port's older tagged shape (`Fake.script/2`) is wrapped here,
  # once, as the adapter would have answered it: the status and the
  # provider's words kept, since the brain shows them (brain#39), and
  # anything else of the reason only by its class.
  defp taxonomy({:error, %Error{}} = failed), do: failed

  defp taxonomy({:error, {:transport, detail} = reason}),
    do:
      {:error,
       Error.caught(
         :nisaba_provider_failed,
         :nisaba_ledgers_tagged_transport,
         reason,
         status(detail)
       )}

  defp taxonomy({:error, {:schema_invalid, detail} = reason}),
    do:
      {:error,
       Error.caught(
         :nisaba_request_refused,
         :nisaba_ledgers_tagged_refused,
         reason,
         status(detail)
       )}

  defp taxonomy({:error, reason}),
    do: {:error, Error.caught(:nisaba_provider_failed, :nisaba_ledgers_provider_unsited, reason)}

  defp status({:status, _status, message} = reason) when is_binary(message), do: [reason: reason]
  defp status(_other), do: []

  # A completion or an embedding: both carry a model and a usage, and the
  # ledger records them the same way (an embedding has no completion).
  defp record(resident_id, purpose, %{usage: %Usage{}} = result, actor) do
    command = %Commands.RecordModelCall{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      ref: Ecto.UUID.generate(),
      purpose: purpose,
      model: result.model,
      prompt_tokens: result.usage.prompt_tokens,
      completion_tokens: result.usage.completion_tokens,
      cost_nanos: result.usage.cost_nanos,
      estimated: result.usage.estimated,
      runtime: "platform"
    }

    dispatch_record(command, @record_tries)
  end

  @doc """
  A turn a runner answered on her witness's machine (brain#159, #160): one
  line with the exact model that ran, the tokens the backend reported, and
  `cost_nanos` the brain priced them at the catalog's API price, marked an
  estimate, runtime `runner`. It counts against her budget lines exactly
  as a platform call does; `runtime` lets spend show it apart.
  """
  def record_runner(resident_id, purpose, model, usage, cost_nanos, %Actor{} = actor) do
    if purpose in Purpose.all() do
      dispatch_record(
        %Commands.RecordModelCall{
          actor: actor,
          at: Clock.now(),
          id: resident_id,
          ref: Ecto.UUID.generate(),
          purpose: purpose,
          model: model,
          prompt_tokens: Map.get(usage, :input_tokens) || 0,
          completion_tokens: Map.get(usage, :output_tokens) || 0,
          cost_nanos: cost_nanos,
          estimated: true,
          runtime: "runner"
        },
        @record_tries
      )
    else
      {:error,
       Error.new(:nisaba_unknown_purpose, :nisaba_ledgers_runner_purpose, purpose: purpose)}
    end
  end

  # Three ways a record's dispatch ends (nisaba#29). Written: done. Written
  # and its projection had not folded it within the wait: done too, since
  # Commanded appends before it waits, so the event and its cost are in
  # the log and the projection folds them when it catches up; a warning,
  # naming the call and what was waited on, never a failure of the call.
  # Anything else may or may not have written: sent again under the same
  # ref, which the aggregate answers with nothing when it has it
  # (`Ledger`), and only when every try fails is the call reported
  # unrecorded, naming what it was.
  defp dispatch_record(command, tries_left) do
    case Router.dispatch(command) do
      {:ok, _events} ->
        :ok

      {:error, :consistency_timeout} ->
        Logger.warning(
          "nisaba: a model call was recorded, and the ledger's projection had not folded it " <>
            "within the wait (#{facts(command)}; waited on #{@record_waits_on}); its cost is " <>
            "in the log and the projection folds it when it catches up",
          component: "nisaba"
        )

        :ok

      {:error, _reason} when tries_left > 1 ->
        dispatch_record(command, tries_left - 1)

      {:error, reason} ->
        e = Error.caught(:nisaba_not_recorded, :nisaba_ledgers_record_dispatch, reason)

        # What the call was, never what it said: the purpose, the model,
        # the tokens and the cost, the call's ref and the turn it ran in.
        Logger.error(
          "nisaba: a model call was made and not recorded after #{@record_tries} tries " <>
            "(#{facts(command)})",
          [component: "nisaba"] ++ Oneiroi.Error.metadata(e)
        )

        {:error, e}
    end
  end

  # The call as a log line names it: whose, what for, on which model, its
  # tokens and cost, its ref, and the turn it ran in when it ran in one
  # (the brain puts the turn on the process's log metadata, brain#142).
  defp facts(%Commands.RecordModelCall{} = c) do
    turn =
      case Keyword.take(Logger.metadata(), [:turn_ref, :session_key]) do
        [] -> "outside a turn"
        named -> Enum.map_join(named, ", ", fn {k, v} -> "#{k} #{v}" end)
      end

    "resident #{c.id}, #{c.purpose}, model #{c.model}, " <>
      "#{c.prompt_tokens} prompt + #{c.completion_tokens || 0} completion tokens, " <>
      "#{c.cost_nanos} nano-dollars#{if c.estimated, do: " (estimated)", else: ""}, " <>
      "call #{c.ref}, #{turn}"
  end

  defp visible(view), do: Purpose.visible(view)
end
