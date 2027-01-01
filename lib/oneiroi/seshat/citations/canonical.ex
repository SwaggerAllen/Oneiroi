defmodule Oneiroi.Seshat.Citations.Canonical do
  @moduledoc """
  The one machinery that respells citations in place (apsu#63, seshat
  #148, #150): a write storing a short form canonical, the migration
  rewriting a repository, a server rename (apsu#64) and an import's own
  name (sima-qian#88) all rewrite through `rewrite/2`. Only citation
  strings change; every other byte stays as it was, and each string
  rewritten is reported `%{old, new, line}`.

  The canonical form needs this server's name (`APSU_SERVER_NAME`,
  `server/0`, nil when unset, never a default) and the legacy
  `github:pr/<n>` the pull requests' repository (the code port's
  `pulls_repo/0`, `BRAIN_PULLS_REPO`).
  """

  alias Oneiroi.Config
  alias Oneiroi.Ref
  alias Oneiroi.Seshat.Citations.CitationTable

  @doc "This server's name, nil when unset (apsu#64)."
  @spec server() :: String.t() | nil
  def server, do: Config.fetch!(:apsu, :server_name)

  @doc "The repository the legacy `github:pr/<n>` names (`BRAIN_PULLS_REPO`, through the code port), nil when unset."
  @spec pulls_repo() :: String.t() | nil
  def pulls_repo, do: Config.fetch!(:seshat, :code).pulls_repo()

  @doc "Every appearance of a citation in `text`, ungrouped, each with its byte offset (`Ref.spans/3`)."
  @spec spans(String.t()) :: [map()]
  def spans(text) when is_binary(text),
    do: Ref.spans(text, CitationTable.table(), pulls_repo: pulls_repo())

  @doc "Every distinct citation in `text` read with the pull requests' repository named."
  @spec occurrences(String.t()) :: [map()]
  def occurrences(text) when is_binary(text),
    do: Ref.extract(text, CitationTable.table(), pulls_repo: pulls_repo())

  @doc "An occurrence's canonical string (`Ref.canonical/2`) under this server's name."
  @spec form(map()) :: {:ok, String.t()} | {:refused, atom()}
  def form(occurrence), do: Ref.canonical(occurrence, server())

  @doc """
  Citation input outside the supplied byte ranges (seshat/citations#25).
  Blank whole sections before scanning so their Markdown cannot hide a
  later citation. Offsets still refer to the original bytes, even when
  a string to be respelled also appears inside a kept section.
  """
  def visible(text, []), do: text

  def visible(text, ranges) do
    {parts, last} =
      Enum.map_reduce(ranges, 0, fn {start, stop}, cursor ->
        {[
           binary_part(text, cursor, start - cursor),
           "\n",
           :binary.copy("-", stop - start - 2),
           "\n"
         ], stop}
      end)

    IO.iodata_to_binary([parts, binary_part(text, last, byte_size(text) - last)])
  end

  @doc """
  `text` with each appearance `decide` answers `{:rewrite, new}` for
  respelled, every other byte kept: `{text, entries}`, each entry
  `%{old, new, line}` (the 1-based line it stood on). `decide` is given
  each appearance (`spans/1`) and answers `{:rewrite, new}` or `:keep`.
  """
  @spec rewrite(String.t(), (map() -> {:rewrite, String.t()} | :keep)) ::
          {String.t(), [map()]}
  def rewrite(text, decide), do: rewrite(text, text, decide)

  @doc "Rewrite only the citations visible in the same-length scanning copy."
  def rewrite(text, visible, decide) when byte_size(text) == byte_size(visible) do
    changes =
      for span <- spans(visible),
          {:rewrite, new} <- [decide.(span)],
          new != span.string,
          do: {span, new}

    rewritten =
      changes
      |> Enum.sort_by(fn {span, _new} -> -span.at end)
      |> Enum.reduce(text, fn {span, new}, acc ->
        len = byte_size(span.string)

        binary_part(acc, 0, span.at) <>
          new <> binary_part(acc, span.at + len, byte_size(acc) - span.at - len)
      end)

    entries =
      for {span, new} <- changes,
          do: %{old: span.string, new: new, line: line(text, span.at)}

    {rewritten, entries}
  end

  defp line(text, at), do: text |> binary_part(0, at) |> String.split("\n") |> length()
end
