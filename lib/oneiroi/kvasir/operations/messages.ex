defmodule Oneiroi.Kvasir.Operations.Messages do
  @moduledoc """
  What the two message operations share (kvasir#13): one session's rows
  of `kumbukumbu_message`, the scope applied here as fixed SQL text with
  every value a parameter, and the row's serialization under the
  per-record byte bound. Never a request's string in the SQL: a
  projected column is one of the safe list's literal names, matched,
  and the order one of two fixed clauses.
  """

  alias Oneiroi.Kvasir.Operation
  alias Oneiroi.Repo

  @columns %{
    "sent_at" => "sent_at",
    "role" => "role",
    "content" => "content",
    "turn_ref" => "turn_ref",
    "sequence" => "sequence",
    "position" => "position",
    "hash" => "hash"
  }

  @doc "The safe list both operations project from."
  @spec projections() :: [String.t()]
  def projections, do: Map.keys(@columns) |> Enum.sort()

  @doc "The roles a selector may name."
  @spec roles() :: [String.t()]
  def roles, do: ~w(user assistant tool system)

  @doc """
  Runs `where` (fixed SQL text over `$5` on) inside the scope: the
  resident, the session and the window are always the first four
  parameters, applied here and never by the request.
  """
  @spec select(Operation.request(), String.t(), [term()]) :: {:ok, [map()]}
  # Every interpolated piece is a literal of this module's or its
  # operation's (the column names, the order, the operation's own
  # clause and a bounded integer); every value is a parameter.
  # sobelow_skip ["SQL.Query"]
  def select(req, where, params) do
    cols = Enum.map(req.projection, &Map.fetch!(@columns, &1))
    order = if req.order == :desc, do: "DESC", else: "ASC"
    {:ok, resident} = Ecto.UUID.dump(req.resident)

    sql =
      "SELECT #{Enum.join(cols, ", ")} FROM kumbukumbu_message " <>
        "WHERE resident_id = $1 AND session_key = $2 AND sent_at >= $3 AND sent_at < $4" <>
        where <>
        " ORDER BY sequence #{order}, position #{order} LIMIT #{req.limit}"

    %{rows: rows} = Repo.query!(sql, [resident, req.session, req.from, req.to | params])

    {:ok, Enum.map(rows, &row(req.projection, &1))}
  end

  defp row(projection, values) do
    projection
    |> Enum.zip(values)
    |> Map.new(fn {k, v} -> {k, value(v)} end)
  end

  defp value(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp value(%NaiveDateTime{} = at), do: NaiveDateTime.to_iso8601(at) <> "Z"
  defp value(text) when is_binary(text), do: Operation.bounded(text)
  defp value(other), do: other
end

defmodule Oneiroi.Kvasir.Operations.MessagesWindow do
  @moduledoc """
  `messages.window` (kvasir#13): one session's messages in a bounded
  window, optionally only some roles, in transcript order, at most 50.
  Reads `kumbukumbu_message` alone; its ownership is the session's
  (db-access-consent §5.4, who that is waits on the consent set's rule).
  """
  @behaviour Oneiroi.Kvasir.Operation

  alias Oneiroi.Kvasir.Operations.Messages

  @impl true
  def name, do: "messages.window"
  @impl true
  def review, do: 1
  @impl true
  def relations, do: ["kumbukumbu_message"]
  @impl true
  def ownership, do: "the scope's session: its resident and the session's parties"
  @impl true
  def projections, do: Messages.projections()
  @impl true
  def max_limit, do: 50
  @impl true
  def max_window, do: 7 * 24 * 3600

  @impl true
  def selector(%{"roles" => roles} = s) when map_size(s) == 1 and is_list(roles) do
    if roles != [] and length(roles) <= 4 and Enum.all?(roles, &(&1 in Messages.roles())) and
         Enum.uniq(roles) == roles,
       do: {:ok, %{roles: roles}},
       else: {:invalid, "selector.roles"}
  end

  def selector(s) when s == %{}, do: {:ok, %{roles: nil}}
  def selector(_other), do: {:invalid, "selector"}

  @impl true
  def run(%{selector: %{roles: nil}} = req), do: Messages.select(req, "", [])

  def run(%{selector: %{roles: roles}} = req),
    do: Messages.select(req, " AND role = ANY($5)", [roles])
end

defmodule Oneiroi.Kvasir.Operations.MessagesByIds do
  @moduledoc """
  `messages.by_ids` (kvasir#13): named messages of one session, by their
  hashes, at most 50; a hash from another session matches nothing,
  because the scope is applied first (T-V4(2)).
  """
  @behaviour Oneiroi.Kvasir.Operation

  alias Oneiroi.Kvasir.Operations.Messages

  @impl true
  def name, do: "messages.by_ids"
  @impl true
  def review, do: 1
  @impl true
  def relations, do: ["kumbukumbu_message"]
  @impl true
  def ownership, do: "the scope's session: its resident and the session's parties"
  @impl true
  def projections, do: Messages.projections()
  @impl true
  def max_limit, do: 50
  @impl true
  def max_window, do: 30 * 24 * 3600

  @impl true
  def selector(%{"hashes" => hashes} = s) when map_size(s) == 1 and is_list(hashes) do
    if hashes != [] and length(hashes) <= 50 and
         Enum.all?(hashes, &(is_binary(&1) and Regex.match?(~r/\A[A-Za-z0-9_-]{1,128}\z/, &1))),
       do: {:ok, %{hashes: Enum.uniq(hashes)}},
       else: {:invalid, "selector.hashes"}
  end

  def selector(_other), do: {:invalid, "selector"}

  @impl true
  def run(%{selector: %{hashes: hashes}} = req),
    do: Messages.select(req, " AND hash = ANY($5)", [hashes])
end
