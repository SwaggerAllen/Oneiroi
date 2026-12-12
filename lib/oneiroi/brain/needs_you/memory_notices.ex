defmodule Oneiroi.Brain.NeedsYou.MemoryNotices do
  @moduledoc """
  A correction's notice to the witness (seshat#139): one entry for each
  correction she lands and each proposal of his she accepts, pushed once
  as any new entry is (brain#77). It stays until he opens it or the
  filing it names; listing, counting and pushing it mark nothing read.
  Named by the record corrected, never by its words.
  """
  @behaviour Oneiroi.Brain.NeedsYou.Source

  alias Oneiroi.Brain.NeedsYou.Entry
  alias Oneiroi.Seshat

  @doc "The entry kind."
  @spec kind() :: String.t()
  def kind, do: "memory_notice"

  @impl true
  def stages, do: [%{kind: kind(), screen: "records"}]

  @impl true
  def entries(resident_id) do
    for n <- Seshat.memory_notices(resident_id, "witness"), is_nil(n.read_at) do
      %Entry{
        kind: kind(),
        ref: n.id,
        since: n.at,
        screen: "records",
        about:
          %{filing: n.filing, subject: n.subject, record_kind: n.record_kind, reason: n.reason}
          |> Map.reject(fn {_key, value} -> is_nil(value) end)
      }
    end
  end
end
