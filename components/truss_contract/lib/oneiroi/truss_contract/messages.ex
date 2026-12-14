defmodule Oneiroi.TrussContract.Messages do
  @moduledoc """
  Which message kinds each direction carries (truss#4); a new kind is a
  change to truss#4. One struct per kind under
  `Oneiroi.TrussContract.Message.*`, each in this file.

  - `:to_daemon`, platform to daemon: `wake`, `permission_answer`,
    `revoke`, `ack`.
  - `:to_platform`, daemon to platform: `hello`, `state`, `wake_result`,
    `permission_request`, `permission_result`, `ack`.
  - `:to_daemon_local`, a hook or `oneiroi-delegate` to the daemon's
    local socket: `ask`, `delegation_open`, `delegation_close`,
    `tool_done`.
  - `:to_hook`, the daemon's reply on the local socket: `decision`,
    `ok`, `malformed`.
  """

  alias Oneiroi.TrussContract.Message

  @doc "The message modules a direction carries."
  @spec for_direction(atom()) :: [module()]
  def for_direction(:to_daemon),
    do: [Message.Wake, Message.PermissionAnswer, Message.Revoke, Message.Ack]

  def for_direction(:to_platform) do
    [
      Message.Hello,
      Message.State,
      Message.WakeResult,
      Message.PermissionRequest,
      Message.PermissionResult,
      Message.Ack
    ]
  end

  def for_direction(:to_daemon_local),
    do: [Message.Ask, Message.DelegationOpen, Message.DelegationClose, Message.ToolDone]

  def for_direction(:to_hook), do: [Message.Decision, Message.Ok, Message.Malformed]
  def for_direction(_direction), do: []

  @doc "The directions."
  @spec directions() :: [atom()]
  def directions, do: [:to_daemon, :to_platform, :to_daemon_local, :to_hook]
end

