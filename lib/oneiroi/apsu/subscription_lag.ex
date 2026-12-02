defmodule Oneiroi.Apsu.SubscriptionLag do
  @moduledoc """
  How far each subscription is behind the log (apsu#40, conventions §16):
  the store's last event number, and each subscription's acknowledged
  position against it. A catch-up is information the operator reads on
  `GET /v1/ops/subscriptions`, never a gate: `/health` does not read it,
  because a subscription replaying in the background is the platform
  working as designed, and a health check that failed on it would restart
  the very process that is catching up.

  Read through the event store library, never by naming `eventstore.*`
  in a query here (conventions §12): the head is `stream_info(:all)`, and
  the positions are the library's own read of its subscriptions table
  (`EventStore.Storage.Subscription.subscriptions/2`). That read is the
  library's internal module, so its test pins the shape; an upgrade that
  moves it fails there first.
  """

  alias EventStore.Storage.Subscription, as: Stored
  alias Oneiroi.Apsu.Error

  @all "$all"

  @doc """
  The head and every subscription's position and lag, the furthest behind
  first. A subscription on one stream (not `$all`) is measured against
  that stream's version.
  """
  @spec report() :: {:ok, map()} | {:error, term()}
  def report do
    config = EventStore.Config.lookup(Oneiroi.EventStore)
    conn = Keyword.fetch!(config, :conn)
    opts = [schema: Keyword.fetch!(config, :schema)]

    with {:ok, head} <- version(@all),
         {:ok, stored} <- Stored.subscriptions(conn, opts) do
      rows =
        stored
        |> Enum.map(&row(&1, head))
        |> Enum.sort_by(&{-(&1.lag || 0), &1.name})

      {:ok, %{head: head, subscriptions: rows}}
    else
      {:error, reason} ->
        {:error, Error.caught(:apsu_lag_unread, :apsu_lag_store_refused, reason)}
    end
  end

  defp row(%Stored{} = s, head) do
    position = s.last_seen || 0

    target =
      case s.stream_uuid do
        @all -> {:ok, head}
        stream -> version(stream)
      end

    lag =
      case target do
        {:ok, at} -> max(at - position, 0)
        {:error, _reason} -> nil
      end

    %{
      name: s.subscription_name,
      stream: s.stream_uuid,
      position: position,
      lag: lag,
      caught_up: lag == 0
    }
  end

  defp version(stream) do
    case Oneiroi.EventStore.stream_info(stream) do
      {:ok, %{stream_version: version}} -> {:ok, version}
      {:error, _reason} = error -> error
    end
  end
end
