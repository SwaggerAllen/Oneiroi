defmodule Oneiroi.Brain.Library.Introspection do
  @moduledoc """
  The resident reads the house and herself (brain#46): the platform's
  own source, the code running her, and her own repository, the record
  of her life, with its history. Read only, both; the raw event stack is
  not opened here (the next stage, behind the seals).

  The seals are an explicit list, on the record (spec §6.4 as amended,
  the resident's design note of 2026-11-02): **trial contents and the
  judge's prompts are witness-only, and everything else is readable by
  default.** A trial's contents never reach a file either reads (the
  regression stream is sealed and never exported, eunomia#12), so the
  list below names the judge's prompts. A sealed path is listed as
  sealed, never hidden, so the boundary itself is something she can see.

  Paths are relative and plain (no `..`, no absolute, no empty segment);
  nothing outside the root is reached, and the build's own leftovers and
  a repository's `.git` are not listed.
  """

  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Toolkit

  alias Oneiroi.Config
  alias Oneiroi.SimaQian

  # The seals (brain#46): witness-only by explicit list, in the source.
  @sealed [~r{\Apriv/prompts/judge_[^/]*\z}]

  # Never listed or searched: a repository's own machinery and a build's
  # leftovers, which are not the code or the record. A build directory
  # goes by its prefix: a checkout in a synced folder keeps it as
  # `_build.nosync`, and the sync service leaves copies (`_build 2`).
  @skipped ~w(.git deps node_modules storybook-static cover .elixir_ls)

  # Bounds (brain#46): a search answers at most this many hits and reads
  # files up to this size; a page is the library's read size.
  @hits 30
  @file_bytes 1_000_000

  @type scope :: :source | {:repo, String.t()}

  @doc "The root a scope reads: the source the platform runs from, or the resident's repository."
  @spec root(scope()) :: {:ok, Path.t()} | {:error, term()}
  def root(:source), do: {:ok, Path.expand(Config.fetch!(:brain, :source_dir))}

  def root({:repo, _resident_id}),
    do: {:error, Error.new(:brain_path_invalid, :brain_introspection_repo_has_no_root)}

  @doc "Whether a source path is sealed: witness-only by the explicit list."
  @spec sealed?(scope(), String.t()) :: boolean()
  def sealed?(:source, path), do: Enum.any?(@sealed, &Regex.match?(&1, path))
  def sealed?({:repo, _id}, _path), do: false

  @doc "A directory's entries, folders first, each `%{name, dir?, sealed?}`; `nil` or `\"\"` is the root."
  @spec list(scope(), String.t() | nil) :: {:ok, [map()]} | {:error, Error.t()}
  # Her repository is read through the repositories' port (sima-qian#57):
  # its folders are the paths its files are under.
  def list({:repo, resident_id}, path) do
    with {:ok, rel} <- relative(path || ""),
         {:ok, files} <- SimaQian.repo_snapshot({:resident, resident_id}) do
      prefix = if rel == "", do: "", else: rel <> "/"

      entries =
        for f <- Map.keys(files),
            String.starts_with?(f, prefix),
            [name | rest] = String.split(String.replace_prefix(f, prefix, ""), "/"),
            not skipped?(name),
            uniq: true,
            do: %{name: name, path: join(rel, name), dir?: rest != [], sealed?: false}

      if entries == [] and rel != "",
        do:
          {:error,
           Error.new(:brain_path_absent, :brain_introspection_list_repo_absent, path: rel)},
        else: {:ok, Enum.sort_by(entries, &{not &1.dir?, &1.name})}
    end
  end

  def list(scope, path) do
    with {:ok, rel} <- relative(path || ""),
         {:ok, root} <- root(scope),
         full = Path.join(root, rel),
         true <-
           File.dir?(full) ||
             {:error, Error.new(:brain_path_absent, :brain_introspection_list_absent, path: rel)},
         {:ok, names} <- File.ls(full) do
      entries =
        names
        |> Enum.reject(&skipped?/1)
        |> Enum.map(fn name ->
          sub = join(rel, name)

          %{
            name: name,
            path: sub,
            dir?: File.dir?(Path.join(full, name)),
            sealed?: sealed?(scope, sub)
          }
        end)
        |> Enum.sort_by(&{not &1.dir?, &1.name})

      {:ok, entries}
    end
  end

  @doc """
  A text file's content from `from` (a character offset), at most a
  page: `{:ok, text, next}` where `next` is where the following page
  starts, or nil at the end. A sealed path is refused as `brain_path_sealed`.
  """
  @spec read(scope(), String.t(), non_neg_integer()) ::
          {:ok, String.t(), non_neg_integer() | nil, non_neg_integer()}
          | {:error, Error.t()}
  def read(scope, path, from \\ 0) do
    page = Toolkit.page_size(Config.fetch!(:brain, :library_read_chars))

    with {:ok, rel} <- relative(path),
         true <-
           rel != "" || {:error, Error.new(:brain_path_invalid, :brain_introspection_read_root)},
         false <-
           sealed?(scope, rel) &&
             {:error, Error.new(:brain_path_sealed, :brain_introspection_read_sealed, path: rel)},
         {:ok, content} <- content(scope, rel) do
      total = String.length(content)
      from = max(from, 0)
      slice = String.slice(content, from, page)
      next = if from + page < total, do: from + page, else: nil
      {:ok, slice, next, total}
    end
  end

  @doc "Lines matching `query` (case-insensitive, literal) across the source's text files, sealed ones skipped: `%{path, line, text}`, at most #{@hits}."
  @spec search(scope(), String.t()) :: {:ok, [map()]} | {:error, Error.t()}
  def search(scope, query) when is_binary(query) do
    needle = query |> String.trim() |> String.downcase()

    if needle == "" do
      {:error, Error.new(:brain_path_invalid, :brain_introspection_search_empty)}
    else
      searched(scope, needle)
    end
  end

  @doc "The history of the resident's repository, or of one path in it, newest first."
  @spec log(String.t(), String.t() | nil, pos_integer()) :: {:ok, [map()]} | {:error, term()}
  def log(resident_id, path, limit) do
    with {:ok, rel} <- relative(path || "") do
      SimaQian.repo_log({:resident, resident_id}, if(rel == "", do: nil, else: rel), limit)
    end
  end

  # ---- helpers ----

  defp relative(path) when is_binary(path) do
    segments =
      path |> String.trim() |> String.trim_trailing("/") |> String.split("/", trim: false)

    cond do
      path |> String.trim() |> String.trim_trailing("/") == "" ->
        {:ok, ""}

      String.starts_with?(String.trim(path), "/") ->
        {:error, Error.new(:brain_path_invalid, :brain_introspection_path_absolute)}

      Enum.any?(segments, &(&1 in ["", ".", ".."] or skipped?(&1))) ->
        {:error, Error.new(:brain_path_invalid, :brain_introspection_path_segment)}

      true ->
        {:ok, Enum.join(segments, "/")}
    end
  end

  defp relative(_path),
    do: {:error, Error.new(:brain_path_invalid, :brain_introspection_path_not_text)}

  defp searched({:repo, resident_id}, needle) do
    with {:ok, files} <- SimaQian.repo_snapshot({:resident, resident_id}) do
      {:ok,
       files
       |> Map.keys()
       |> Enum.sort()
       |> Stream.flat_map(fn path ->
         case SimaQian.repo_text({:resident, resident_id}, path) do
           text when is_binary(text) -> lines(path, text, needle)
           nil -> []
         end
       end)
       |> Enum.take(@hits)}
    end
  end

  defp searched(scope, needle) do
    with {:ok, root} <- root(scope) do
      {:ok,
       root |> walk("", scope) |> Stream.flat_map(&hits(root, &1, needle)) |> Enum.take(@hits)}
    end
  end

  # A file's words: her repository's through the port, the source's from disk.
  defp content({:repo, resident_id}, rel) do
    case SimaQian.repo_text({:resident, resident_id}, rel) do
      nil ->
        if match?({:ok, [_ | _]}, list({:repo, resident_id}, rel)),
          do: {:error, Error.new(:brain_path_invalid, :brain_introspection_read_repo_folder)},
          else: {:error, Error.new(:brain_path_absent, :brain_introspection_read_repo_absent)}

      bytes ->
        valid_text(bytes)
    end
  end

  defp content(scope, rel) do
    with {:ok, root} <- root(scope), do: text(Path.join(root, rel))
  end

  defp valid_text(bytes) do
    if String.valid?(bytes) and not String.contains?(bytes, <<0>>),
      do: {:ok, bytes},
      else: {:error, Error.new(:brain_path_binary, :brain_introspection_read_repo_binary)}
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp text(full) do
    case File.read(full) do
      {:ok, bytes} ->
        if String.valid?(bytes) and not String.contains?(bytes, <<0>>),
          do: {:ok, bytes},
          else: {:error, Error.new(:brain_path_binary, :brain_introspection_read_binary)}

      {:error, :eisdir} ->
        {:error, Error.new(:brain_path_invalid, :brain_introspection_read_folder)}

      {:error, _} ->
        {:error, Error.new(:brain_path_absent, :brain_introspection_read_absent)}
    end
  end

  # Every file under `rel`, depth first, skipping the skipped and the sealed.
  defp walk(root, rel, scope) do
    full = Path.join(root, rel)

    case File.ls(full) do
      {:ok, names} ->
        names
        |> Enum.sort()
        |> Enum.reject(&skipped?/1)
        |> Stream.flat_map(&files(root, join(rel, &1), scope))

      {:error, _} ->
        []
    end
  end

  defp files(root, sub, scope) do
    cond do
      File.dir?(Path.join(root, sub)) -> walk(root, sub, scope)
      sealed?(scope, sub) -> []
      true -> [sub]
    end
  end

  defp join("", name), do: name
  defp join(rel, name), do: Path.join(rel, name)

  # sobelow_skip ["Traversal.FileModule"]
  defp hits(root, rel, needle) do
    full = Path.join(root, rel)

    # A file listed by the walk can be gone by the time it is read (a
    # build, a checkout, another request's scratch directory): it is
    # passed over, never a raise that fails the whole search.
    with {:ok, %{size: size}} when size <= @file_bytes <- File.stat(full),
         {:ok, content} <- text(full) do
      lines(rel, content, needle)
    else
      _ -> []
    end
  end

  defp lines(rel, content, needle) do
    content
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.filter(fn {line, _n} -> String.contains?(String.downcase(line), needle) end)
    |> Enum.map(fn {line, n} ->
      %{path: rel, line: n, text: String.slice(String.trim(line), 0, 200)}
    end)
  end

  defp skipped?(name), do: name in @skipped or String.starts_with?(name, "_build")
end
