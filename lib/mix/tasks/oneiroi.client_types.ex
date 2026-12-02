defmodule Mix.Tasks.Oneiroi.ClientTypes do
  @shortdoc "Generates the client's types from the server's schemas"
  @moduledoc """
  `mix oneiroi.client_types`: writes `client/src/api/generated.ts` from
  the OpenAPI document's named schemas (`OneiroiWeb.ClientTypes`,
  apsu#45). `--check` writes nothing and exits 1 when the file is not
  what the schemas render, naming the task to run.

  Compiles the project; starts nothing and touches no database.
  """
  use Mix.Task
  use Boundary, classify_to: OneiroiWeb

  alias OneiroiWeb.ClientTypes

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("compile")

    rendered = ClientTypes.render()
    path = ClientTypes.path()

    case OptionParser.parse(args, strict: [check: :boolean]) do
      {[check: true], [], []} -> check(path, rendered)
      {[], [], []} -> write(path, rendered)
      _other -> Mix.raise("usage: mix oneiroi.client_types [--check]")
    end
  end

  defp write(path, rendered) do
    File.write!(path, rendered)
    Mix.shell().info("#{path}: generated from the server's schemas")
  end

  defp check(path, rendered) do
    if File.read(path) == {:ok, rendered},
      do: Mix.shell().info("#{path}: current"),
      else:
        Mix.raise("#{path} is not what the server's schemas render: run mix oneiroi.client_types")
  end
end
