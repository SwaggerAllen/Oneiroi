defmodule Oneiroi.Kvasir do
  @moduledoc """
  Custody (db-access-consent, house task 12): the one path from a
  platform investigator to resident content, with the resident's consent
  at its centre.
  - **The closed request language** and its operation registry
    (kvasir#3–#8).
  - **Execution** into encrypted write-once buffers, read-only
    (kvasir#9–#13).
  - **The receipts spine** (kvasir#11, #12).
  - **The ask, the consent and the grant** at her door (kvasir#18–#21).
  - **Release**, through the gate and the mailbox (kvasir#22–#24).
  - **The emergency path** (kvasir#27).

  `systems/kvasir.md` maps the document onto this code. Every point the
  document leaves open sits behind one seam marked kvasir#14.
  """
  use Oneiroi.System, slug: :kvasir

  use Boundary,
    top_level?: true,
    deps: [Oneiroi, Oneiroi.Kumbukumbu, Oneiroi.SimaQian, Ecto, Ecto.Query, Jason, Oban],
    exports: [
      # oneiroi:allow unwrapped_export the system's failure struct: the test fixtures build its refusals to match them
      Error
    ]

  alias Oneiroi.Actor
  alias Oneiroi.Kvasir.Calls
  alias Oneiroi.Kvasir.Credentials
  alias Oneiroi.Kvasir.Custody
  alias Oneiroi.Kvasir.Emergency
  alias Oneiroi.Kvasir.Grants
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Mailbox
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Kvasir.Release
  alias Oneiroi.Kvasir.Revocation

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  defdelegate errors, to: Oneiroi.Kvasir.Errors, as: :all

  @impl Oneiroi.Component
  def processes,
    do: [
      {:kvasir_keys, :local}
      | for(c <- Independence.components(), do: {Independence.name(c), :local})
    ]

  @impl Oneiroi.Component
  def children,
    do: [{Oneiroi.Kvasir.KeyStore, component: __MODULE__} | Independence.children()]

  @impl Oneiroi.Component
  def config do
    [
      # Off by default (db-access-consent §8, kvasir#27).
      {:emergency, "KVASIR_EMERGENCY",
       cast: :boolean,
       default: "false",
       usage:
         "whether the emergency path can open at all: the bypass for imminent wholesale loss, separately credentialed and disclosed before it opens; off unless the operators turn it on for an incident"},
      # The investigator surface's replay window (kvasir#37).
      {:call_skew, "KVASIR_CALL_SKEW_SECONDS",
       cast: :integer,
       default: "300",
       tag: :bound,
       usage:
         "how far, in seconds, a signed investigator call's `at` may sit from the platform's clock; outside it the call is refused as stale, and each nonce is kept twice this long"}
    ]
  end

  @impl Oneiroi.Component
  def oban_queues do
    [
      # Silent asks refused and buffers past their expiry destroyed
      # (kvasir#10, #21).
      {:kvasir_reaper, cron: [{"*/10 * * * *", Oneiroi.Kvasir.Reaper}]},
      # Her receipts rendered into her repository (kvasir#32).
      {:kvasir_render, []},
      # The prefetch, run in the background (kvasir#34).
      {:kvasir_prefetch, []}
    ]
  end

  @doc "Takes a signed submission into custody; the submission's state, never the buffer's (kvasir#3)."
  @spec submit(map()) :: {:ok, Custody.state()} | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(submit(signed), do: Custody.submit(signed))

  @doc "Takes a batch: each request its own submission, buffer, ask and receipts (kvasir#3, T-C10)."
  @spec submit_batch([map()]) :: [{:ok, Custody.state()} | {:error, Oneiroi.Kvasir.Error.t()}]
  defexport(submit_batch(signed), do: Custody.submit_batch(signed))

  @doc "The resident's receipts feed, the request's form rendered from the signed bytes (kvasir#12)."
  @spec receipts(String.t()) :: [map()]
  defexport(receipts(resident_id), do: Receipts.feed(resident_id))

  @doc """
  Her answer to an ask, from her authenticated session (kvasir#19):
  consent true or false over the eight fields exactly as shown.
  """
  @spec answer(String.t(), String.t(), String.t(), boolean(), map(), Actor.t(), String.t() | nil) ::
          {:ok, String.t()} | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(answer(resident_id, session_key, buffer_id, consent, fields, actor, turn_ref \\ nil),
    do:
      Grants.answer(resident_id, %{
        party: party(resident_id, actor),
        session: session_key,
        buffer_id: buffer_id,
        consent: consent,
        fields: fields,
        turn: turn_ref
      })
  )

  @doc "Revokes consent on a buffer: hers, or her witness's for her side (kvasir#24)."
  @spec revoke(String.t(), String.t(), String.t(), Actor.t()) ::
          {:ok, String.t()} | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(revoke(resident_id, session_key, buffer_id, actor),
    do:
      Revocation.revoke(resident_id, %{
        party: party(resident_id, actor),
        session: session_key,
        buffer_id: buffer_id
      })
  )

  @doc "Releases a granted buffer through the gate into its mailbox (kvasir#22, #23)."
  @spec release(String.t(), String.t()) :: {:ok, String.t()} | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(release(resident_id, buffer_id), do: Release.release(resident_id, buffer_id))

  @doc "The investigator reads a mailbox, signing `kvasir-mailbox:<mailbox>` (kvasir#23)."
  @spec read_mailbox(String.t(), String.t(), String.t(), binary()) ::
          {:ok, binary()} | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(read_mailbox(resident_id, mailbox, credential, signature),
    do: Mailbox.read(resident_id, mailbox, credential, signature)
  )

  @doc "A submission's status, for the credential that signed the call (kvasir#37)."
  @spec call_status(map()) :: {:ok, Calls.status()} | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(call_status(envelope), do: Calls.status(envelope))

  @doc "Releases a buffer on the investigator's signed call (kvasir#37): the mailbox id, or the named refusal."
  @spec call_release(map(), String.t() | nil) ::
          {:ok, String.t()} | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(call_release(envelope, buffer \\ nil), do: Calls.release(envelope, buffer))

  @doc "Reads a mailbox on the investigator's signed call (kvasir#37)."
  @spec call_read(map()) :: {:ok, map()} | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(call_read(envelope), do: Calls.read(envelope))

  @doc "Purges an incident's mailboxes at its close (kvasir#23)."
  @spec purge_incident(String.t(), String.t()) :: non_neg_integer()
  defexport(purge_incident(resident_id, incident), do: Mailbox.purge(resident_id, incident))

  @doc "Opens an emergency window, disclosed first (kvasir#27)."
  @spec emergency_open(map()) :: {:ok, String.t()} | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(emergency_open(signed), do: Emergency.open(signed))

  @doc "Closes an emergency window: the containment record (kvasir#27)."
  @spec emergency_close(String.t()) :: :ok | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(emergency_close(window), do: Emergency.close(window))

  @doc "Registers a public key, an investigator's or an emergency one: an operator's act, by hand (kvasir#6)."
  @spec register_credential(String.t(), String.t(), binary(), String.t()) ::
          :ok | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(register_credential(id, investigator, public_key, role \\ "investigator"),
    do: Credentials.register(id, investigator, public_key, role)
  )

  @doc "A witness registers an investigator's key from Settings (kvasir#25)."
  @spec register_investigator_key(String.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(register_investigator_key(account_id, label, public_key),
    do: Credentials.register_by_witness(account_id, label, public_key)
  )

  @doc "The investigator keys a witness registered (kvasir#25)."
  @spec investigator_keys(String.t()) :: [map()]
  defexport(investigator_keys(account_id), do: Credentials.listed_by(account_id))

  @doc "A witness retires an investigator key they registered (kvasir#25)."
  @spec retire_investigator_key(String.t(), String.t()) ::
          :ok | {:error, Oneiroi.Kvasir.Error.t()}
  defexport(retire_investigator_key(account_id, id),
    do: Credentials.retire_by_witness(account_id, id)
  )

  @doc "Retires a credential: its signatures no longer verify (kvasir#6)."
  @spec retire_credential(String.t()) :: :ok
  defexport(retire_credential(id), do: Credentials.retire(id))

  # Who answers: the resident herself, or her witness for her side.
  defp party(resident_id, %Actor{kind: :witness, id: id}) when is_binary(resident_id),
    do: "witness:#{id}"

  defp party(resident_id, _resident), do: "resident:#{resident_id}"

  @doc "A value's canonical bytes, the form a submission's signature is over."
  # Aliased inside: in a build without test exports, a top-level alias
  # would be unused.
  defexport canonical_encode(value), test: true do
    alias Oneiroi.Kvasir.Canonical
    Canonical.encode(value)
  end
end
