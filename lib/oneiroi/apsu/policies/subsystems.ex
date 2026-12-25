defmodule Oneiroi.Apsu.Policies.Subsystems do
  @moduledoc """
  The `subsystems` check (apsu#95): every nested boundary under a
  system's directory of code is a subsystem, its module adopting
  `Oneiroi.Subsystem`.

  A boundary inside a system that is no subsystem has no facade the
  system can find (apsu#93): its calls are untimed and unattributed, and
  it declares nothing to the system's registries. The struct namespaces
  (`Events`, `Commands`, `Store`, `Error`) are no exception: they
  adopt it too.

  Read off each file under `lib/oneiroi/<system>/`: a module two levels
  below `Oneiroi` or deeper whose own body has `use Boundary` and no
  `use Oneiroi.Subsystem` is reported at its `use Boundary` line. A
  boundary that is deliberately not one (a top-level leaf another system
  shares) says why with `# oneiroi:allow not_a_subsystem <reason>` on
  that line or the line above; a tag with no reason, or one that excuses
  nothing, is reported.
  """

  @behaviour Oneiroi.Audit.Check

  alias Oneiroi.Audit.Source

  @tag "not_a_subsystem"

  @doc "The bare name a `oneiroi:allow` comment gives this check."
  @spec tag() :: String.t()
  def tag, do: @tag

  @impl Oneiroi.Audit.Check
  def run(scope) do
    found = Source.scan(scope, @tag, &findings/1)

    unreasoned =
      scope
      |> Path.wildcard()
      |> Enum.sort()
      |> Enum.flat_map(fn path ->
        case Source.read(path) do
          {:ok, source} -> unreasoned(source)
          {:error, _problem} -> []
        end
      end)

    found ++ unreasoned
  end

  @doc false
  # Every nested boundary of the file that adopts no `Oneiroi.Subsystem`.
  @spec findings(Source.t()) :: [Source.finding()]
  def findings(source) do
    Source.collect(source.ast, fn
      {:defmodule, _meta,
       [{:__aliases__, _a, [:Oneiroi, _system, _part | _] = parts}, [do: body]]} ->
        nested(parts, body)

      _node ->
        []
    end)
  end

  defp nested(parts, body) do
    uses = body |> List.wrap() |> block() |> Enum.filter(&match?({:use, _meta, _args}, &1))

    case Enum.find(uses, &(used(&1) == [:Boundary])) do
      nil ->
        []

      boundary ->
        if Enum.any?(uses, &(used(&1) == [:Oneiroi, :Subsystem])),
          do: [],
          else: [
            {Source.line(boundary),
             "subsystems: #{Enum.map_join(parts, ".", &Atom.to_string/1)} is a boundary inside its system " <>
               "and no subsystem; adopt use Oneiroi.Subsystem, or say why with " <>
               "# oneiroi:allow #{@tag} <reason> (apsu#95)"}
          ]
    end
  end

  defp used({:use, _meta, [{:__aliases__, _a, parts} | _opts]}), do: parts
  defp used(_use), do: nil

  defp block([{:__block__, _meta, nodes}]), do: nodes
  defp block(nodes), do: nodes

  defp unreasoned(source) do
    for %{line: line, text: text} <- source.comments,
        [_all, reason] <- [Regex.run(~r/oneiroi:allow #{@tag}(.*)$/, text) || [nil, nil]],
        is_binary(reason),
        String.trim(reason, " —-:") == "" do
      "#{source.path}:#{line}: subsystems: oneiroi:allow #{@tag} gives no reason; say why this boundary is no subsystem"
    end
  end
end
