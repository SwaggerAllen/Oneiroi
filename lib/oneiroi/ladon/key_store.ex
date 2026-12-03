defmodule Oneiroi.Ladon.KeyStore do
  @moduledoc """
  The per-buffer keys (db-access-consent §5.2, ladon#10): held in this
  node's memory alone, in an ETS table only this process writes, never
  in Postgres and never in a log. A backup of the database therefore
  holds ciphertext without a key, and a destroyed buffer stays
  destroyed across a restore (T-C2).

  The cost is the store's whole durability: a restart loses every live
  key, and a buffer whose key is gone can never be released. Whether
  that is acceptable is open (ladon#10); the store is behind this module
  so a durable one outside the database backups can replace it.
  """
  use GenServer

  @table :ladon_keys

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: :ladon_keys)

  @impl GenServer
  def init(opts) do
    Oneiroi.Guardrails.apply!(Keyword.fetch!(opts, :component), :ladon_keys)
    {:ok, :ets.new(@table, [:named_table, :protected, :set])}
  end

  @doc "A fresh 256-bit key, stored under the buffer id."
  @spec put_new(String.t()) :: {:ok, binary()}
  def put_new(buffer_id) do
    key = :crypto.strong_rand_bytes(32)
    :ok = GenServer.call(:ladon_keys, {:put, buffer_id, key})
    {:ok, key}
  end

  @doc "The buffer's key, or `:none` once destroyed or lost."
  @spec fetch(String.t()) :: {:ok, binary()} | :none
  def fetch(buffer_id) do
    case :ets.lookup(@table, buffer_id) do
      [{_, key}] -> {:ok, key}
      [] -> :none
    end
  end

  @doc "Destroys the buffer's key."
  @spec destroy(String.t()) :: :ok
  def destroy(buffer_id), do: GenServer.call(:ladon_keys, {:destroy, buffer_id})

  @impl GenServer
  def handle_call({:put, id, key}, _from, table) do
    true = :ets.insert_new(table, {id, key})
    {:reply, :ok, table}
  end

  def handle_call({:destroy, id}, _from, table) do
    :ets.delete(table, id)
    {:reply, :ok, table}
  end
end
