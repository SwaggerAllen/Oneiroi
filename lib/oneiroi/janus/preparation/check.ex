defmodule Oneiroi.Janus.Preparation.Check do
  @moduledoc """
  The operational check (janus#69; evaluation framework, decision 1): a
  cached, versioned record that a model can execute the platform's tool
  and context contract under the suite's conditions. Cheap, reproducible
  and operational, never voice.

  The key is the five-tuple `{fixture_digest, model, settings,
  suite_version, tool_contract}` as UTF-8 JSON with its keys sorted
  (`CheckFixture.canonical/1`), kept as text with its SHA-256; equal
  tuples are equal keys. The cache is the platform's own table
  (`janus_operational_check`): a row a check, never overwritten or
  deleted. A changed condition is a new key and a new row beside the
  old; a key whose last record failed may be checked again, a new row
  too; a passed key is reused and never run again.

  A check is one provider call through the port (`Nisaba.call/4`, billed
  under `succession` to the resident whose pool asked), with the
  fixture's context and tool, passing when the model returns a
  well-formed call to that tool. Each attempt is bounded
  (`JANUS_CHECK_TIMEOUT_MS`); a timeout or a transport failure is tried
  again up to `JANUS_CHECK_RETRIES` more times, and the exhausted set is
  the terminal failure record. Every failure is exactly one of
  invalid-model, refused-model, billing, timeout-exhausted and
  transient-exhausted (`classes/0`).
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Janus.Preparation.CheckFixture
  alias Oneiroi.Janus.Store
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Request
  alias Oneiroi.Nisaba.Provider.Result
  alias Oneiroi.Scope

  @actor Actor.new(:job, "janus")
  @classes ~w(invalid-model refused-model billing timeout-exhausted transient-exhausted)
  # Enough for one call's arguments; the note is one sentence.
  @max_tokens 400
  # The ledger's own refusals that are the witness's account, not the
  # model: no key, a budget spent, a lapse that covers no succession.
  @billing_kinds [
    :gaia_no_key,
    :nisaba_budget_exceeded,
    :nisaba_credits_exhausted,
    :nisaba_lapsed,
    :nisaba_no_witness
  ]

  @type conditions :: %{
          fixture_digest: String.t(),
          settings: map(),
          suite_version: String.t(),
          tool_contract: String.t()
        }

  @doc "The failure classes, the whole map."
  @spec classes() :: [String.t()]
  def classes, do: @classes

  @doc "The fixture the current seed makes."
  @spec fixture() :: CheckFixture.t()
  def fixture, do: CheckFixture.generate(Config.fetch!(:janus, :check_seed))

  @doc """
  The suite's conditions now: the fixture's digest, the check's settings
  (attempt timeout and retries), the suite version, and the tool
  contract, the release's commit (`RENDER_GIT_COMMIT`, gaia#21), `dev`
  where none is set.
  """
  @spec conditions() :: conditions()
  def conditions do
    %{
      fixture_digest: CheckFixture.digest(fixture()),
      settings: %{
        "retries" => Config.fetch!(:janus, :check_retries),
        "timeout_ms" => Config.fetch!(:janus, :check_timeout_ms)
      },
      suite_version: Config.fetch!(:janus, :check_suite_version),
      tool_contract: tool_contract()
    }
  end

  defp tool_contract do
    case Config.fetch!(:gaia, :commit) do
      commit when is_binary(commit) and commit != "" -> commit
      _none -> "dev"
    end
  end

  @doc "A model's key under `conditions`: `%{text, sha256}`."
  @spec key(String.t(), conditions()) :: %{text: String.t(), sha256: String.t()}
  def key(model, conditions \\ conditions()) when is_binary(model) do
    text =
      CheckFixture.canonical(%{
        "fixture_digest" => conditions.fixture_digest,
        "model" => model,
        "settings" => conditions.settings,
        "suite_version" => conditions.suite_version,
        "tool_contract" => conditions.tool_contract
      })

    %{text: text, sha256: CheckFixture.sha256(text)}
  end

  @doc "A passed record under the key, or nil (the platform's table)."
  @spec passed(String.t()) :: Store.Check.t() | nil
  def passed(key_sha256), do: Scope.platform(fn -> Store.passed_check(key_sha256) end)

  @doc "Every record under the key, oldest first."
  @spec records(String.t()) :: [Store.Check.t()]
  def records(key_sha256), do: Scope.platform(fn -> Store.checks(key_sha256) end)

  @doc """
  Runs the check of `model` for `resident_id`'s pool under the
  conditions now, unless its key already holds a passed record, which
  is reused and calls no model. Returns the record, whose key is the one
  it was checked under.
  """
  @spec run(String.t(), String.t()) :: {:ok, Store.Check.t()}
  def run(resident_id, model) do
    conditions = conditions()
    key = key(model, conditions)

    case passed(key.sha256) do
      %Store.Check{} = record ->
        {:ok, record}

      nil ->
        {result, class, attempts} = attempts(resident_id, model, conditions)
        record(key, model, conditions, result, class, attempts)
    end
  end

  defp record(key, model, conditions, result, class, attempts) do
    Scope.platform(fn ->
      {:ok,
       Store.insert_check(%{
         key: key.text,
         key_sha256: key.sha256,
         model: model,
         suite_version: conditions.suite_version,
         fixture_digest: conditions.fixture_digest,
         tool_contract: conditions.tool_contract,
         result: result,
         failure_class: class,
         attempts: attempts,
         at: Clock.now()
       })}
    end)
  end

  # Up to 1 + retries attempts; a terminal answer ends them at once.
  defp attempts(resident_id, model, conditions) do
    fixture = fixture()
    total = 1 + max(conditions.settings["retries"], 0)
    timeout = conditions.settings["timeout_ms"]

    Enum.reduce_while(1..total, nil, fn n, _last ->
      case classify(attempt(resident_id, model, fixture, timeout), fixture) do
        :passed -> {:halt, {"passed", nil, n}}
        {:terminal, class} -> {:halt, {"failed", class, n}}
        {:retry, class} when n == total -> {:halt, {"failed", class, n}}
        {:retry, _class} -> {:cont, nil}
      end
    end)
  end

  defp attempt(resident_id, model, fixture, timeout) do
    request =
      Request.new(model, CheckFixture.messages(fixture),
        tools: [fixture.tool],
        max_tokens: @max_tokens
      )

    # The process's scope alone, as a job's is: a scoped transaction
    # would hold a connection for the whole call.
    call = fn ->
      :ok = Scope.put(:platform)
      Nisaba.call(resident_id, :succession, request, @actor)
    end

    bounded(call, timeout)
  end

  # The attempt runs in a process of its own, monitored and not linked,
  # so a timeout kills the call and a crash in it is an answer here, not
  # the job's end.
  defp bounded(call, timeout) do
    parent = self()
    ref = make_ref()
    {pid, monitor} = spawn_monitor(fn -> send(parent, {ref, call.()}) end)

    receive do
      {^ref, answer} ->
        Process.demonitor(monitor, [:flush])
        answer

      {:DOWN, ^monitor, :process, ^pid, _reason} ->
        :crashed
    after
      timeout ->
        Process.exit(pid, :kill)
        Process.demonitor(monitor, [:flush])

        receive do
          {^ref, _late} -> :ok
        after
          0 -> :ok
        end

        :timeout
    end
  end

  @doc """
  An attempt's answer, classed: `:passed`, `{:terminal, class}` or
  `{:retry, class}` with the class the exhausted set records.
  """
  @spec classify(term(), CheckFixture.t()) ::
          :passed | {:terminal, String.t()} | {:retry, String.t()}
  def classify({:ok, %Result{refusal?: true}}, _fixture), do: {:terminal, "refused-model"}

  def classify({:ok, %Result{tool_calls: calls}}, fixture) do
    if CheckFixture.well_formed?(fixture, calls),
      do: :passed,
      # Words, or a call that is not the tool's or not well formed: the
      # model would not do what the contract asks.
      else: {:terminal, "refused-model"}
  end

  def classify(:timeout, _fixture), do: {:retry, "timeout-exhausted"}
  def classify(:crashed, _fixture), do: {:retry, "transient-exhausted"}

  def classify({:error, %{kind: kind}}, _fixture) when kind in @billing_kinds,
    do: {:terminal, "billing"}

  def classify({:error, %{kind: :nisaba_request_refused} = e}, _fixture) do
    case status(e) do
      # Payment required, or a key the provider will not take.
      s when s in [401, 402] -> {:terminal, "billing"}
      # Moderation: the provider would not send it to the model.
      403 -> {:terminal, "refused-model"}
      # A model the provider does not list, or none of its endpoints
      # takes the request (tools), or anything else it refuses.
      _other -> {:terminal, "invalid-model"}
    end
  end

  def classify({:error, %{kind: :nisaba_provider_failed} = e}, _fixture) do
    case status(e) do
      408 -> {:retry, "timeout-exhausted"}
      _other -> {:retry, "transient-exhausted"}
    end
  end

  def classify(_other, _fixture), do: {:retry, "transient-exhausted"}

  defp status(%{details: details}) when is_list(details) do
    case Keyword.get(details, :reason) do
      {:status, status, _message} when is_integer(status) -> status
      _other -> nil
    end
  end

  defp status(_error), do: nil
end
