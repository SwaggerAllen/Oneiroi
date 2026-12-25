defmodule Mix.Tasks.Oneiroi.Docs.Split do
  @shortdoc "Splits a system doc into its top file and subsystem files"
  @moduledoc """
  `mix oneiroi.docs.split <system> <plan.yaml>`: splits
  `systems/<system>.md` and its `.reasons.md` sibling into the top file
  and the subsystem files the plan names (apsu#91), as
  `Oneiroi.Apsu.Docs.Split` says: each named decision and its reason
  moved byte for byte with its bare ids qualified, the front matter split,
  each subsystem file's head left as a stub to write by hand, and the top
  file's subsystem list rendered. The split is verified before anything
  is written, and nothing is written when it fails.

  `mix oneiroi.docs.split <system> --verify <rev>`: the same check against
  the tree as it now stands, the old files read from git at `<rev>` (the
  commit before the split): every decision of the old file resolves in
  the new files with its text and its reason byte-identical, apart from
  the qualified ids. A hand pass that rewrote a decision shows here by its
  id. Exit 1 on any finding.

  Reads and writes the files under the working directory, and with
  `--verify` its git history; touches no database and starts nothing.
  """
  use Mix.Task
  use Boundary, classify_to: Oneiroi.Application

  alias Oneiroi.Apsu.Docs.Graph
  alias Oneiroi.Apsu.Docs.Split
  alias Oneiroi.Apsu.Docs.Tree

  @usage "usage: mix oneiroi.docs.split <system> <plan.yaml> | <system> --verify <rev>"

  @impl Mix.Task
  def run(args) do
    case OptionParser.parse(args, strict: [verify: :string]) do
      {[], [system, plan], []} -> split(system, plan)
      {[verify: rev], [system], []} -> verify(system, rev)
      _other -> Mix.raise(@usage)
    end
  end

  # Sobelow reads these reads and writes as traversals; each path is a
  # system doc under the working directory, or the plan the caller names.
  # sobelow_skip ["Traversal.FileModule"]
  defp split(system, plan_path) do
    top = Tree.doc_file(system)
    unless File.regular?(top), do: Mix.raise("#{top}: no such file")

    plan =
      case Split.parse_plan(File.read!(plan_path)) do
        {:ok, plan} -> plan
        {:error, line, why} -> Mix.raise("#{plan_path}:#{line}: #{why}")
      end

    source = %{top: File.read!(top), reasons: read(Tree.reasons_file(system))}
    opts = [names: names(), existing: Path.wildcard("systems/#{system}/*.md")]

    files =
      case Split.split(system, source, plan, opts) do
        {:ok, files} -> files
        {:refused, why} -> Mix.raise(why)
      end

    case Split.verify(system, source, files, opts) do
      [] ->
        :ok

      problems ->
        Mix.raise(Enum.join(["the split does not verify, nothing written:" | problems], "\n"))
    end

    for {path, text} <- Enum.sort(files) do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, text)
    end

    moved = plan.subsystems |> Enum.map(&length(&1.decisions)) |> Enum.sum()

    Mix.shell().info(
      "#{top}: #{moved} decisions moved into #{length(plan.subsystems)} subsystem files, verified; write each subsystem's head, #1 Owns and Depends on, then run mix oneiroi.spec and mix oneiroi.audit"
    )
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp verify(system, rev) do
    old = %{
      top: git_show!(rev, Tree.doc_file(system)),
      reasons: git_show(rev, Tree.reasons_file(system))
    }

    new =
      for path <-
            [Tree.doc_file(system), Tree.reasons_file(system)] ++
              Path.wildcard("systems/#{system}/*.md"),
          File.regular?(path),
          into: %{},
          do: {path, File.read!(path)}

    case Split.verify(system, old, new, names: names()) do
      [] ->
        Mix.shell().info(
          "#{Tree.doc_file(system)}: every decision of #{rev} verified in the split"
        )

      problems ->
        Mix.raise(Enum.join(problems, "\n"))
    end
  end

  defp names, do: File.cwd!() |> Graph.load() |> Map.get(:systems) |> Map.keys()

  # sobelow_skip ["Traversal.FileModule"]
  defp read(path), do: if(File.regular?(path), do: File.read!(path))

  defp git_show!(rev, path) do
    case git_show(rev, path) do
      nil -> Mix.raise("#{path} cannot be read at #{rev}")
      text -> text
    end
  end

  # sobelow_skip ["CI.System"]
  defp git_show(rev, path) do
    case System.cmd("git", ["show", "#{rev}:#{path}"], stderr_to_stdout: true) do
      {out, 0} -> out
      _failed -> nil
    end
  end
end
