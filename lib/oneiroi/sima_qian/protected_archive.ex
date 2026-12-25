defmodule Oneiroi.SimaQian.ProtectedArchive do
  @moduledoc """
  Local custody rehearsal (sima-qian#96). The two resident principals
  represent the same resident before and after an authorized migration.
  Never mounted in a witness backup or offered through a live adapter.
  """
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Vault
  alias Oneiroi.Kumbukumbu.Retrieval.ProtectedRecall
  alias Oneiroi.Kumbukumbu.Retrieval.RecallReceipts

  @sandbox Application.compile_env(:oneiroi, :sandbox_callers, false)
  @projection "kumbukumbu/protected-recall/1"

  def export(
        %Actor{kind: :resident, id: id} = actor,
        %{mode: :local_fixture, current: true, from: id, to: destination}
      )
      when @sandbox do
    turns = ProtectedRecall.archive(actor)

    bytes =
      Jason.encode!(%{
        projection: @projection,
        from: id,
        to: destination,
        turns: turns
      })
      |> Vault.encrypt()

    RecallReceipts.custody(id, :export, turns, bytes)
    bytes
  end

  def export(_, _), do: :unavailable

  def restore(
        %Actor{kind: :resident, id: id} = actor,
        %{mode: :local_fixture, current: true, from: source, to: id},
        bytes
      )
      when @sandbox and is_binary(bytes) do
    with {:ok, plain} <- Vault.decrypt(bytes),
         {:ok, %{"projection" => @projection, "from" => ^source, "to" => ^id, "turns" => turns}} <-
           Jason.decode(plain),
         :ok <- ProtectedRecall.restore(actor, turns) do
      RecallReceipts.custody(id, :import, turns, bytes)
      RecallReceipts.custody(id, :transfer, turns, bytes)
      :ok
    else
      _ -> :unavailable
    end
  end

  def restore(_, _, _), do: :unavailable
end
