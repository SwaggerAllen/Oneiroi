defmodule Oneiroi.SimaQian.ForkProgress do
  @moduledoc """
  A fork attempt's progress, durably (sima-qian#81): one row a fork
  attempt in `sima_qian_fork_progress`, naming the copy, the source, her
  streams and their versions at the cutoff, and every batch that has
  landed (`done`, batch name → what it recorded). A succession's fork
  is keyed (`succession:<her id>:<episode>`), so the fork job's next
  attempt finds the row and resumes where the last stopped; an unkeyed
  fork (a dry run's scratch copy) is one attempt and is removed whole
  when it fails.

  The platform's own row, read and written under the platform scope
  only. A rows batch records itself inside the transaction that copies
  it (`record/3` inside `LogCopy.table_chunk/7`'s), so what the row says
  landed is exactly what landed; an events batch's own checkpoint is the
  copy's stream version, which the store holds (`LogCopy.events_batch/6`).
  """

  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @type t :: %{
          copy_id: String.t(),
          source_id: String.t(),
          key: String.t() | nil,
          streams: [[term()]],
          sequence: non_neg_integer(),
          done: map(),
          marked_at: DateTime.t() | nil
        }

  @cols "copy_id::text, source_id::text, key, streams, sequence, done, marked_at"

  @doc """
  The attempt `key` names, or a new one: `streams` her streams'
  `[uuid, version]` at the cutoff and `sequence` her resident stream's,
  read by `cutoff` only when no row exists. Without a key, always new.
  """
  @spec begin(String.t(), String.t() | nil, (-> {[[term()]], non_neg_integer()}), DateTime.t()) ::
          t()
  def begin(source, key, cutoff, at) do
    case key && find(key) do
      %{} = found ->
        found

      _none ->
        {streams, sequence} = cutoff.()
        copy = Ecto.UUID.generate()

        Scope.platform(fn ->
          Repo.query!(
            """
            INSERT INTO sima_qian_fork_progress (copy_id, source_id, key, streams, sequence, done, inserted_at)
            VALUES ($1::uuid, $2::uuid, $3, $4, $5, '{}'::jsonb, $6)
            ON CONFLICT (key) DO NOTHING
            """,
            [dump(copy), dump(source), key, streams, sequence, DateTime.to_naive(at)]
          )
        end)

        if key, do: find(key), else: fetch(copy)
    end
  end

  @doc "The attempt making `copy`, or nil."
  @spec fetch(String.t()) :: t() | nil
  def fetch(copy), do: one("copy_id = $1::uuid", [dump(copy)])

  @doc "Every attempt of `source`'s, its copy's id each."
  @spec copies_of(String.t()) :: [String.t()]
  def copies_of(source) do
    Scope.platform(fn ->
      Repo.query!(
        "SELECT copy_id::text FROM sima_qian_fork_progress WHERE source_id = $1::uuid",
        [dump(source)]
      ).rows
    end)
    |> List.flatten()
  end

  @doc """
  Records batch `name` as landed with `value`. Called inside the
  transaction that copied it, where there is one, so the two commit
  together.
  """
  @spec record(String.t(), String.t(), term()) :: :ok
  def record(copy, name, value) do
    Scope.platform(fn ->
      Repo.query!(
        "UPDATE sima_qian_fork_progress SET done = done || jsonb_build_object($2::text, $3::jsonb) WHERE copy_id = $1::uuid",
        [dump(copy), name, value]
      )
    end)

    :ok
  end

  @doc "Records the copy's mark: the fork is whole."
  @spec marked(String.t(), DateTime.t()) :: :ok
  def marked(copy, at) do
    Scope.platform(fn ->
      Repo.query!(
        "UPDATE sima_qian_fork_progress SET marked_at = $2 WHERE copy_id = $1::uuid",
        [dump(copy), DateTime.to_naive(at)]
      )
    end)

    :ok
  end

  @doc "Forgets the attempt making `copy` (its copy removed, sima-qian#72)."
  @spec forget(String.t()) :: :ok
  def forget(copy) do
    Scope.platform(fn ->
      Repo.query!("DELETE FROM sima_qian_fork_progress WHERE copy_id = $1::uuid", [dump(copy)])
    end)

    :ok
  end

  defp find(key), do: one("key = $1", [key])

  # The condition is one of this module's two literals.
  # sobelow_skip ["SQL.Query"]
  defp one(where, params) do
    Scope.platform(fn ->
      Repo.query!("SELECT #{@cols} FROM sima_qian_fork_progress WHERE #{where}", params).rows
    end)
    |> case do
      [[copy, source, key, streams, sequence, done, marked_at]] ->
        %{
          copy_id: copy,
          source_id: source,
          key: key,
          streams: streams,
          sequence: sequence,
          done: done,
          marked_at: marked_at
        }

      [] ->
        nil
    end
  end

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end
end
