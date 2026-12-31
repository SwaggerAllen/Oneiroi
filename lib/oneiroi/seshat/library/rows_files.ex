defmodule Oneiroi.Seshat.Library.RowsFiles do
  @moduledoc """
  The shared write for the library's files rendered from rows
  (`Oneiroi.SimaQian.RowsFile`): each file the renderer gives for the
  key goes through the library's core write (the kind is the
  platform's, seshat#13), registered and indexed like any document, in
  order, stopping at the first the write refuses; its labels are its
  rows' (`rows: true`, kumbukumbu#134), never a default. The journal's days,
  the scenes' days, a digest and a book's reading history write here.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.SimaQian

  @doc "The core write's options for a file rendered from rows: the platform's kind, labelled by its rows."
  @spec options() :: keyword()
  def options, do: [core: true, rows: true]

  @doc "Renders `key`'s rows with `renderer` and writes every file: `:ok`, or the first refusal."
  @spec write(module(), String.t(), term(), term(), Actor.t()) :: :ok | {:error, term()}
  def write(renderer, resident_id, key, rows, %Actor{} = actor) do
    renderer
    |> SimaQian.rows_files(key, rows)
    |> Enum.reduce_while(:ok, fn {path, content}, :ok ->
      case Documents.write(resident_id, path, content, actor, options()) do
        {:ok, _} -> {:cont, :ok}
        other -> {:halt, other}
      end
    end)
  end
end
