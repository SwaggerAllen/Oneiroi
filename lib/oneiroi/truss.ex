defmodule Oneiroi.Truss do
  @moduledoc """
  The truss daemon's platform end (systems/truss.md #3 to #6): the socket
  a witness's machine holds, the registry of its tokens, and the phone
  permission path. The daemon itself is the `truss/` project and the
  messages both ends speak are `components/truss_contract/`; this system
  is the platform's side of that contract and nothing more. Nothing calls
  it but Brain's bell source and the web layer.
  """
  use Oneiroi.System, slug: :truss

  use Boundary,
    top_level?: true,
    deps: [
      Oneiroi,
      Oneiroi.Gaia,
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Sunna,
      Commanded,
      Commanded.Commands.Router,
      Commanded.Event.Handler,
      Commanded.Middleware,
      Commanded.Serialization.JsonDecoder,
      Ecto,
      Ecto.Changeset,
      Ecto.Multi,
      Ecto.Query,
      Ecto.Schema,
      Jason
    ],
    exports: [Error, Router, {Events, []}, {Commands, []}, {Store, []}]

  alias Oneiroi.Truss.Daemons
  alias Oneiroi.Truss.Link
  alias Oneiroi.Truss.Permissions
  alias Oneiroi.Truss.Releases
  alias Oneiroi.Truss.Wakes

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  def config do
    [
      {:permission_expiry_seconds, "TRUSS_PERMISSION_EXPIRY_SECONDS",
       cast: :integer,
       default: "600",
       tag: :bound,
       usage:
         "how long a coder's permission prompt waits for the witness before it is denied (truss#6): the kit's hook gives up at the same 600 seconds and the daemon at 595, so the platform settles one its daemon never reported this long after it arrived, plus a minute's grace"},
      {:release_dir, "TRUSS_RELEASE_DIR",
       default: "",
       usage:
         "the directory the truss daemon's releases are served from (truss#3): releases.json and <version>/oneiroi-truss-<target>, written by the image's own truss stage, which sets it; empty serves none, and setup says the release is missing"}
    ]
  end

  @impl Oneiroi.Component
  defdelegate errors, to: Oneiroi.Truss.Errors, as: :all

  @impl Oneiroi.Component
  def pubsub_topics, do: [:daemons]

  @impl Oneiroi.Component
  def children, do: [Oneiroi.Truss.Sweeper, Oneiroi.Truss.LetterWakes, Oneiroi.Truss.TurnRecords]

  @doc "Registers a truss daemon for a machine: `{:ok, token, registration}`, the token shown once."
  @spec register_daemon(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t(), map()} | {:error, term()}
  defexport(register_daemon(account_id, machine, actor),
    do: Daemons.register(account_id, machine, actor)
  )

  @doc "The account's registered truss daemons."
  @spec daemons(String.t()) :: [map()]
  defexport(daemons(account_id), do: Daemons.list(account_id))

  @doc "Revokes a daemon by its token's hash: its token, its socket, its row."
  @spec revoke_daemon(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(revoke_daemon(account_id, token_hash, actor),
    do: Daemons.revoke(account_id, token_hash, actor)
  )

  @doc "The witness's answer to a prompt: `{:ok, sent | expired | superseded | answered_at_machine}`."
  @spec answer(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(answer(account_id, request_id, decision, actor),
    do: Permissions.answer(account_id, request_id, decision, actor)
  )

  @doc "The permission prompts waiting on the witness for a resident's coders, oldest first."
  @spec waiting_prompts(String.t()) :: [Oneiroi.Truss.Store.Prompt.t()]
  defexport(waiting_prompts(resident_id), do: Permissions.waiting(resident_id))

  @doc "The link for a daemon's raw token, or :error (scope `truss` only)."
  @spec authenticate(String.t() | nil) :: {:ok, Link.t()} | :error
  defexport(authenticate(raw), do: Link.authenticate(raw))

  @doc "A daemon took its socket."
  @spec connected(Link.t()) :: :ok
  defexport(connected(link), do: Link.connected(link))

  @doc "A daemon's socket closed."
  @spec disconnected(Link.t()) :: :ok
  defexport(disconnected(link), do: Link.disconnected(link))

  @doc "Reads one of a daemon's frames: the frames to send back, the link, and whether to close."
  @spec frame(binary(), Link.t()) :: Link.result()
  defexport(frame(text, link), do: Link.frame(text, link))

  @doc "The `revoke` the socket sends a daemon whose token the witness revoked."
  @spec revoke_message() :: struct()
  defexport(revoke_message(),
    do: %Oneiroi.TrussContract.Message.Revoke{msg_id: Permissions.uuid()}
  )

  @doc "Considers the held letters of each idle coder a daemon reported (truss#5)."
  @spec idle(Link.t(), [map()]) :: :ok
  defexport(idle(link, coders), do: Link.idle(link, coders))

  @doc "Considers the wake with no session key once for each resident a daemon's hello lists (truss#10)."
  @spec hello(Link.t(), [map()]) :: :ok
  defexport(hello(link, coders), do: Link.hello(link, coders))

  @doc "The witness's Try again on start-needed: the wake with no session key considered once, past a park (truss#10)."
  @spec retry_start(String.t(), String.t()) :: {:ok, String.t()} | {:error, term()}
  defexport(retry_start(account_id, resident_id), do: Wakes.retry(account_id, resident_id))

  @doc "Her start-needed state for the bell, derived (truss#10), or nil."
  @spec start_needed(String.t()) :: map() | nil
  defexport(start_needed(resident_id), do: Wakes.start_needed(resident_id))

  @doc "Considers the wake with no session key for her pending bindings (truss#10)."
  @spec consider_pending(String.t(), keyword()) :: {:sent, String.t()} | atom()
  defexport(consider_pending(resident_id, opts), do: Wakes.consider_pending(resident_id, opts))

  @doc "A resident's held letters waiting on an offline daemon, for the bell."
  @spec offline_holds(String.t()) :: [map()]
  defexport(offline_holds(resident_id), do: Wakes.offline_holds(resident_id))

  @doc "A resident's conversations whose latest wake found the wrong target, for the bell."
  @spec wrong_targets(String.t()) :: [{map(), map() | nil}]
  defexport(wrong_targets(resident_id), do: Wakes.wrong_targets(resident_id))

  @doc "The served releases' manifest: version, each target's SHA-256, and its bytes (truss#3)."
  @spec release_manifest() :: {:ok, map()} | {:error, term()}
  defexport(release_manifest(), do: Releases.manifest())

  @doc "The served binary for a version and target, with its SHA-256 (truss#3)."
  @spec release(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(release(version, target), do: Releases.binary(version, target))
end
