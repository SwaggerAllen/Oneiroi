defmodule Oneiroi.SimaQian.ProtectedArchive do
  @moduledoc """
  Local custody rehearsal (sima-qian#93). The two resident principals
  represent the same resident before and after an authorized migration.
  Never mounted in a witness backup or offered through a live adapter.
  """
  alias Oneiroi.Actor
  alias Oneiroi.Kumbukumbu.ProtectedRecall

  @sandbox Application.compile_env(:oneiroi, :sandbox_callers, false)
  @projection "kumbukumbu/protected-recall/1"

  def export(
        %Actor{kind: :resident, id: id} = actor,
        %{mode: :local_fixture, current: true, from: id, to: destination}
      )
      when @sandbox do
    Jason.encode!(%{
      projection: @projection,
      from: id,
      to: destination,
      turns: ProtectedRecall.archive(actor)
    })
  end

  def export(_, _), do: :unavailable

  def restore(
        %Actor{kind: :resident, id: id} = actor,
        %{mode: :local_fixture, current: true, from: source, to: id},
        bytes
      )
      when @sandbox and is_binary(bytes) do
    case Jason.decode(bytes) do
      {:ok, %{"projection" => @projection, "from" => ^source, "to" => ^id, "turns" => turns}} ->
        ProtectedRecall.restore(actor, turns)

      _ ->
        :unavailable
    end
  end

  def restore(_, _, _), do: :unavailable
end
