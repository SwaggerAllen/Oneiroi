defmodule Mix.Tasks.Oneiroi.ClientTypes do
  @shortdoc "Generates the client's types from the server's schemas"
  @moduledoc """
  `mix oneiroi.client_types`: writes `client/src/api/generated.ts` from
  the OpenAPI document's named schemas (`OneiroiWeb.ClientTypes`,
  apsu#45), and `client/src/api/streams.ts` from the stream names a
  change notice can carry (apsu#46). `--check` writes nothing and exits
  1 when a file is not what the server renders, naming the task to run.

  Compiles the project; starts nothing and touches no database.
  """
  use Mix.Task
  use Boundary, classify_to: OneiroiWeb

  alias OneiroiWeb.ClientTypes

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("compile")
    # The stream names are read off the application's module list.
    Application.load(:oneiroi)

    case OptionParser.parse(args, strict: [check: :boolean]) do
      {[check: true], [], []} -> Enum.each(ClientTypes.files(), fn {p, r} -> check(p, r) end)
      {[], [], []} -> Enum.each(ClientTypes.files(), fn {p, r} -> write(p, r) end)
      _other -> Mix.raise("usage: mix oneiroi.client_types [--check]")
    end
  end

  defp write(path, rendered) do
    File.write!(path, rendered)
    Mix.shell().info("#{path}: generated from the server")
  end

  defp check(path, rendered) do
    if File.read(path) == {:ok, rendered},
      do: Mix.shell().info("#{path}: current"),
      else: Mix.raise("#{path} is not what the server renders: run mix oneiroi.client_types")
  end
end