defmodule Oneiroi.TrussContract.Message.Wake do
  @moduledoc "Platform to daemon: type the fixed line for a held letter (truss#5)."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:msg_id, :wake_id, :coder, :slug, :runtime, :session_key, :letter, :nonce]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "wake"

  @impl true
  def fields do
    [
      msg_id: :uuid,
      wake_id: :uuid,
      coder: :coder,
      slug: :slug,
      runtime: :runtime,
      session_key: {:null, :key},
      letter: {:int, 1, 2_147_483_648},
      nonce: :hex32
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.PermissionAnswer do
  @moduledoc "Platform to daemon: the answer to a waiting permission prompt (truss#6)."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:msg_id, :request_id, :nonce, :decision, :answered_by, :reason]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "permission_answer"

  @impl true
  def fields do
    [
      msg_id: :uuid,
      request_id: :uuid,
      nonce: :hex32,
      decision: {:enum, ~w(allow deny)},
      answered_by: {:enum, ~w(witness platform)},
      reason: {:null, {:string, 500}}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.Revoke do
  @moduledoc "Platform to daemon: the witness revoked this daemon's token."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:msg_id]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "revoke"

  @impl true
  def fields do
    [
      msg_id: :uuid
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.Ack do
  @moduledoc "Either way: a message was received and handled, or answered malformed (truss#4)."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:msg_id, :status, :reason]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "ack"

  @impl true
  def fields do
    [
      msg_id: :uuid,
      status: {:enum, ~w(ok malformed)},
      reason: {:null, {:string, 500}}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.Hello.Coder do
  @moduledoc "One primary coder on the machine, in a `hello`."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:slug, :runtime, :session_key, :idle]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: nil

  @impl true
  def fields do
    [
      slug: :slug,
      runtime: :runtime,
      session_key: {:null, :key},
      idle: :bool
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.Hello.Delegation do
  @moduledoc "One delegation still running on the machine, with the prompts it waits on."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:delegation_id, :waiting]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: nil

  @impl true
  def fields do
    [
      delegation_id: :uuid,
      waiting: {:list, :uuid, 16}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.Hello do
  @moduledoc "Daemon to platform, on every connect (truss#4)."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:msg_id, :daemon_id, :machine, :version, :coders, :delegations]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "hello"

  @impl true
  def fields do
    [
      msg_id: :uuid,
      daemon_id: :uuid,
      machine: {:string, 255},
      version: {:string, 64},
      coders: {:list, {:struct, Oneiroi.TrussContract.Message.Hello.Coder}, 32},
      delegations: {:list, {:struct, Oneiroi.TrussContract.Message.Hello.Delegation}, 64}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.State do
  @moduledoc "Daemon to platform: a coder's open-turn marker appeared or cleared."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:msg_id, :slug, :runtime, :session_key, :idle]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "state"

  @impl true
  def fields do
    [
      msg_id: :uuid,
      slug: :slug,
      runtime: :runtime,
      session_key: :key,
      idle: :bool
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.WakeResult do
  @moduledoc "Daemon to platform: what came of a wake (truss#5)."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:msg_id, :wake_id, :outcome]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "wake_result"

  @impl true
  def fields do
    [
      msg_id: :uuid,
      wake_id: :uuid,
      outcome: {:enum, ~w(typed started busy typing wrong_target no_session malformed)}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.PermissionRequest do
  @moduledoc "Daemon to platform: a hook's prompt, forwarded (truss#6)."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:msg_id, :request_id, :nonce, :slug, :runtime, :tool, :summary, :subject]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "permission_request"

  @impl true
  def fields do
    [
      msg_id: :uuid,
      request_id: :uuid,
      nonce: :hex32,
      slug: :slug,
      runtime: :runtime,
      tool: {:string, 200},
      summary: {:string, 4_000},
      subject: {:struct, Oneiroi.TrussContract.Subject}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.PermissionResult do
  @moduledoc """
  Daemon to platform: what came of a permission prompt (truss#6);
  `answered_at_machine` is the runtime's own dialog answering first.
  """
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:msg_id, :request_id, :outcome]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "permission_result"

  @impl true
  def fields do
    [
      msg_id: :uuid,
      request_id: :uuid,
      outcome:
        {:enum, ~w(applied expired no_such_request nonce_mismatch abandoned answered_at_machine)}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.Ask do
  @moduledoc "Hook to daemon, local: a permission prompt waiting on an answer."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:request_id, :nonce, :runtime, :tool, :summary, :subject, :input_hash]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "ask"

  # `input_hash`: the SHA-256 of the tool's input as the hooks write it
  # canonically (keys sorted, compact), which a primary's `tool_done`
  # carries too, so the daemon closes the very request the tool that ran
  # was asked for; null from a hook older than it.
  @impl true
  def fields do
    [
      request_id: :uuid,
      nonce: :hex32,
      runtime: :runtime,
      tool: {:string, 200},
      summary: {:string, 4_000},
      subject: {:struct, Oneiroi.TrussContract.Subject},
      input_hash: {:null, :sha256}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.DelegationOpen do
  @moduledoc "`oneiroi-delegate` to daemon, local: a secondary run started."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:delegation_id, :slug, :runtime, :worktree, :pid]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "delegation_open"

  @impl true
  def fields do
    [
      delegation_id: :uuid,
      slug: :slug,
      runtime: :runtime,
      worktree: {:string, 4_096},
      pid: {:int, 1, 4_294_967_295}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.DelegationClose do
  @moduledoc "`oneiroi-delegate` to daemon, local: a secondary run ended."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:delegation_id, :outcome]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "delegation_close"

  @impl true
  def fields do
    [
      delegation_id: :uuid,
      outcome: {:enum, ~w(done failed limited refused)}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.ToolDone do
  @moduledoc """
  A primary's PostToolUse hook to daemon, local: the runtime ran a tool,
  so a prompt for it still waiting was answered at the machine (contract Q3).
  `input_hash` is the ran tool's input hashed as the `ask` hashed it, so
  the daemon closes only the request it matches; null from an older hook,
  which closes by session and tool alone.
  """
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:session_key, :tool, :input_hash]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "tool_done"

  @impl true
  def fields do
    [
      session_key: :key,
      tool: {:string, 200},
      input_hash: {:null, :sha256}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.Decision do
  @moduledoc "Daemon to hook, local: the answer the hook prints."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:request_id, :decision, :reason]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "decision"

  @impl true
  def fields do
    [
      request_id: :uuid,
      decision: {:enum, ~w(allow deny)},
      reason: {:null, {:string, 500}}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.Ok do
  @moduledoc "Daemon to caller, local: received."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct []
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "ok"

  @impl true
  def fields do
    []
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Message.Malformed do
  @moduledoc "Daemon to caller, local: the line was not a message of the schema."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:reason]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: "malformed"

  @impl true
  def fields do
    [
      reason: {:string, 500}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end
