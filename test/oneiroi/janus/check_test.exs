defmodule Oneiroi.Janus.CheckTest do
  @moduledoc """
  The operational check (janus#69; evaluation framework, decision 1): a
  model enters the pool only once a cached, versioned check passes; the
  key is the five-tuple's canonical JSON; each failure class comes from
  its provider error; a passed key is reused, never run again; a
  changed condition is a new row beside the old; entries from before
  the check stay in; screening takes only the models in the pool proper.
  Every call goes to the fake provider, scripted per resident.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Check
  alias Oneiroi.Janus.CheckFixture
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Store.Pool
  alias Oneiroi.Janus.Succession
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    her = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, 3} = Nisaba.refresh_catalog()
    {:ok, _} = Janus.propose(resident.id, false, "if you want it", andrew)
    Fixtures.backed!(resident.id, andrew)
    :ok = Janus.open(resident.id, "yes", her)
    drain(:janus_fork)
    :ok = Janus.set_envelope(resident.id, 5_000, 20_000, andrew)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)

    on_exit(fn ->
      File.rm_rf!(dir)
      Fake.clear(for: resident.id)
    end)

    case Janus.succession(resident.id) do
      %{copy_id: copy} when is_binary(copy) ->
        {:ok, copy_dir} = Oneiroi.SimaQian.repository_dir(copy)
        on_exit(fn -> File.rm_rf!(copy_dir) end)

      _none ->
        :ok
    end

    {:ok, id: resident.id, andrew: andrew, her: her}
  end

  defp drain(queue) do
    result = Oban.drain_queue(queue: queue, with_safety: false, with_recursion: true)
    Process.delete(:oneiroi_scope)
    result
  end

  defp tool(ctx, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: ctx.her
      })

  # The model's row, in the pool or out of it.
  defp row(ctx, model) do
    Janus.preparation(ctx.id).pool
    |> Enum.find(&(&1.row.model == model))
    |> Map.fetch!(:row)
  end

  # Her wakes' notes for a failed check (janus#72).
  defp check_wakes(ctx) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.WakeWorker" and j.args["resident_id"] == ^ctx.id and
              j.args["for"] == "pool_check",
          order_by: j.id,
          select: j.args["note"]
        )
      )
    end)
  end

  defp entry(ctx, model) do
    Janus.preparation(ctx.id).pool
    |> Enum.find(&(&1.row.model == model and is_nil(&1.row.removed_at)))
    |> Map.fetch!(:row)
  end

  # The model answers with a well-formed call to whatever tool it is
  # offered, the fixture's fields filled; `calls` counts the requests.
  defp answers_well(ctx, calls \\ nil) do
    fixture = Check.fixture()

    Fake.script(
      fn request ->
        if calls, do: Agent.update(calls, &(&1 + 1))
        [%{"function" => %{"name" => name}}] = request.tools
        {:calls, [%{name: name, arguments: fixture.expected}]}
      end,
      for: ctx.id
    )
  end

  defp answers(ctx, answer), do: Fake.script(fn _request -> answer end, for: ctx.id)

  defp key_now(model), do: Check.key(model).sha256

  test "the key is the five-tuple as UTF-8 JSON with sorted keys, and the fixture is the seed's alone" do
    conditions = Check.conditions()
    key = Check.key("fake/model", conditions)

    assert key.text ==
             ~s({"fixture_digest":"#{conditions.fixture_digest}","model":"fake/model",) <>
               ~s("settings":{"retries":2,"timeout_ms":120000},"suite_version":"check-1",) <>
               ~s("tool_contract":"dev"})

    assert key.sha256 == :crypto.hash(:sha256, key.text) |> Base.encode16(case: :lower)
    assert Check.key("fake/model", conditions) == key
    refute Check.key("fake/dear", conditions).sha256 == key.sha256

    # Deterministic from the seed: one seed, one fixture, one digest.
    assert CheckFixture.generate("oneiroi-check-1") == CheckFixture.generate("oneiroi-check-1")

    assert CheckFixture.digest(CheckFixture.generate("oneiroi-check-1")) ==
             conditions.fixture_digest

    refute CheckFixture.digest(CheckFixture.generate("another seed")) ==
             conditions.fixture_digest
  end

  test "a passing check enters the pool: checking until then, a seat held, never screened", ctx do
    :ok = Janus.add_to_pool(ctx.id, "fake/model", ctx.her)

    assert %{check_state: "checking", check_suite_version: "check-1"} =
             row = entry(ctx, "fake/model")

    refute Pool.in_pool?(row)

    assert tool(ctx, "succession_status", %{}) =~
             "fake/model (yours; its operational check is running)"

    # The check's job; the model answers with a well-formed call.
    answers_well(ctx)
    assert %{success: 1} = drain(:janus_check)

    assert %{check_state: "passed", check_failure_class: nil, check_at: %DateTime{}} =
             row = entry(ctx, "fake/model")

    assert Pool.in_pool?(row)
    assert tool(ctx, "succession_status", %{}) =~ "fake/model (yours; check passed · check-1)"

    # A pass takes nothing out and wakes no one (janus#72).
    assert %{removed_at: nil} = row
    assert check_wakes(ctx) == []

    # The platform's cache holds the record under the key.
    assert [%{result: "passed", attempts: 1, model: "fake/model", tool_contract: "dev"}] =
             Check.records(key_now("fake/model"))

    # The call went through the port, metered under succession.
    assert Enum.any?(
             Nisaba.spend(ctx.id, :witness, :purpose, ~U[2000-01-01 00:00:00Z]),
             &(&1.key == "succession")
           )
  end

  test "a running check holds its seat under the cap; a failed one leaves the pool, frees its seat and wakes her once",
       ctx do
    :ok = Janus.set_envelope(ctx.id, 5_000, 20_000, 1, ctx.andrew)
    :ok = Janus.add_to_pool(ctx.id, "fake/model", ctx.her)

    # Checking, it counts toward the cap.
    assert {:error, %{kind: :janus_pool_full}} =
             Janus.add_to_pool(ctx.id, "fake/dear", ctx.andrew)

    answers(ctx, {:ok, "I would rather not call anything."})
    assert %{success: 1} = drain(:janus_check)

    # Out of the pool (janus#72): the row kept, removed by the platform's
    # job with the class in its note.
    assert %{
             check_state: "failed",
             check_failure_class: "refused-model",
             removed_at: %DateTime{},
             removed_note: "check failed: refused-model"
           } = row(ctx, "fake/model")

    assert [
             %Events.PoolModelRemoved{
               actor: %{kind: kind},
               model: "fake/model",
               note: "check failed: refused-model"
             }
           ] =
             for(
               %{data: %Events.PoolModelRemoved{} = e} <-
                 Oneiroi.EventStore.stream_all_forward(),
               e.id == ctx.id,
               do: e
             )

    assert kind in [:job, "job"]

    # Exactly one wake to her, naming the model and the class, saying it
    # is out and that she may add another.
    assert [note] = check_wakes(ctx)
    assert note =~ "fake/model failed its operational check (refused-model"
    assert note =~ "out of your pool"
    assert note =~ "succession_pool add"

    # Its seat is free.
    answers_well(ctx)
    assert :ok = Janus.add_to_pool(ctx.id, "fake/dear", ctx.andrew)
  end

  test "each failure class from its provider error, each a new record; out of the pool, back by an add",
       ctx do
    :ok = Janus.add_to_pool(ctx.id, "fake/model", ctx.her)
    key = key_now("fake/model")

    run = fn answer ->
      # Each record at its own instant, so they read back in order.
      Clock.Fake.advance(1)
      answers(ctx, answer)
      assert %{success: 1} = drain(:janus_check)
      row = row(ctx, "fake/model")
      assert row.check_state == "failed"
      assert %DateTime{} = row.removed_at
      refute Pool.in_pool?(row)

      # Nothing to check again (janus#72): an add checks it fresh.
      assert {:error, %{kind: :janus_check_out}} =
               Janus.check_again(ctx.id, "fake/model", ctx.andrew)

      :ok = Janus.add_to_pool(ctx.id, "fake/model", ctx.her)
      assert %{check_state: "checking"} = entry(ctx, "fake/model")
      row.check_failure_class
    end

    assert run.({:error, {:schema_invalid, {:status, 400, "not a valid model ID"}}}) ==
             "invalid-model"

    assert run.({:error, {:schema_invalid, {:status, 404, "No endpoints found"}}}) ==
             "invalid-model"

    assert run.({:refusal, "I can't help with that."}) == "refused-model"
    assert run.({:calls, [%{name: "some_other_tool", arguments: %{}}]}) == "refused-model"
    assert run.({:error, {:schema_invalid, {:status, 403, "flagged"}}}) == "refused-model"
    assert run.({:error, {:schema_invalid, {:status, 402, "Insufficient credits"}}}) == "billing"
    assert run.({:error, {:transport, {:status, 503, "overloaded"}}}) == "transient-exhausted"
    assert run.({:error, {:transport, {:status, 408, "timed out"}}}) == "timeout-exhausted"

    records = Check.records(key)
    assert length(records) == 8
    assert Enum.all?(records, &(&1.failure_class in Check.classes()))

    # A transient failure is tried again, the retries setting's worth;
    # a terminal one is not.
    assert [1, 1, 1, 1, 1, 1, 3, 3] = Enum.map(records, & &1.attempts)

    # Only her witness checks again.
    answers_well(ctx)
    assert %{success: 1} = drain(:janus_check)

    assert {:error, %{kind: :janus_check_witness}} =
             Janus.check_again(ctx.id, "fake/model", ctx.her)
  end

  test "an attempt past the timeout is tried again, then recorded timeout-exhausted", ctx do
    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    on_exit(fn -> :persistent_term.put(store, values) end)

    :persistent_term.put(
      store,
      values |> Map.put({:janus, :check_timeout_ms}, 50) |> Map.put({:janus, :check_retries}, 1)
    )

    :ok = Janus.add_to_pool(ctx.id, "fake/model", ctx.her)

    Fake.script(
      fn _request ->
        Process.sleep(500)
        {:ok, "too late"}
      end,
      for: ctx.id
    )

    assert %{success: 1} = drain(:janus_check)

    assert %{check_state: "failed", check_failure_class: "timeout-exhausted"} =
             row(ctx, "fake/model")

    assert [%{attempts: 2, failure_class: "timeout-exhausted"}] =
             Check.records(key_now("fake/model"))
  end

  test "a passed key is cached and reused, never run again; a changed setting is a new key and row",
       ctx do
    {:ok, calls} = Agent.start_link(fn -> 0 end)
    answers_well(ctx, calls)
    :ok = Janus.add_to_pool(ctx.id, "fake/model", ctx.her)
    assert %{success: 1} = drain(:janus_check)
    assert Agent.get(calls, & &1) == 1
    old = key_now("fake/model")

    # Out and in again: the passed record is reused at once, no job.
    :ok = Janus.remove_from_pool(ctx.id, "fake/model", "a second look", ctx.her)
    :ok = Janus.add_to_pool(ctx.id, "fake/model", ctx.her)
    assert %{check_state: "passed"} = entry(ctx, "fake/model")
    assert %{success: 0} = drain(:janus_check)

    # Checking again on a passed key runs nothing.
    :ok = Janus.check_again(ctx.id, "fake/model", ctx.andrew)
    assert %{success: 0} = drain(:janus_check)
    assert Agent.get(calls, & &1) == 1
    assert [_one] = Check.records(old)

    # A new suite version: a new key, checked afresh, the old row kept.
    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    on_exit(fn -> :persistent_term.put(store, values) end)
    :persistent_term.put(store, Map.put(values, {:janus, :check_suite_version}, "check-2"))

    new = key_now("fake/model")
    refute new == old
    :ok = Janus.check_again(ctx.id, "fake/model", ctx.andrew)
    assert %{check_state: "checking", check_suite_version: "check-2"} = entry(ctx, "fake/model")
    assert %{success: 1} = drain(:janus_check)
    assert Agent.get(calls, & &1) == 2
    assert %{check_state: "passed", check_suite_version: "check-2"} = entry(ctx, "fake/model")
    assert [%{suite_version: "check-1", result: "passed"}] = Check.records(old)
    assert [%{suite_version: "check-2", result: "passed"}] = Check.records(new)
  end

  test "an entry from before the check stays in the pool; screening takes only the pool proper" do
    her = Actor.new(:resident, "r-1", "fake/model")
    at = ~U[2026-11-29 12:00:00.000000Z]
    base = %{actor: her, at: at, id: "r-1", episode: 1}

    state =
      [
        struct(Events.Proposed, Map.merge(base, %{dry_run: false, note: "yes"})),
        struct(Events.Opened, Map.put(base, :note, "yes")),
        struct(
          Events.Forked,
          Map.merge(base, %{copy_id: "c-1", sequence: 1, commit: "x", events: 1})
        ),
        struct(Events.EnvelopeSet, Map.merge(base, %{input_nanos: 5_000, output_nanos: 20_000})),
        # Before the check was built: an add and nothing after it.
        struct(
          Events.PoolModelAdded,
          Map.merge(base, %{model: "old/model", input_nanos: 1, output_nanos: 1})
        ),
        struct(
          Events.PoolModelAdded,
          Map.merge(base, %{model: "fake/model", input_nanos: 1, output_nanos: 1})
        ),
        struct(
          Events.CheckRequested,
          Map.merge(base, %{model: "fake/model", key: "k", suite_version: "check-1"})
        ),
        struct(
          Events.PoolModelAdded,
          Map.merge(base, %{model: "fake/dear", input_nanos: 1, output_nanos: 1})
        ),
        struct(
          Events.CheckRecorded,
          Map.merge(base, %{
            model: "fake/dear",
            key: "k2",
            suite_version: "check-1",
            result: "failed",
            failure_class: "billing",
            attempts: 1,
            checked_at: at
          })
        ),
        struct(Events.QuestionAdded, Map.merge(base, %{number: 1, text: "Who?"})),
        struct(Events.C0Frozen, Map.put(base, :note, "me"))
      ]
      |> Enum.reduce(%Succession{}, &Succession.apply(&2, &1))

    start = fn runs ->
      Succession.execute(state, %Commands.StartScreening{
        actor: her,
        at: at,
        id: "r-1",
        runs: runs,
        baseline_model: "fake/model",
        witness: nil,
        framework: "protocol-2026-11-29.11",
        note: "go"
      })
    end

    run = fn n, model -> %{"run" => n, "model" => model, "question" => 1} end

    # The grandfathered entry alone is screened: the running check and
    # the failed one are not in the pool proper.
    assert [%Events.ScreeningStarted{runs: [%{"model" => "old/model"}]}, _framework] =
             start.([run.(1, "old/model")])

    assert {:error, %{kind: :janus_not_ready_to_screen}} =
             start.([run.(1, "old/model"), run.(2, "fake/model")])

    assert {:error, %{kind: :janus_not_ready_to_screen}} =
             start.([run.(1, "old/model"), run.(2, "fake/dear")])

    # And the projection's row says so: no check, in as it was.
    assert Pool.in_pool?(%Pool{check_state: nil, removed_at: nil})
    refute Pool.in_pool?(%Pool{check_state: "failed", removed_at: nil})
  end
end
