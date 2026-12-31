defmodule Oneiroi.Seshat.Library.WorkFiles do
  @moduledoc """
  The `work` kind's files (seshat/kinds#2, sunna/queue#39, #40): an
  activity plugin's state files and run folders in the bound resident's
  repository, under `work/<plugin key>/`.

  - **Setup.** The declared files a run's setup finds missing are written
    with their starting contents in one commit naming the run; a file that
    exists is never touched, whatever it holds, and none missing is no
    commit, so setup is safe to run again.
  - **Who writes.** The platform (setup, and the opening's own fields),
    and the holder of a live run of the plugin whose root it is, inside
    that root (`guard/4`); any other write to `work/` is refused, naming
    the root. From a run, a state write (one naming the commit it read)
    outside the root is refused too; her ordinary writes are not.
  - **Never twice over one base.** A write to a declared state file names
    the commit it read; a file moved since is refused, naming the newer
    commit. Its frontmatter carries declared fields only, an undeclared
    one refused by name (sunna/queue#39).
  - **Folders.** A folder's pin is the latest commit that touched it,
    whatever else changed in her repository; its listing at a commit is
    each file's path, title and size (seshat/citations#2).
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Library.PlatformMatter
  alias Oneiroi.SimaQian

  @platform Actor.new(:job, "plugins")

  @doc "The kind's folder."
  def folder, do: "work/"

  @doc """
  One operation on her `work/` files, for the platform's runs
  (`Oneiroi.Sunna.Wake`'s `work_files/3`):

  - `:setup`, `%{files: [{path, contents}], message}`: the missing ones
    written in one commit, `{:ok, %{commit, written}}`;
  - `:read`, `%{paths, at}`: their words at one commit (`at` nil: the
    head), `{:ok, %{commit, files}}`;
  - `:put_fields`, `%{path, fields, message}`: frontmatter fields set by
    the platform, `{:ok, %{commit}}`;
  - `:pin`, `%{folder}`: the latest commit that touched it, or nil;
  - `:listing`, `%{folder, at}`: `{:ok, [%{path, title, bytes, text}]}`;
  - `:slug`: her slug, for the citations.
  """
  def run(resident_id, :setup, %{files: files, message: message}) do
    repo = {:resident, resident_id}

    with {:ok, snapshot} <- SimaQian.repo_snapshot(repo) do
      missing = Enum.reject(files, fn {path, _} -> Map.has_key?(snapshot, path) end)
      set_up(resident_id, repo, missing, message)
    end
  end

  def run(resident_id, :read, %{paths: paths} = args) do
    repo = {:resident, resident_id}

    with {:ok, commit} <- at(repo, Map.get(args, :at)) do
      files = if commit, do: SimaQian.repo_texts_at(repo, commit, paths), else: %{}
      {:ok, %{commit: commit, files: files}}
    end
  end

  def run(resident_id, :put_fields, %{path: path, fields: fields, message: _}) do
    repo = {:resident, resident_id}
    text = SimaQian.repo_text(repo, path) || ""
    next = Citations.with_frontmatter(text, fields)

    with {:ok, _} <-
           documents().write(resident_id, path, next, @platform, core: true),
         {:ok, head} <- SimaQian.repo_head(repo),
         do: {:ok, %{commit: head}}
  end

  def run(resident_id, :pin, %{folder: folder}), do: pin(resident_id, folder)

  def run(resident_id, :listing, %{folder: folder, at: commit}) do
    repo = {:resident, resident_id}

    with {:ok, snapshot} <- SimaQian.repo_snapshot_at(repo, commit) do
      paths = SimaQian.repo_under(snapshot, String.trim_trailing(folder, "/") <> "/")
      texts = SimaQian.repo_texts_at(repo, commit, paths)

      {:ok,
       for path <- paths do
         text = Map.get(texts, path, "")
         %{path: path, title: Citations.title(path, text), bytes: byte_size(text), text: text}
       end}
    end
  end

  def run(resident_id, :slug, _args) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{slug: slug}} -> {:ok, slug}
      other -> other
    end
  end

  defp set_up(_resident_id, repo, [], _message) do
    with {:ok, head} <- SimaQian.repo_head(repo), do: {:ok, %{commit: head, written: []}}
  end

  defp set_up(resident_id, repo, missing, message) do
    with {:ok, _} <- documents().write_all(resident_id, missing, @platform, message),
         {:ok, head} <- SimaQian.repo_head(repo) do
      {:ok, %{commit: head, written: Enum.map(missing, &elem(&1, 0))}}
    end
  end

  # Named at the call: the documents' write runs this module's guard, so
  # an alias here would be a cycle `mix xref graph --format cycles` counts.
  defp documents, do: :"Elixir.Oneiroi.Seshat.Library.Documents"

  defp at(repo, nil), do: SimaQian.repo_head(repo)
  defp at(_repo, commit), do: {:ok, commit}

  defp words(text) when is_binary(text), do: PlatformMatter.strip(text)
  defp words(none), do: none

  @doc "The latest commit that touched `folder`, full, or nil when none has (sunna/queue#40)."
  def pin(resident_id, folder) do
    repo = {:resident, resident_id}

    case SimaQian.repo_log(repo, String.trim_trailing(folder, "/"), 1) do
      {:ok, [%{sha: short} | _]} -> SimaQian.repo_resolve(repo, short)
      {:ok, []} -> {:ok, nil}
      other -> other
    end
  end

  @doc """
  The check on a write of hers (sunna/queue#39, seshat/kinds#2): `:ok`,
  `{:ok, :run}` for a write to `work/` a live run of its plugin may make,
  or the refusal naming the rule. `run` is the live plugin run the
  writing conversation holds (`Oneiroi.Sunna.step_run_for_session/2`),
  or nil; `base`, the commit the write says it read.
  """
  def guard(_resident_id, _path, _content, %{core: true}), do: :ok

  def guard(resident_id, path, content, %{run: run, base: base}) do
    if String.starts_with?(path, folder()),
      do: in_work(resident_id, path, content, run, base),
      else: outside_work(path, run, base)
  end

  defp in_work(_resident_id, path, _content, nil, _base),
    do:
      {:error,
       Error.new(:seshat_work_not_from_run, :seshat_work_not_from_run,
         path: path,
         root: root_of(path)
       )}

  defp in_work(resident_id, path, content, run, base) do
    if String.starts_with?(path, run.root),
      do: declared(resident_id, path, content, run, base),
      else:
        {:error,
         Error.new(:seshat_work_outside_root, :seshat_work_outside_root,
           path: path,
           root: run.root
         )}
  end

  # From a run, a state write (one naming its base) outside the root is
  # refused; her ordinary writes are not.
  defp outside_work(path, %{root: root}, base) when is_binary(base),
    do:
      {:error,
       Error.new(:seshat_work_outside_root, :seshat_work_state_outside_root,
         path: path,
         root: root
       )}

  defp outside_work(_path, _run, _base), do: :ok

  defp declared(resident_id, path, content, run, base) do
    case Map.get(run.files, path) do
      nil ->
        {:ok, :run}

      %{fields: fields} = file ->
        with :ok <- fields_declared(path, content, fields),
             :ok <- over_base(resident_id, path, base),
             :ok <- opening_kept(resident_id, path, content, Map.get(file, :opening, [])),
             do: {:ok, :run}
    end
  end

  # The opening's own fields are the platform's (sunna/queue#39): her
  # write keeps them as they stand.
  defp opening_kept(_resident_id, _path, _content, []), do: :ok

  defp opening_kept(resident_id, path, content, fields) do
    {now, _} = Citations.frontmatter(SimaQian.repo_text({:resident, resident_id}, path) || "")
    {next, _} = Citations.frontmatter(content)

    case Enum.find(fields, &(Map.get(now, &1) != Map.get(next, &1))) do
      nil ->
        :ok

      field ->
        {:error,
         Error.new(:seshat_work_opening_field, :seshat_work_opening_field,
           path: path,
           field: field
         )}
    end
  end

  defp fields_declared(path, content, fields) do
    {front, _body} = Citations.frontmatter(content)

    case Enum.find(Map.keys(front), &(&1 not in fields)) do
      nil ->
        :ok

      field ->
        {:error,
         Error.new(:seshat_work_field_undeclared, :seshat_work_field_undeclared,
           path: path,
           field: field
         )}
    end
  end

  defp over_base(_resident_id, path, nil),
    do: {:error, Error.new(:seshat_work_base_missing, :seshat_work_base_missing, path: path)}

  # The file as it stood at the base is the file as it stands: nothing
  # has written it since the commit the write read (a commit elsewhere in
  # her repository moves nothing). Otherwise refused, naming the latest
  # commit that wrote it.
  defp over_base(resident_id, path, base) do
    repo = {:resident, resident_id}
    then = Map.get(SimaQian.repo_texts_at(repo, base, [path]), path)

    # Her words, the platform's front matter no part of them: a publish
    # since the base (seshat/library#20) moved nothing she wrote.
    if words(then) == words(SimaQian.repo_text(repo, path)) do
      :ok
    else
      case SimaQian.repo_log(repo, path, 1) do
        {:ok, [%{sha: latest} | _]} ->
          {:error,
           Error.new(:seshat_work_base_moved, :seshat_work_base_moved, path: path, newer: latest)}

        {:ok, []} ->
          :ok

        {:error, _} = failed ->
          failed
      end
    end
  end

  defp root_of(path) do
    case String.split(path, "/") do
      ["work", key | _] -> "work/#{key}/"
      _ -> folder()
    end
  end
end
