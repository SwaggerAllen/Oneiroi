defmodule Oneiroi.Seshat.Library.Landed do
  @moduledoc """
  A write whose file landed settles what it answers (seshat/sources#2,
  xenia#32). The answers the reader sends (a digest, a research
  question's notes and `task.md`, a route's reading) go through the core
  write here: when that write returns an error, raises or exits, the
  file is read back from her repository once. Holding exactly the words
  that were sent, the failure is logged by its class and stack, never its
  message or her words, and the write counts as done, so the caller goes
  on to record the answer. Holding anything else, or unreadable, the
  write fails as it did: the error returned, the raise raised again, the
  exit exited again.

  The words compared are the very text the caller rendered once and
  handed to the write, whole: a file merely being at the path is never
  enough.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.Seshat.Library.RowsFiles
  alias Oneiroi.SimaQian

  @doc "`Documents.write/5`, settled by the file when the write fails after it landed: `{:ok, answer}` or the write's own failure."
  @spec write(String.t(), String.t(), String.t(), Actor.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def write(resident_id, path, content, %Actor{} = actor, opts \\ []) when is_binary(content) do
    case Documents.write(resident_id, path, content, actor, opts) do
      {:ok, _answer} = ok -> ok
      {:error, error} = failed -> settle(resident_id, path, content, error, [], fn -> failed end)
    end
  rescue
    e ->
      stack = __STACKTRACE__
      settle(resident_id, path, content, e, stack, fn -> reraise(e, stack) end)
  catch
    :exit, reason ->
      stack = __STACKTRACE__
      settle(resident_id, path, content, {:exit, reason}, stack, fn -> exit(reason) end)
  end

  @doc "`RowsFiles.write/5`, each file settled as `write/5` settles one: `:ok`, or the first file's failure."
  @spec rows_files(module(), String.t(), term(), term(), Actor.t()) :: :ok | {:error, term()}
  def rows_files(renderer, resident_id, key, rows, %Actor{} = actor) do
    renderer
    |> SimaQian.rows_files(key, rows)
    |> Enum.reduce_while(:ok, fn {path, content}, :ok ->
      case write(resident_id, path, content, actor, RowsFiles.options()) do
        {:ok, _} -> {:cont, :ok}
        other -> {:halt, other}
      end
    end)
  end

  # Read back once; the same words whole, or the write's own failure.
  defp settle(resident_id, path, content, cause, stack, failed) do
    if landed?(resident_id, path, content) do
      Logger.warning(
        "seshat: a write failed after its file landed with the words sent, so the answer goes on; at #{stack(stack)}",
        [component: "seshat"] ++
          Oneiroi.Error.metadata(
            Error.caught(:seshat_write_landed, :seshat_landed_write_failed_late, cause)
          )
      )

      {:ok, %{path: path, landed: true}}
    else
      failed.()
    end
  end

  # A file that cannot be read back has not landed for this purpose: the
  # write fails as it did.
  defp landed?(resident_id, path, content) do
    match?({:ok, ^content, _sha}, SimaQian.repo_read({:resident, resident_id}, path))
  rescue
    e ->
      _unread = Error.caught(:seshat_write_landed, :seshat_landed_read_raised, e)
      false
  catch
    :exit, reason ->
      _unread = Error.caught(:seshat_write_landed, :seshat_landed_read_exited, {:exit, reason})
      false
  end

  # The stack's places alone: a frame's arguments can be her words, so
  # each is cut to its arity.
  defp stack([]), do: "no stack (the write returned its error)"

  defp stack(stack) do
    stack
    |> Enum.map(fn
      {m, f, args, loc} when is_list(args) -> {m, f, length(args), loc}
      frame -> frame
    end)
    |> Exception.format_stacktrace()
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end
end
