defmodule Mix.Tasks.Oneiroi.ToolFamilyGate do
  @shortdoc "Prints the tool-family gate plan or scores previously collected evidence"
  @moduledoc """
  Prints the registered plan or compares two locally collected JSON artifacts:

      mix oneiroi.tool_family_gate plan
      MIX_ENV=test mix oneiroi.tool_family_gate compare FLAT.json FAMILY.json

  Neither command starts the application or calls a provider. Fixture
  executors register and collect one artifact at a time through
  `Oneiroi.Brain.ToolFamilyGate.record/3`. Capture flat evidence from the
  pre-cutover fixture build before collecting the family artifact.
  """
  use Mix.Task
  use Boundary, classify_to: Oneiroi.Application

  alias Oneiroi.Brain.ToolFamilyGate

  @impl Mix.Task
  def run(["plan"]) do
    Mix.Task.run("compile")
    print(ToolFamilyGate.plan())
  end

  def run(["compare", flat_path, family_path]) do
    Mix.Task.run("compile")
    Oneiroi.Boot.load!()

    with {:ok, flat} <- read_report(flat_path),
         {:ok, family} <- read_report(family_path),
         {:ok, result} <- ToolFamilyGate.compare(flat, family) do
      print(result)
      if not result.passed, do: exit({:shutdown, 1})
    else
      {:error, reason} -> Mix.raise(reason)
    end
  end

  def run(_),
    do: Mix.raise("usage: mix oneiroi.tool_family_gate plan | compare FLAT.json FAMILY.json")

  defp read_report(path) do
    case File.read(path) do
      {:ok, data} ->
        case JSON.decode(data) do
          {:ok, report} -> {:ok, report}
          {:error, _} -> {:error, "invalid JSON artifact at #{path}"}
        end

      {:error, reason} ->
        {:error, "cannot read #{path}: #{:file.format_error(reason)}"}
    end
  end

  defp print(value), do: Mix.shell().info(JSON.encode!(value))
end
