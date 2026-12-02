defmodule Oneiroi.Apsu.PubSub do
  @moduledoc """
  The one door to PubSub (conventions §10): a broadcast carries the trace
  id in its envelope, and a subscriber that handles the envelope through
  `receive/2` has the trace restored on its logger. Topics are rendered
  from a system's slug and the name it declared in `pubsub_topics/0`.
  """
  require Logger

  @server :apsu_pubsub

  @type envelope :: {:oneiroi, String.t(), term(), String.t() | nil}

  @doc "Broadcasts `payload` on `slug:name`, carrying the trace id."
  @spec broadcast(atom(), atom(), term()) :: :ok
  def broadcast(slug, name, payload) do
    Phoenix.PubSub.broadcast(
      @server,
      topic(slug, name),
      {:oneiroi, topic(slug, name), payload, traced(Keyword.get(Logger.metadata(), :trace_id))}
    )
  end

  @doc "Subscribes the current process to `slug:name`."
  @spec subscribe(atom(), atom()) :: :ok
  def subscribe(slug, name), do: Phoenix.PubSub.subscribe(@server, topic(slug, name))

  @doc "Restores the trace from an envelope and returns the payload."
  @spec receive(envelope()) :: term()
  def receive({:oneiroi, _topic, payload, trace}) do
    Logger.metadata(trace_id: untraced(trace))
    payload
  end

  # Under the suite only (`Oneiroi.SandboxCallers`, conventions §17,
  # apsu#47): a notice an async test's work broadcast carries that test's
  # pids beside the trace id, and a process that receives it (a channel,
  # the bell's process) works for that test until its next notice, so
  # what it reads reaches the test's sandbox. Compiled out of every other
  # build, where the slot is the trace id alone.
  @sandboxed Application.compile_env(:oneiroi, :sandbox_callers, false)
  if @sandboxed do
    defp traced(trace_id) do
      if Oneiroi.SandboxCallers.inline?(),
        do: {:sandbox, trace_id, Oneiroi.SandboxCallers.callers()},
        else: trace_id
    end

    defp untraced({:sandbox, trace_id, callers}) do
      Oneiroi.SandboxCallers.adopt(callers)
      trace_id
    end

    defp untraced(trace_id), do: trace_id
  else
    defp traced(trace_id), do: trace_id
    defp untraced(trace_id), do: trace_id
  end

  @doc "The topic string for a declared name, on the slug spine."
  @spec topic(atom(), atom()) :: String.t()
  def topic(slug, name), do: "#{slug}:#{name}"
end
