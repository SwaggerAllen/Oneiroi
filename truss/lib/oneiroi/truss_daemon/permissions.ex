defmodule Oneiroi.TrussDaemon.Permissions do
  @moduledoc """
  The permission requests whose hooks wait on the local socket
  (truss#6), by request id, in arrival order so the oldest of a
  session's requests for a tool is found first (contract §12 Q3's
  `tool_done`).
  """

  defstruct by_id: %{}, seq: 0

  @type request :: %{
          required(:request_id) => String.t(),
          required(:nonce) => String.t(),
          required(:role) => :primary | :secondary,
          required(:slug) => String.t(),
          required(:runtime) => String.t(),
          required(:tool) => String.t(),
          required(:session_key) => String.t() | nil,
          required(:delegation_id) => String.t() | nil,
          required(:conn) => pid(),
          required(:monitor) => reference(),
          required(:timer) => reference(),
          optional(:seq) => non_neg_integer()
        }
  @type t :: %__MODULE__{by_id: %{String.t() => request()}, seq: non_neg_integer()}

  @doc "No request waiting."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc "Adds a waiting request."
  @spec put(t(), request()) :: t()
  def put(%__MODULE__{} = p, request) do
    request = Map.put(request, :seq, p.seq)
    %{p | by_id: Map.put(p.by_id, request.request_id, request), seq: p.seq + 1}
  end

  @doc "A waiting request, or nil."
  @spec get(t(), String.t()) :: request() | nil
  def get(%__MODULE__{by_id: by_id}, id), do: Map.get(by_id, id)

  @doc "Takes a request out."
  @spec pop(t(), String.t()) :: {request() | nil, t()}
  def pop(%__MODULE__{} = p, id) do
    {request, by_id} = Map.pop(p.by_id, id)
    {request, %{p | by_id: by_id}}
  end

  @doc "Every waiting request's id, oldest first."
  @spec ids(t()) :: [String.t()]
  def ids(p), do: p |> ordered() |> Enum.map(& &1.request_id)

  @doc "The request whose hook connection carries `monitor`."
  @spec by_monitor(t(), reference()) :: request() | nil
  def by_monitor(%__MODULE__{by_id: by_id}, monitor),
    do: Enum.find_value(by_id, fn {_id, r} -> if r.monitor == monitor, do: r end)

  @doc "The ids of a delegation's waiting requests, oldest first."
  @spec of_delegation(t(), String.t()) :: [String.t()]
  def of_delegation(p, delegation_id),
    do: for(r <- ordered(p), r.delegation_id == delegation_id, do: r.request_id)

  @doc "The ids of a primary session's waiting requests, oldest first."
  @spec of_session(t(), String.t(), String.t(), String.t()) :: [String.t()]
  def of_session(p, slug, runtime, key) do
    for r <- ordered(p),
        r.role == :primary and r.slug == slug and r.runtime == runtime and r.session_key == key,
        do: r.request_id
  end

  @doc "The oldest primary request of `session_key` for `tool`, or nil."
  @spec oldest_primary(t(), String.t(), String.t()) :: String.t() | nil
  def oldest_primary(p, session_key, tool) do
    Enum.find_value(ordered(p), fn r ->
      if r.role == :primary and r.session_key == session_key and r.tool == tool,
        do: r.request_id
    end)
  end

  defp ordered(%__MODULE__{by_id: by_id}), do: by_id |> Map.values() |> Enum.sort_by(& &1.seq)
end
