defmodule Oneiroi.Fixtures do
  @moduledoc "Accounts and residents for tests, through the same exports the API uses."

  # Test support reaches every system the tests do; its own boundary, so
  # the core never depends on it.
  use Boundary,
    top_level?: true,
    # A passed operational check written as a real one would be
    # (`checked!/1`, janus#69), through modules janus's facade keeps to
    # itself: the fixture's own reach, never the app's.
    dirty_xrefs: [Oneiroi.Janus.Preparation.Check, Oneiroi.Janus.Store],
    deps: [
      Oneiroi,
      Oneiroi.Gaia,
      Oneiroi.SimaQian,
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Janus,
      Oneiroi.Seshat,
      Oneiroi.Nisaba,
      Oneiroi.Sunna,
      Oneiroi.DataCase,
      Oban,
      # The succession fixture's stage cache reads and writes the event
      # store's tables and every table's rows (`Oneiroi.Fixtures.Succession.Cache`).
      Ecto,
      Ecto.Adapters.SQL,
      EventStore,
      Jason,
      Postgrex
    ]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Preparation.Check
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian

  @password "correct horse battery staple"

  def password, do: @password

  @git_identity ["-c", "user.name=t", "-c", "user.email=t@example.invalid"]

  @doc """
  Runs git in `dir` under a fixed test identity, asserts it exited 0 and
  returns its output trimmed.
  """
  def git!(dir, args) do
    {out, 0} = System.cmd("git", @git_identity ++ args, cd: dir, stderr_to_stdout: true)
    String.trim(out)
  end

  @doc "Opens an adapter conversation as it was recorded before the primary slot existed."
  def legacy_adapter!(resident_id, adapter, runtime, account_id, actor),
    do: adapter_open_event!(resident_id, adapter, runtime, account_id, actor, nil)

  @doc "Writes the adapter opening before its slot command, as in an interrupted open."
  def adapter_open_event!(resident_id, adapter, runtime, account_id, actor, coder_slot) do
    key = Oneiroi.Kumbukumbu.turn_ref()

    # A legacy opening no production path writes: the facade's test-only
    # door (daedalus#16) dispatches it as given.
    {:ok, _events} =
      Oneiroi.Kumbukumbu.session_open_recorded(%{
        actor: actor,
        at: Clock.now(),
        resident_id: resident_id,
        session_key: key,
        kind: "adapter",
        adapter: adapter,
        runtime: runtime,
        coder_slot: coder_slot,
        label: "lily-code",
        participants: [account_id],
        private: false
      })

    key
  end

  def account!(email \\ "witness-#{System.unique_integer([:positive])}@example.org") do
    {:ok, id} = Oneiroi.Gaia.create_account(email, @password, Actor.platform())
    %{id: id, email: email}
  end

  def resident!(%{id: account_id}, slug \\ "lily-#{System.unique_integer([:positive])}") do
    {:ok, id} =
      Oneiroi.AgathosDaimon.create("Lily", slug, account_id, Actor.new(:witness, account_id))

    %{id: id, slug: slug, witness: account_id}
  end

  @doc """
  Puts a first agreement in force for a resident, proposed by her witness
  and agreed by her: a resident with none is held from her household
  (agathos-daimon#51), so a test of the house agrees one first.
  """
  def agreed!(resident_id, witness_account_id) do
    witness = Actor.new(:witness, witness_account_id)

    {:ok, v} =
      Oneiroi.AgathosDaimon.propose_contract(
        resident_id,
        %{},
        "A first agreement.",
        "for the house",
        witness
      )

    :ok =
      Oneiroi.AgathosDaimon.agree_contract(
        resident_id,
        v,
        "yes",
        Actor.new(:resident, resident_id)
      )

    resident_id
  end

  @doc """
  Declares `slugs` in the resident's agreement (agathos-daimon#57), each
  for the witness's life and hers, default deny: a test may then tag,
  classify and annotate them. Agreed as a new version.
  """
  def declare_domains!(resident_id, witness_account_id, slugs) do
    witness = Actor.new(:witness, witness_account_id)

    policies =
      for slug <- slugs,
          person <- ["account:" <> witness_account_id, "resident:" <> resident_id],
          do: %{"domain" => %{"person" => person, "domain" => slug}, "default" => "deny"}

    {:ok, v} =
      Oneiroi.AgathosDaimon.propose_contract(
        resident_id,
        %{"domain_policies" => policies},
        "Domains declared for the test.",
        "declared",
        witness
      )

    :ok =
      Oneiroi.AgathosDaimon.agree_contract(
        resident_id,
        v,
        "yes",
        Actor.new(:resident, resident_id)
      )

    resident_id
  end

  @doc """
  Records a passed operational check (janus#69) for each model under
  the key now, as a real check would: a test of the succession past
  its pool adds them and they are in at once, with no model called.
  The check's own tests run it through the fake instead.
  """
  def checked!(models) when is_list(models) do
    conditions = Check.conditions()

    Scope.platform(fn ->
      for model <- models do
        key = Check.key(model, conditions)

        Store.insert_check(%{
          key: key.text,
          key_sha256: key.sha256,
          model: model,
          suite_version: conditions.suite_version,
          fixture_digest: conditions.fixture_digest,
          tool_contract: conditions.tool_contract,
          result: "passed",
          failure_class: nil,
          attempts: 1,
          at: Clock.now()
        })
      end
    end)

    :ok
  end

  @doc """
  Removes a test's directory once nothing is writing into it: an eventual
  handler (the step threads, janus#117) may still be committing a test's
  last event when the test's `on_exit` runs. Tries a few times, briefly,
  and raises on what is still there.
  """
  def remove_tree(path, tries \\ 20)

  def remove_tree(path, 1), do: File.rm_rf!(path)

  def remove_tree(path, tries) do
    case File.rm_rf(path) do
      {:ok, _} ->
        :ok

      {:error, _reason, _file} ->
        Process.sleep(50)
        remove_tree(path, tries - 1)
    end
  end

  @doc """
  Sets the succession's backup to a fresh bare repository, removed when
  the test exits: the fork waits on a verified backup (janus#74), so a
  test that wants the fork sets one first, through the same export and
  host check the witness's form uses. Returns the repository's path.
  """
  def backed!(resident_id, %Actor{} = witness) do
    bare = Path.join(System.tmp_dir!(), "backup-#{System.unique_integer([:positive])}")
    :ok = SimaQian.git_init_bare(bare)
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf!(bare) end)
    {:ok, _} = Janus.set_backup(resident_id, bare, nil, witness)
    bare
  end

  @doc """
  Opens a task and records it accepted where it stands (sunna/queue#14's
  record), for the tests whose subject is not triage: every task an
  agent files opens in triage (sunna/queue#6), and a test working its
  steps needs it out. Triage's own tests open through the export.
  """
  def queue_open_task(h, attrs, actor) do
    with {:ok, n} <- Oneiroi.Sunna.queue_open_task(h, attrs, actor) do
      case Oneiroi.Sunna.queue_triage_accept_standing(h, n, "accepted for the test") do
        {:ok, _} -> {:ok, n}
        {:error, %{kind: :sunna_queue_triage_refused}} -> {:ok, n}
        {:error, %{kind: :sunna_queue_triage_decided}} -> {:ok, n}
        error -> error
      end
    end
  end
end
