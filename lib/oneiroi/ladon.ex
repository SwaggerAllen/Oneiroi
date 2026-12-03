defmodule Oneiroi.Ladon do
  @moduledoc """
  Custody (db-access-consent, house task 12): the one path from a
  platform investigator to resident content, centred on the resident's
  consent. Phase 1, built here: the closed request language and its
  operation registry, the credential registry, the independent mint,
  execution into encrypted write-once buffers under a read-only role,
  and the receipts spine. The ask, the consent set, the grant, the
  release gate and the mailbox are phase 2; the emergency path phase 3.
  `systems/ladon.md` maps the document onto this code.
  """
  use Oneiroi.System, slug: :ladon

  use Boundary,
    top_level?: true,
    deps: [Oneiroi, Ecto, Ecto.Query, Jason, Oban],
    exports: [Canonical, Error, Request]

  alias Oneiroi.Ladon.Credentials
  alias Oneiroi.Ladon.Custody
  alias Oneiroi.Ladon.Receipts

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  defdelegate errors, to: Oneiroi.Ladon.Errors, as: :all

  @impl Oneiroi.Component
  def processes, do: [{:ladon_keys, :local}]

  @impl Oneiroi.Component
  def children, do: [{Oneiroi.Ladon.KeyStore, component: __MODULE__}]

  @impl Oneiroi.Component
  def oban_queues do
    [
      # Buffers past their ask's expiry, destroyed (ladon#10).
      {:ladon_reaper, cron: [{"*/10 * * * *", Oneiroi.Ladon.Reaper}]}
    ]
  end

  @doc "Takes a signed submission into custody; the submission's state, never the buffer's (ladon#3)."
  @spec submit(map()) :: {:ok, Custody.state()} | {:error, Oneiroi.Ladon.Error.t()}
  defexport(submit(signed), do: Custody.submit(signed))

  @doc "Takes a batch: each request its own submission, buffer and receipts (ladon#3, T-C10)."
  @spec submit_batch([map()]) :: [{:ok, Custody.state()} | {:error, Oneiroi.Ladon.Error.t()}]
  defexport(submit_batch(signed), do: Custody.submit_batch(signed))

  @doc "The resident's receipts feed, the request's form rendered from the signed bytes (ladon#12)."
  @spec receipts(String.t()) :: [map()]
  defexport(receipts(resident_id), do: Receipts.feed(resident_id))

  @doc "Registers an investigator's Ed25519 public key: an operator's act, by hand (ladon#6)."
  @spec register_credential(String.t(), String.t(), binary()) ::
          :ok | {:error, Oneiroi.Ladon.Error.t()}
  defexport(register_credential(id, investigator, public_key),
    do: Credentials.register(id, investigator, public_key)
  )

  @doc "Retires an investigator's credential: its signatures no longer verify (ladon#6)."
  @spec retire_credential(String.t()) :: :ok
  defexport(retire_credential(id), do: Credentials.retire(id))
end
