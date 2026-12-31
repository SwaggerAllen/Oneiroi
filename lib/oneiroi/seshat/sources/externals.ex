defmodule Oneiroi.Seshat.Sources.Externals do
  @moduledoc """
  External sources (seshat#46): web pages and repositories' documents,
  commissioned for citing by either party, fetched by the reader on the
  witness's machine when either asks and never on a clock, and kept
  whole in the library as the latest copy, with its URL, the instant it
  was fetched and the digest of its words. A fresh copy is asked for by
  name; when it lands the conversation that asked is told whether it
  differs from the copy before, and the repository's history keeps
  every copy.

  Two kinds, each a citation kind of its own:

  - `web`: a page, `<slug>:web/<key>#<anchor>`, its key the first 16 hex
    of the SHA-256 of its URL without the fragment;
  - `doc`: a file in a repository, `<slug>:doc/github/<owner>/<repo>/<path>#<slug>`,
    given by its GitHub URL (`blob/<ref>/<path>`, or raw), fetched at the
    commit its ref names at the time, which the copy records.

  An anchor is a heading's slug or id; failing those, the nearest
  heading that holds its words, said so; failing that, the passage that
  holds its words. The copy's words are other people's: never an edge,
  never an instruction.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Sources.ExternalCopy
  alias Oneiroi.Seshat.Store
  alias Oneiroi.Seshat.Tables
  @github ~r{\Ahttps://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/blob/([^/\s]+)/([^\s#?]+)}
  @raw ~r{\Ahttps://raw\.githubusercontent\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/([^/\s]+)/([^\s#?]+)}
  @url ~r/\Ahttps?:\/\/[^\s]+\z/

  # ---- the locator, pure ----

  @doc """
  What a URL names: `{:ok, %{kind, key, url, ref}}`. A GitHub file (its
  page or its raw URL) is a `doc` keyed `github/<owner>/<repo>/<path>`
  at its ref; any other http(s) URL is a `web` page keyed by its digest.
  """
  @spec locate(String.t()) :: {:ok, map()} | :error
  def locate(url) when is_binary(url) do
    url = url |> String.trim() |> String.split("#") |> hd()

    cond do
      String.length(url) > 2_048 or not Regex.match?(@url, url) -> :error
      m = Regex.run(@github, url) -> doc(m)
      m = Regex.run(@raw, url) -> doc(m)
      true -> {:ok, %{kind: "web", key: web_key(url), url: url, ref: nil}}
    end
  end

  def locate(_other), do: :error

  defp doc([_whole, owner, repo, ref, path]) do
    path = URI.decode(path)

    {:ok,
     %{
       kind: "doc",
       key: "github/#{owner}/#{repo}/#{path}",
       url: "https://github.com/#{owner}/#{repo}/blob/#{ref}/#{path}",
       ref: ref
     }}
  end

  @doc "A web page's key: the first 16 hex of the SHA-256 of its URL."
  @spec web_key(String.t()) :: String.t()
  def web_key(url),
    do: :sha256 |> :crypto.hash(url) |> Base.encode16(case: :lower) |> binary_part(0, 16)

  @doc """
  Where a source's copy is kept in the library. A web page's file is its
  key and a slug of its title (seshat#74; the witness, 2026-11-14: the
  folder should read), `external/web/<key>-<slug>.md`, the title the one
  its first copy carried, so a later copy never moves it; with no title,
  the key alone. The citation stays the key: the path is read off the
  source's row, never rebuilt from a citation.
  """
  @spec copy_path(map(), String.t() | nil) :: String.t()
  def copy_path(x, title \\ nil)

  def copy_path(%{kind: "web", key: key}, title) do
    case title_slug(title) do
      "" -> "external/web/#{key}.md"
      slug -> "external/web/#{key}-#{slug}.md"
    end
  end

  def copy_path(%{kind: "doc", key: key}, _title),
    do:
      if(String.ends_with?(key, ".md"), do: "external/doc/#{key}", else: "external/doc/#{key}.md")

  @slug_chars 60

  defp title_slug(nil), do: ""

  defp title_slug(title) do
    title
    |> to_string()
    |> ExternalCopy.slugify()
    |> String.replace(~r/[^a-z0-9-]/, "")
    |> String.replace(~r/-+/, "-")
    |> String.slice(0, @slug_chars)
    |> String.trim("-")
  end

  @doc "A source's citation, for the resident's slug."
  @spec citation(String.t(), map()) :: String.t()
  def citation(slug, x), do: "#{slug}:#{x.kind}/#{x.key}"

  # ---- commissioning and fetching ----

  @doc """
  Commissions the source a URL names and asks the reader for its first
  copy; `{:ok, number, :new | :known}`. A source already commissioned is
  answered with its number, and nothing is asked again. Recorded with
  its read copy late, the number is the one its event recorded
  (seshat/library#7).
  """
  def commission(resident_id, session_key, url, %Actor{} = actor) do
    with {:ok, x} <- locate(url) |> located(),
         {:ok, events} <-
           Library.router_dispatch_recorded(%Commands.CommissionExternal{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             kind: x.kind,
             key: x.key,
             url: x.url,
             ref: x.ref,
             session_key: session_key
           }) do
      commissioned(resident_id, x.key, events)
    end
  end

  # A new source's number is its event's, so a read copy still behind
  # takes nothing from the answer; a known one's row is there already.
  defp commissioned(_resident_id, _key, [%{number: number} | _]), do: {:ok, number, :new}

  defp commissioned(resident_id, key, []) do
    row = Scope.resident(resident_id, fn -> Tables.external_by_key(key) end)
    {:ok, row.number, :known}
  end

  @doc "Asks the reader for a fresh copy of source `number`; `:ok`, or `:waiting` when one is already asked."
  def ask_fetch(resident_id, session_key, number, %Actor{} = actor) do
    with {:ok, events} <-
           Library.router_dispatch_recorded(%Commands.AskExternalFetch{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             number: number,
             session_key: session_key
           }) do
      if events == [], do: {:ok, :waiting}, else: {:ok, :asked}
    end
  end

  @doc """
  Keeps the copy the reader brought of source `number`
  (`%{text, title, commit}`): written whole under external/ with its
  provenance, recorded, and the conversation that asked told whether it
  differs from the copy before. The path.
  """
  def fetched(resident_id, number, %{} = copy, %Actor{} = actor) do
    text = to_string(field(copy, :text) || "")
    title = copy |> field(:title) |> to_string() |> String.trim() |> String.slice(0, 300)

    with %Store.External{status: "asked"} = row <- external(resident_id, number) || absent(number),
         :ok <- copy_ok(text),
         digest = "sha256:" <> Base.encode16(:crypto.hash(:sha256, text), case: :lower),
         commit = commit(field(copy, :commit)),
         path = named_path(row, title),
         :ok <- moved(resident_id, row, path, actor),
         now = Clock.now(),
         {:ok, _} <-
           Library.documents_write(
             resident_id,
             path,
             document(row, title, text, digest, commit, now),
             actor,
             core: true
           ),
         {:ok, _} <-
           Library.router_dispatch_recorded(%Commands.RecordExternalFetch{
             actor: actor,
             at: now,
             id: resident_id,
             number: number,
             path: path,
             title: if(title == "", do: row.url, else: title),
             content_hash: digest,
             commit: commit,
             bytes: byte_size(text)
           }) do
      tell(resident_id, row, fetched_line(row, path, digest), path)
      {:ok, path}
    else
      %Store.External{} -> {:ok, :not_asked}
      other -> other
    end
  end

  # The file's name is settled by its first copy's title: a copy already
  # named keeps its path; one kept under the key alone (before seshat#74)
  # takes its name now.
  defp named_path(%{kind: "web", path: path} = row, title) do
    if is_binary(path) and path != copy_path(row), do: path, else: copy_path(row, title)
  end

  defp named_path(row, _title), do: copy_path(row)

  # A copy kept under its key alone moves to its named path before the
  # new copy is written over it, so the repository's history follows one
  # file and the old name leaves no stray behind.
  defp moved(resident_id, %{path: from}, to, actor) when is_binary(from) and from != to do
    case Library.documents_move(resident_id, from, to, actor, core: true) do
      {:ok, _moved} -> :ok
      # Nothing there to move (a copy never written, or gone): the write lands it.
      {:error, %{site: :seshat_documents_move_absent}} -> :ok
      other -> other
    end
  end

  defp moved(_resident_id, _row, _to, _actor), do: :ok

  @doc """
  Names every copy still kept under its key alone (seshat#74): each web
  source with a copy and a title is moved to `<key>-<slug>.md`, its row
  following the move. Idempotent, run by the nightly pass, so the copies
  kept before the names came are named without a fetch. The moved paths.
  """
  def name_copies(resident_id, %Actor{} = actor) do
    for x <- Scope.resident(resident_id, fn -> Tables.externals([]) end),
        # A copy fetched with no title records its URL as the title: no name.
        x.kind == "web" and is_binary(x.path) and x.path == copy_path(x) and x.title != x.url,
        to = copy_path(x, x.title),
        to != x.path,
        match?(:ok, moved(resident_id, x, to, actor)),
        do: to
  end

  @doc "Records that the reader could not fetch source `number`, and tells the conversation that asked."
  def fail(resident_id, number, reason, %Actor{} = actor) do
    reason = reason |> to_string() |> String.slice(0, 2_000)

    with {:ok, events} <-
           Library.router_dispatch_recorded(%Commands.FailExternalFetch{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             number: number,
             reason: reason
           }) do
      if events != [],
        do: tell(resident_id, external(resident_id, number), "could not be fetched: #{reason}")

      :ok
    end
  end

  @doc "The external sources, newest first; `status:` narrows."
  def externals(resident_id, opts \\ []),
    do: Scope.resident(resident_id, fn -> Tables.externals(opts) end)

  @doc "One external source by number, or nil."
  def external(resident_id, number) when is_integer(number),
    do: Scope.resident(resident_id, fn -> Tables.external(number) end)

  def external(_resident_id, _number), do: nil

  @doc "One external source by its citation's kind and ref, or nil (`ExternalCopy.by_citation/3`)."
  defdelegate by_citation(resident_id, kind, ref), to: ExternalCopy

  # ---- reading ----

  @doc "The copy of a cited source, whole or the section an anchor names (`ExternalCopy.read/3`)."
  defdelegate read(resident_id, kind, ref), to: ExternalCopy

  # ---- helpers ----

  defp document(row, title, text, digest, commit, at) do
    commit_line = if commit, do: "commit: #{commit}\n", else: ""
    ref_line = if row.ref, do: "ref: #{row.ref}\n", else: ""

    "---\nsource: #{row.url}\nkind: #{row.kind}\nkey: #{row.key}\n#{ref_line}#{commit_line}" <>
      "fetched_at: #{DateTime.to_iso8601(at)}\ncontent_hash: #{digest}\ntitle: #{inspect(title)}\n" <>
      "---\n\n" <> text
  end

  defp fetched_line(row, path, digest) do
    cond do
      is_nil(row.content_hash) ->
        "the first copy is kept at #{path}."

      row.content_hash == digest ->
        "a fresh copy, the same words as the copy of #{iso(row.fetched_at)}."

      true ->
        "a fresh copy at #{path}; its words differ from the copy of #{iso(row.fetched_at)}, which the repository's history keeps."
    end
  end

  defp iso(nil), do: "before"
  defp iso(at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  defp copy_ok(text) do
    bound = Oneiroi.Config.fetch!(:seshat, :document_bytes) - 4_096

    if String.trim(text) != "" and byte_size(text) <= bound and String.valid?(text),
      do: :ok,
      else:
        {:error,
         Error.new(:seshat_external_copy_invalid, :seshat_externals_copy_invalid, bound: bound)}
  end

  defp commit(c) when is_binary(c) do
    if Regex.match?(~r/\A[0-9a-f]{7,64}\z/, c), do: c, else: nil
  end

  defp commit(_other), do: nil

  defp located({:ok, x}), do: {:ok, x}

  defp located(:error),
    do: {:error, Error.new(:seshat_external_invalid, :seshat_externals_locate_invalid)}

  # The conversation that asked is told by a house letter, as research's
  # is; a fetch asked from no conversation tells nobody.
  # The answer's kind is recorded as it is written (kumbukumbu#140).
  defp tell(resident_id, row, what, path \\ nil)
  defp tell(_resident_id, nil, _what, _path), do: :ok
  defp tell(_resident_id, %{session_key: nil}, _what, _path), do: :ok

  defp tell(resident_id, row, what, path) do
    _ =
      Kumbukumbu.letter_to_session(
        resident_id,
        row.session_key,
        "The reader, on external source ##{row.number} (#{row.url}): #{what}",
        Actor.platform(),
        %{answer: %{kind: "external", number: row.number, path: path}}
      )

    :ok
  end

  defp field(map, key) when is_map(map),
    do: Map.get(map, key) || Map.get(map, Atom.to_string(key))

  defp absent(what),
    do:
      {:error,
       Error.new(:seshat_no_such_external, :seshat_externals_absent, what: to_string(what))}
end
