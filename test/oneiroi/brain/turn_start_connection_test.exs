defmodule Oneiroi.Brain.TurnStartConnectionTest do
  @moduledoc """
  No call leaves the node while a turn's start holds a pooled connection
  (apsu#69's batches): neither the repository's reads, which go to Gitea
  over HTTP in every real build, nor the provider's. In production on
  2026-12-21 the common recall's read transaction read the noun book, the
  portrait migration and every registered document from Gitea; the
  pool's 15-second checkout of that one transaction expired mid-read and
  every turn of a long-lived resident failed to start. The transactions
  a turn's start opens are bounded too, so a split that leaves each read
  its own transaction shows here as well.
  """
  # Sync: the transactions are counted from this process's statements,
  # and the turn folds on the test's connection.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  # Measured at 99 (the platform's turn, its capture included) and 91
  # (an adapter's turn start) on this seed, 95 and 85 while the
  # repository was read inside the recall's transaction: room for a
  # read or two, not for one transaction per record. With the splat
  # (kumbukumbu/retrieval#11) measured at 120 and 106: its traversal's
  # hops read in transactions of their own, a few a hop and branch,
  # since a hop may read the repository between them; never one a record.
  # At 127 once the first branch follows citations both ways
  # (kumbukumbu/edges#2): its inward links read in the hop's own.
  @transactions 132

  defmodule Probe do
    @moduledoc "Tells the test whose process made a call while a transaction was open there."
    def report(kind, call) do
      to = [self() | Process.get(:"$callers", [])]
      for pid <- to, do: send(pid, {:call, kind, call})

      if Oneiroi.Repo.in_transaction?() do
        {:current_stacktrace, stack} = Process.info(self(), :current_stacktrace)
        for pid <- to, do: send(pid, {:held, kind, call, stack})
      end

      :ok
    end
  end

  defmodule Repos do
    @moduledoc "The local repositories, each call checked for an open transaction."
    alias Oneiroi.SimaQian.Repos.Adapter
    alias Oneiroi.SimaQian.Repos.Local

    @behaviour Adapter

    for {name, arity} <- Adapter.behaviour_info(:callbacks) do
      args = Macro.generate_arguments(arity, __MODULE__)

      @impl true
      def unquote(name)(unquote_splicing(args)) do
        Probe.report(:repository, unquote(name))
        Local.unquote(name)(unquote_splicing(args))
      end
    end
  end

  defmodule Provider do
    @moduledoc "The fake provider, each call checked for an open transaction."
    @behaviour Oneiroi.Nisaba.Provider

    @impl true
    def complete(request, key), do: probed(:complete, fn -> Model.complete(request, key) end)
    @impl true
    def stream(request, key, sink),
      do: probed(:stream, fn -> Model.stream(request, key, sink) end)

    @impl true
    def embed(model, texts, key), do: probed(:embed, fn -> Model.embed(model, texts, key) end)
    @impl true
    def models, do: Model.models()

    defp probed(call, fun) do
      Probe.report(:provider, call)
      fun.()
    end
  end

  setup do
    witness = Fixtures.account!()
    row = Fixtures.resident!(witness)
    id = row.id
    user = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", user)
    {:ok, main} = Kumbukumbu.main_session(id, witness.id, user)
    {:ok, dir} = SimaQian.repository_dir(id)
    on_exit(fn -> File.rm_rf!(dir) end)
    Model.clear()
    on_exit(fn -> Model.clear(for: id) end)
    Model.reply("I hear you.", for: id)

    # What the turn's start reads from the repository: a classified
    # document, today's journal (its citation pinned from the history)
    # and the noun book (absent, so the portraits are listed for its
    # migration).
    {:ok, _} = Seshat.write(id, "wiki/heron.md", "the heron by the water", brain)
    {:ok, _} = Seshat.classify(id, "wiki/heron.md", nil, nil, "common", brain)
    {:ok, _} = Seshat.journal_add(id, nil, "note", "a heron in the garden today", brain)
    {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(id, main, "hello from the garden", user)

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        id,
        %{session_key: main, anchor_ref: ref, line: "the heron by the water"},
        brain
      )

    configure(%{{:sima_qian, :repos_client} => Repos, {:nisaba, :provider} => Provider})
    {:ok, id: id, main: main, user: user, witness: witness.id, brain: Actor.new(:resident, id)}
  end

  test "a platform turn's start reads the repository and calls the provider with no connection held",
       ctx do
    {{:ok, _turn}, transactions} =
      transactions(fn ->
        Oneiroi.Brain.turn(ctx.id, ctx.main, "the heron by the water\n\nthe garden", ctx.user)
      end)

    assert_nothing_held()
    assert_received_some(:repository)
    assert transactions <= @transactions, "the turn opened #{transactions} transactions"
  end

  test "an adapter's turn start reads the repository with no connection held", ctx do
    {:ok, key} =
      Kumbukumbu.open_adapter(ctx.id, "coder-claude", [ctx.witness], ctx.brain,
        runtime: "claude-code",
        label: "lily-code"
      )

    {{:ok, _turn}, transactions} =
      transactions(fn ->
        Oneiroi.Brain.adapter_turn(ctx.id, key, "the heron by the water", ctx.brain,
          runtime: "claude-code"
        )
      end)

    assert_nothing_held()
    assert_received_some(:repository)
    assert transactions <= @transactions, "the turn start opened #{transactions} transactions"
  end

  test "the records' metadata reads a noun's and a pinned document's repository with no connection held",
       ctx do
    {:ok, [%{commit: commit} | _]} =
      SimaQian.repo_history({:resident, ctx.id}, "wiki/heron.md", 1)

    targets = ["bookmark/1", "noun/absent", "wiki/heron@" <> commit, "wiki/heron"]
    metas = CommonRecall.metadata_many(ctx.id, targets)

    assert_nothing_held()
    assert_received_some(:repository)
    assert Map.keys(metas) |> Enum.sort() == Enum.sort(targets)
    assert %{pin: ^commit} = metas["wiki/heron@" <> commit]
  end

  defp assert_nothing_held do
    receive do
      {:held, kind, call, stack} ->
        flunk(
          "#{kind} #{call} called inside an open transaction:\n" <>
            Exception.format_stacktrace(stack)
        )
    after
      0 -> :ok
    end
  end

  # The probe is wired in: the calls it checks did happen.
  defp assert_received_some(kind), do: assert_received({:call, ^kind, _call})

  defp transactions(fun) do
    parent = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:oneiroi, :apsu, :repo, :query],
      fn _event, _measurements, %{query: query}, _config ->
        if query == "begin" and Oneiroi.StatementBudget.ours?(parent),
          do: send(parent, {id, :begin})
      end,
      nil
    )

    try do
      result = fun.()
      {result, count(id, 0)}
    after
      :telemetry.detach(id)
    end
  end

  defp count(id, n) do
    receive do
      {^id, :begin} -> count(id, n + 1)
    after
      0 -> n
    end
  end
end
