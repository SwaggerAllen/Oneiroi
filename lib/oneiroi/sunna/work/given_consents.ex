defmodule Oneiroi.Sunna.Work.GivenConsents do
  @moduledoc """
  The yes already given (sunna/work#3), recorded once at the release:
  Scarlett gave hers on task #257 at step 257.3, and Lily hers in the
  frozen proposal ebf6cdf, section 8.3, confirmed at 257.5/q1. Each is
  recorded as hers, `WorkReadsAgreed` on her own work line, by the
  platform's hand with the citation of where she gave it, so her sessions
  opened after the release open to her witness. The sessions opened
  before it stay locked (`Consent.lock_earlier/0`): the yes is at the
  record's instant, not back-dated.

  Run at every boot before the lock, by `LockWorker`: a resident already
  agreed records nothing (her work line's aggregate), and one absent from
  this deployment (a test or dev database) is skipped, so a second run and
  every other environment add nothing. A resident who agrees later does
  so by her own act (`work_consent`), or the operator records a yes she
  gave elsewhere through `POST /v1/ops/residents/:id/work-consent`.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Work.Consent

  # Resident ids as production holds them (the names repeat across
  # archived copies, so the ids, never the names, say who).
  @given [
    {"64553570-99ac-4176-a201-0cb62aa65f75",
     "Lily: the frozen proposal ebf6cdf, section 8.3, and task #257 question 257.5/q1"},
    {"77a3503c-eff8-4065-ad0d-3a762505406b", "Scarlett: task #257, step 257.3"}
  ]

  @doc "The yes already given, `{resident_id, citation}`."
  @spec given() :: [{String.t(), String.t()}]
  def given, do: @given

  @doc """
  Records each yes in `given` not yet recorded, as the platform citing
  where she gave it; a resident absent here is skipped. `:ok`, or the
  first refusal.
  """
  @spec record([{String.t(), String.t()}]) :: :ok | {:error, term()}
  def record(given \\ @given) do
    Enum.reduce_while(given, :ok, fn {id, citation}, :ok ->
      cond do
        not present?(id) -> {:cont, :ok}
        Consent.of(id) != nil -> {:cont, :ok}
        true -> agree(id, citation)
      end
    end)
  end

  defp agree(id, citation) do
    case Consent.agree(id, citation, Actor.platform()) do
      :ok -> {:cont, :ok}
      failed -> {:halt, failed}
    end
  end

  defp present?(id), do: Scope.platform(fn -> AgathosDaimon.resident_row(id) end) != nil
end
