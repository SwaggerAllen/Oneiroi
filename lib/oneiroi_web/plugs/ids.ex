defmodule OneiroiWeb.Plugs.Ids do
  @moduledoc """
  Refuses a malformed number in the path by name, at the edge, before any
  controller reads it (apsu#43).

  A numbered thing (a bookmark, a habit, a reply, a task, an agreement's
  version, a draft) is addressed by `:number`, `:version` or `:draft` in
  the path. Before this, three controllers read `/bookmarks/abc` as
  bookmark 0 and answered "no such #0", others as `nil`, and a number
  past the columns' range reached Postgres and came back a 500. Now each
  is refused here, 422 `malformed_id`, naming the segment; a well-formed
  request is untouched.
  """
  @behaviour Plug

  import Plug.Conn

  alias OneiroiWeb.Controllers.Helpers

  # The path segments that hold a number, and the largest any column of
  # one holds (Postgres `integer`).
  @numbered ~w(number version draft)
  @largest 2_147_483_647

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%Plug.Conn{path_params: params} = conn, _opts) do
    case Enum.find(@numbered, &(Map.has_key?(params, &1) and not number?(params[&1]))) do
      nil -> conn
      name -> refuse(conn, name)
    end
  end

  @doc "Whether `text` is a whole number a column holds: digits alone, at most #{@largest}."
  @spec number?(term()) :: boolean()
  def number?(text) when is_binary(text) do
    String.match?(text, ~r/\A\d{1,10}\z/) and String.to_integer(text) <= @largest
  end

  def number?(_other), do: false

  defp refuse(conn, name) do
    conn
    |> Helpers.problem(
      422,
      :malformed_id,
      :web_ids_malformed,
      "the path's #{name} is not a whole number from 0 to #{@largest}"
    )
    |> halt()
  end
end
