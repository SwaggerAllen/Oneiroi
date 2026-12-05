defmodule Mix.Tasks.Oneiroi.Decision do
  @shortdoc "Reads a decision of the system docs with its neighbours"
  @moduledoc """
  `mix oneiroi.decision <system>`: the doc's index, every decision id
  with its title, one a line, a retired or superseded one marked.

  `mix oneiroi.decision <system>#<n> ... [--chain]`: for each ref, the
  decision's full text, its reason from the `.reasons.md` sibling, what
  it changes, what changes it, the decisions that cite it and every
  `file:line` under `lib/`, `test/`, `client/src/`, `sdk/` and `config/`
  that cites it. With `--chain`, the decision and everything that
  changes it, followed forward to the tips, each link's text oldest
  first (apsu#56; the reading is `Oneiroi.Apsu.Docs.Graph`'s).

  For a session planning from the docs: one decision and what touches
  it, without loading a whole doc. Plain text, no colour. An unknown
  system or id is a one-line error and exit 1.

  Reads the files under the working directory; touches no database and
  starts nothing.
  """
  use Mix.Task
  use Boundary, classify_to: Oneiroi.Application

  alias Oneiroi.Apsu.Docs.Graph

  @usage "usage: mix oneiroi.decision <system> | <system>#<n> ... [--chain]"

  @impl Mix.Task
  def run(args) do
    case OptionParser.parse(args, strict: [chain: :boolean]) do
      {opts, [_first | _rest] = refs, []} -> print(refs, opts[:chain] == true)
      _other -> Mix.raise(@usage)
    end
  end

  defp print(refs, chain) do
    root = File.cwd!()

    case Graph.report(Graph.load(root), refs, root: root, chain: chain) do
      {:ok, text} -> Mix.shell().info(text)
      {:unknown, why} -> Mix.raise(why)
    end
  end
end
