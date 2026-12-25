defmodule Oneiroi.SimaQian.RowsFile do
  @moduledoc """
  A file rendered from rows (spec §6.10, repo first: a record that fits
  a file tree is in her repository as a file a person can read, rendered
  from its rows on every write). The kind of renderer the journal's days,
  the scenes' days, a digest and a book's reading history are, and the
  export's reading copies (`Oneiroi.SimaQian.Readable`) too: a key names
  the file, its rows render it, and the renderer never reads the file
  back.

  `path/1` is where the key's file lives and `render/2` its words from
  the rows; a renderer whose key is more than one file (a journal day
  past the library's bound, the export's copies) gives `files/2`
  instead of the one pair. The write is the caller's: the library's
  core write for its kinds (`Oneiroi.Seshat.Library.RowsFiles`), the export's
  own for its copies.
  """

  @doc "Where the key's file is, in her repository."
  @callback path(key :: term()) :: String.t()

  @doc "The key's file, its words rendered from its rows."
  @callback render(key :: term(), rows :: term()) :: String.t()

  @doc "Every file the key renders to, `{path, content}`, when it is more than one."
  @callback files(key :: term(), rows :: term()) :: [{String.t(), String.t()}]

  @optional_callbacks files: 2

  @doc "The files `renderer` renders `key`'s rows to: its own `files/2`, or its one `{path, render}`."
  @spec files(module(), term(), term()) :: [{String.t(), String.t()}]
  def files(renderer, key, rows) do
    if Code.ensure_loaded?(renderer) and function_exported?(renderer, :files, 2),
      do: renderer.files(key, rows),
      else: [{renderer.path(key), renderer.render(key, rows)}]
  end
end
