defmodule Oneiroi.Apsu.OpsActions do
  @moduledoc """
  The operator's acts on the platform's machinery, a line each
  (apsu#52): what was done (`snapshot_rebuilt`), to what (a resident's
  id), by whom (the operator's account) and when, with its facts
  (versions, counts, milliseconds) and never content. Written as the
  operator's other writes record themselves: a platform row beside the
  act, `by` and `at` its own, as the queue's `raised_by` and the span
  policy's `set_by` are.
  """
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc "Records one act."
  @spec record(String.t(), String.t(), map(), String.t()) :: :ok
  def record(action, subject, facts, by)
      when is_binary(action) and is_binary(subject) and is_map(facts) and is_binary(by) do
    Scope.platform(fn ->
      Repo.insert_all("apsu_ops_action", [
        %{kind: action, subject_id: subject, facts: facts, done_by: by, at: Clock.now()}
      ])
    end)

    :ok
  end

  @doc "The last `limit` acts on `subject`, newest first."
  @spec for_subject(String.t(), pos_integer()) :: [map()]
  def for_subject(subject, limit \\ 20) do
    Scope.platform(fn ->
      Repo.all(
        from(a in "apsu_ops_action",
          where: a.subject_id == ^subject,
          order_by: [desc: a.id],
          limit: ^limit,
          select: %{
            action: a.kind,
            subject: a.subject_id,
            facts: a.facts,
            by: a.done_by,
            at: a.at
          }
        )
      )
    end)
  end
end
