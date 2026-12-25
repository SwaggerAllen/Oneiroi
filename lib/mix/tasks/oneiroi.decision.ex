defmodule Mix.Tasks.Oneiroi.Decision do
  @shortdoc "Reads a decision of the system docs with its neighbours"
  @moduledoc """
  `mix oneiroi.decision <system>`: the doc's index, every decision id
  with its title, one a line, a retired or superseded one marked; for a
  split system (apsu#91) its top file's, then its subsystems, each with
  its scope and its file. `mix oneiroi.decision <system>/<subsystem>`:
  that subsystem file's index, its legacy ids qualified
  (`sunna#80`) and its own (`<system>/<subsystem>#1`).

  `mix oneiroi.decision <system>#<n> ... [--chain [--text]]`, or
  `<system>/<subsystem>#<n>`: for each ref, the
  decision's full text, its reason from the `.reasons.md` sibling, what
  it changes, what changes it, the decisions that cite it and every
  `file:line` under `lib/`, `test/`, `client/src/`, `sdk/` and `config/`
  that cites it. With `--chain`, the decision and everything that
  changes it, followed forward to the tips, each link's text oldest
  first (apsu#56; the reading is `Oneiroi.Apsu.Docs.Graph`'s). A pointer
  (a decision that is only `Superseded by <sys>#<n>.` or `Retired.` with
  its cause) is marked with what it points to, and `--text` (which
  implies `--chain`) adds each pointer's old text, read from git at the
  commit before the PR its reason's `Text until PR #N.` names, or one
  line saying why there is none (apsu#77).

  `mix oneiroi.decision search <words...> [--system <name>]`: the
  decisions whose title or text holds a word starting with one of the
  words, case apart, in every file, top and subsystem alike, one
  qualified `<system>#<n> <title>` or `<system>/<subsystem>#<n> <title>` a line, the most words
  matched first and title matches above text-only ones, then by system
  and number; at most 30 lines, and a plain line when nothing matches.
  For when the number is not known (apsu#76).

  For a session planning from the docs: one decision and what touches
  it, without loading a whole doc. Plain text, no colour. An unknown
  system or id, `--system` included, is a one-line error and exit 1.

  Reads the files under the working directory, and with `--text` its git
  history; touches no database, no network, and starts nothing.
  """
  use Mix.Task
  use Boundary, classify_to: Oneiroi.Application

  alias Oneiroi.Apsu.Docs.Graph

  @usage "usage: mix oneiroi.decision <system>[/<subsystem>] | <system>[/<subsystem>]#<n> ... [--chain] [--text] | search <words...> [--system <name>]"

  @impl Mix.Task
  def run(args) do
    case OptionParser.parse(args, strict: [chain: :boolean, text: :boolean, system: :string]) do
      {opts, ["search" | [_word | _more] = words], []} ->
        search(words, opts)

      {opts, [first | _rest] = refs, []} when first != "search" ->
        if opts[:system], do: Mix.raise(@usage), else: print(refs, opts)

      _other ->
        Mix.raise(@usage)
    end
  end

  defp search(words, opts) do
    if opts[:chain] || opts[:text], do: Mix.raise(@usage)

    case Graph.search(Graph.load(File.cwd!()), words, system: opts[:system]) do
      {:ok, text} -> Mix.shell().info(text)
      {:unknown, why} -> Mix.raise(why)
    end
  end

  defp print(refs, opts) do
    root = File.cwd!()

    case Graph.report(Graph.load(root), refs,
           root: root,
           chain: opts[:chain] == true,
           text: opts[:text] == true
         ) do
      {:ok, text} -> Mix.shell().info(text)
      {:unknown, why} -> Mix.raise(why)
    end
  end
end
