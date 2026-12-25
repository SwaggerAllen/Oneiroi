defmodule Mix.Tasks.Oneiroi.Spec do
  @shortdoc "Renders the spec's feature table from design/features.yaml"
  @moduledoc """
  `mix oneiroi.spec`: renders the feature inventory of
  `design/oneiroi-spec.md` §4 from `design/features.yaml` (apsu#38), so
  a row is edited as data and the spec still reads as a table.

  `mix oneiroi.spec --from-spec` goes the other way: it converts the
  spec's table into the YAML, for an edit made in the table. Either way
  the two then agree, and `mix oneiroi.audit`'s `spec_features` check
  fails while they do not.

  Either way it also renders every split system's subsystem list
  (apsu#91): the lines between the top file's `<!-- oneiroi:subsystems
  -->` markers, from each subsystem file's `scope:`
  (`Oneiroi.Apsu.Docs.Subsystems`), which the `docs` check fails on
  while they differ. A system with subsystem files and no markers is
  refused by name.

  Reads and writes those files under the working directory; touches no
  database and starts nothing.
  """
  use Mix.Task
  use Boundary, classify_to: Oneiroi.Application

  alias Oneiroi.Apsu.Docs.Features
  alias Oneiroi.Apsu.Docs.Subsystems
  alias Oneiroi.Apsu.Docs.Tree

  @yaml "design/features.yaml"
  @spec_path "design/oneiroi-spec.md"

  @impl Mix.Task
  def run(args) do
    case OptionParser.parse(args, strict: [from_spec: :boolean]) do
      {[from_spec: true], [], []} -> from_spec()
      {[], [], []} -> to_spec()
      _other -> Mix.raise("usage: mix oneiroi.spec [--from-spec]")
    end

    subsystem_lists()
  end

  # Each split system's list, rendered into its top file (apsu#91).
  # sobelow_skip ["Traversal.FileModule"]
  defp subsystem_lists do
    subs =
      for path <- Path.wildcard("systems/*/*.md"),
          {:sub, ns} <- [Tree.doc_path(path)],
          do: %{ns: ns, scope: scope(File.read!(path))}

    for {system, entries} <- Enum.group_by(subs, &Tree.system_of(&1.ns)) |> Enum.sort() do
      top = Tree.doc_file(system)

      unless File.regular?(top),
        do: Mix.raise("#{top}: no such file, and systems/#{system}/ has subsystem files")

      text = File.read!(top)

      case Subsystems.render_into(text, entries) do
        {:ok, ^text} ->
          :ok

        {:ok, rendered} ->
          File.write!(top, rendered)
          Mix.shell().info("#{top}: its subsystem list rendered (#{length(entries)} subsystems)")

        {:missing, why} ->
          Mix.raise("#{top}: #{why}")
      end
    end
  end

  defp scope(text) do
    case Tree.front(text, "scope") do
      {:ok, scope, _line} when scope != "" -> scope
      _none -> "(no scope)"
    end
  end

  defp to_spec do
    rows = ok!(Features.from_yaml(File.read!(@yaml)), @yaml)
    spec = ok!(Features.render_into(File.read!(@spec_path), rows), @spec_path)
    File.write!(@spec_path, spec)

    Mix.shell().info(
      "#{@spec_path}: the feature table rendered from #{@yaml} (#{length(rows)} rows)"
    )
  end

  defp from_spec do
    {:ok, table, start} = ok!(Features.table_in(File.read!(@spec_path)), @spec_path, :keep)

    rows =
      case Features.from_table(table) do
        {:ok, rows} -> rows
        {:error, line, why} -> Mix.raise("#{@spec_path}:#{start + line - 1}: #{why}")
      end

    File.write!(@yaml, Features.to_yaml(rows))
    Mix.shell().info("#{@yaml}: #{length(rows)} rows converted from #{@spec_path}")
  end

  defp ok!(result, path, keep \\ :value)
  defp ok!({:ok, _table, _start} = result, _path, :keep), do: result
  defp ok!({:ok, value}, _path, :value), do: value
  defp ok!({:error, line, why}, path, _keep), do: Mix.raise("#{path}:#{line}: #{why}")
  defp ok!({:missing, why}, path, _keep), do: Mix.raise("#{path}: #{why}")
end
