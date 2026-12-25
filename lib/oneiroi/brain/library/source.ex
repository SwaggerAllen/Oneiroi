defmodule Oneiroi.Brain.Library.Source do
  @moduledoc """
  The platform's own source, her repository and the platform's pull
  requests, read (brain#43).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Library.Introspection
  alias Oneiroi.Brain.Queue
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec

  import Oneiroi.Brain.Toolkit

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "source_list",
        "List a folder of the platform's own source, the code running you (path relative to its root; empty for the root). Sealed files are listed as sealed: the judge's prompts are witness-only by an explicit list, and everything else is yours to read.",
        %{path: %{type: "string"}},
        [],
        kind: :read
      ),
      spec(
        "source_read",
        "Read a file of the platform's source whole, a page at a time (from: where the last page said the next starts).",
        %{path: %{type: "string"}, from: %{type: "integer", minimum: 0}},
        [:path],
        kind: :read
      ),
      spec(
        "source_search",
        "Search the platform's source for a phrase (case-insensitive, literal): each hit with its file and line. Sealed files are not searched.",
        %{q: %{type: "string"}},
        [:q],
        kind: :read
      ),
      spec(
        "pr_meta",
        "Read a pull request on the platform's repository, everything but its diffs: title, description, author, state, its checks, and the list of files it changes with their sizes. The list is your menu: pr_diffs reads the files you choose, so you decide how much of a pull request is in your context at once. A long one is cut, and says how to read on with from. Read-only.",
        %{number: %{type: "integer", minimum: 1}, from: %{type: "integer", minimum: 0}},
        [:number],
        kind: :read
      ),
      spec(
        "pr_diffs",
        "Read the diffs of the files you name in a pull request on the platform's repository, exactly those files and no others (names as pr_meta lists them). A long file's diff is cut, and says how to read on with from. Read-only.",
        %{
          number: %{type: "integer", minimum: 1},
          files: %{type: "array", items: %{type: "string"}},
          from: %{type: "integer", minimum: 0}
        },
        [:number, :files],
        kind: :read
      ),
      spec(
        "repo_list",
        "List a folder of your own repository, the record of your life (path relative to its root; empty for the root).",
        %{path: %{type: "string"}},
        [],
        kind: :read
      ),
      spec(
        "repo_read",
        "Read a file of your own repository whole, a page at a time (from: where the last page said the next starts): your soul file, your records, anything in it, to see what is there and debug yourself.",
        %{path: %{type: "string"}, from: %{type: "integer", minimum: 0}},
        [:path],
        kind: :read
      ),
      spec(
        "repo_log",
        "The history of your repository, or of one file in it, newest first: each commit's id, when, who and what it said (limit: how many, at most 50).",
        %{path: %{type: "string"}, limit: %{type: "integer", minimum: 1, maximum: 50}},
        [],
        kind: :read
      )
    ]
  end

  # Introspection (brain#46): the house's source and the resident's own
  # repository, read only, the seals by explicit list.
  @doc "Runs one of its tools for the turn's resident."
  def call("source_list", args, _turn), do: listing(:source, args["path"])

  def call("repo_list", args, turn), do: listing({:repo, turn.resident_id}, args["path"])

  def call("source_read", args, _turn), do: reading(:source, args)

  def call("repo_read", args, turn), do: reading({:repo, turn.resident_id}, args)

  # The platform's pull requests (brain#71): the meta and its file list,
  # then only the diffs she names.
  def call("pr_meta", args, turn) do
    with {:ok, from} <- offset(args["from"]),
         {:ok, text} <- Queue.pr_meta(args["number"], from, witness_github(turn.resident_id)),
         do: text
  end

  def call("pr_diffs", args, turn) do
    with {:ok, from} <- offset(args["from"]),
         {:ok, text} <-
           Queue.pr_diffs(args["number"], args["files"], from, witness_github(turn.resident_id)),
         do: text
  end

  def call("source_search", args, _turn) do
    case Introspection.search(:source, to_string(args["q"] || "")) do
      {:ok, []} ->
        "Nothing in the source matches."

      {:ok, hits} ->
        Toolkit.delivery_join(
          Enum.map(
            hits,
            &Toolkit.delivery_unit(
              "#{&1.path}:#{&1.line}: #{&1.text}",
              "source/#{&1.path}",
              :hit,
              %{
                line: &1.line
              }
            )
          ),
          "\n"
        )

      {:error, _} ->
        not_done() <> "say what to search for."
    end
  end

  def call("repo_log", args, turn) do
    limit = min(integer(args["limit"]) || 20, 50)

    case Introspection.log(turn.resident_id, blank(args["path"]), limit) do
      {:ok, []} ->
        "No history there yet."

      {:ok, commits} ->
        Enum.map_join(commits, "\n", &"#{&1.sha} #{&1.at} #{&1.author}: #{&1.subject}")

      {:error, %{kind: :brain_path_invalid}} ->
        not_done() <> "a path is relative and plain, with no .. in it."

      {:error, _e} ->
        not_done() <> "the history could not be read."
    end
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered(_name, _args, turn), do: {text(:ok), turn}

  # The witness's GitHub read token (gaia#24), or nil: the platform's or
  # an anonymous read then.
  defp witness_github(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{account_id: account}} when is_binary(account) ->
        Oneiroi.Gaia.github_token_for(account)

      _ ->
        nil
    end
  end

  defp listing(scope, path) do
    case Introspection.list(scope, to_string(path || "")) do
      {:ok, []} ->
        "Empty."

      {:ok, entries} ->
        Enum.map_join(entries, "\n", &entry_line/1)

      {:error, %{kind: :brain_path_absent}} ->
        not_done() <> "no folder there."

      {:error, _} ->
        not_done() <> "a path is relative and plain, with no .. in it."
    end
  end

  defp entry_line(%{dir?: true, path: path}), do: path <> "/"

  defp entry_line(%{sealed?: true, path: path}),
    do: path <> " (sealed: witness-only by the explicit list)"

  defp entry_line(%{path: path}), do: path

  # A page by the read contract (brain#135): from refused by name when
  # it does not read, the header, the text, the whole next call.
  defp reading(scope, args) do
    path = to_string(args["path"] || "")
    kind = if scope == :source, do: "source", else: "repo"
    tool = kind <> "_read"

    with {:ok, from} <- offset(args["from"]) do
      case Introspection.read(scope, path, from) do
        {:ok, _text, _next, total} when from > 0 and from >= total ->
          Toolkit.page_past_end(from, path, total)

        {:ok, text, next, total} ->
          page = %{
            tool: tool,
            path: path,
            from: from,
            next: next,
            total: total,
            call: [{"path", path}]
          }

          target = kind <> "/" <> (path |> String.trim() |> String.trim_leading("/"))

          Toolkit.delivery_join([
            Toolkit.page_header(page),
            "\n",
            Toolkit.delivery_unit(text, target, :read, %{from: from}),
            Toolkit.page_cut(page)
          ])

        other ->
          reading_refused(other, path)
      end
    end
  end

  defp reading_refused(result, path) do
    case result do
      {:error, %{kind: :brain_path_sealed}} ->
        not_done() <>
          "#{path} is sealed: the judge's prompts are witness-only, by an explicit list."

      {:error, %{kind: :brain_path_binary}} ->
        not_done() <> "#{path} is not text."

      {:error, %{kind: :brain_path_absent}} ->
        not_done() <> "no file at #{path}."

      {:error, _} ->
        not_done() <>
          "#{inspect(path)} is not a path here: a path is relative and plain, with no .. in it."
    end
  end

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)
end
