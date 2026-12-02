defmodule Oneiroi.Apsu.Policies.SpecFeatures do
  @moduledoc """
  The `spec_features` check (apsu#38): `design/features.yaml` reads as
  the rows it holds, each id a feature id and none twice, and the spec's
  feature table is exactly the table those rows render, so an edit to one
  without `mix oneiroi.spec` fails the audit.

  Registered on the YAML file; the spec is read beside it, two levels up
  (`design/oneiroi-spec.md` from `design/features.yaml`'s directory), so
  a test runs it on a tree of its own. No `oneiroi:allow` escape: the
  remedy is one command.
  """

  @behaviour Oneiroi.Audit.Check

  alias Oneiroi.Apsu.Docs.Features

  @spec_name "oneiroi-spec.md"

  @impl Oneiroi.Audit.Check
  def run(scope) do
    spec_path = Path.join(Path.dirname(scope), @spec_name)

    with {:ok, yaml} <- read(scope),
         {:ok, spec} <- read(spec_path),
         {:ok, rows} <- rows(scope, yaml),
         {:ok, table, start} <- table(spec_path, spec) do
      duplicates(scope, rows) ++ compare(spec_path, start, table, rows)
    else
      {:problem, problem} -> [problem]
    end
  end

  # Sobelow reads `File.read(path)` as a traversal; `path` is the
  # registered scope or the spec beside it, never a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp read(path) do
    case File.read(path) do
      {:ok, text} ->
        {:ok, text}

      {:error, reason} ->
        {:problem, "#{path}: spec_features: cannot be read (#{:file.format_error(reason)})"}
    end
  end

  defp rows(path, yaml) do
    case Features.from_yaml(yaml) do
      {:ok, rows} -> {:ok, rows}
      {:error, line, why} -> {:problem, "#{path}:#{line}: spec_features: #{why}"}
    end
  end

  defp table(path, spec) do
    case Features.table_in(spec) do
      {:ok, table, start} -> {:ok, table, start}
      {:missing, why} -> {:problem, "#{path}: spec_features: #{why}"}
    end
  end

  defp duplicates(path, rows) do
    for {id, [_one, _two | _more]} <- rows |> Enum.group_by(& &1.id) |> Enum.sort() do
      "#{path}: spec_features: #{id} is the id of more than one row"
    end
  end

  defp compare(path, start, table, rows) do
    rendered = String.split(Features.to_table(rows), "\n")
    written = String.split(table, "\n")

    case first_difference(written, rendered) do
      nil ->
        []

      offset ->
        [
          "#{path}:#{start + offset}: spec_features: the feature table differs from design/features.yaml from here (edit the YAML, then mix oneiroi.spec)"
        ]
    end
  end

  defp first_difference(written, rendered) do
    max = max(length(written), length(rendered))

    Enum.find(0..(max - 1)//1, fn i -> Enum.at(written, i) != Enum.at(rendered, i) end)
  end
end
