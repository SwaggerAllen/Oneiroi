defmodule Oneiroi.Seshat.MemoryReports.Notices do
  @moduledoc """
  A write of the witness's to a document of hers tells her (seshat#137):
  one durable notice a write, keyed by its path and the hash it wrote, so
  a retry is the same notice. Apart from the door so the library's write
  can call it without the door calling back into the write.
  """

  @behaviour Oneiroi.Seshat.Library.WitnessWritePort

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.MemoryReports.Commands, as: C
  alias Oneiroi.Seshat.MemoryReports.MemoryReportsRouter

  @doc "Records the notice for a write of his to `path` with `content`; `:ok` whatever the store says, as a write has landed."
  @impl Oneiroi.Seshat.Library.WitnessWritePort
  @spec witness_wrote(String.t(), String.t(), String.t(), Actor.t()) :: :ok
  def witness_wrote(resident_id, path, content, %Actor{kind: :witness} = actor) do
    command = %C.NoticeWitnessWrite{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      path: path,
      hash: :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)
    }

    _ = MemoryReportsRouter.dispatch_sited(command)
    :ok
  end

  def witness_wrote(_resident_id, _path, _content, _actor), do: :ok
end
