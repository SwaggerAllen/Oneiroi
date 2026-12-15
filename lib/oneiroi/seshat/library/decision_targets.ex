defmodule Oneiroi.Seshat.DecisionTargets do
  @moduledoc """
  A platform decision as a target of the code scope (seshat#169):
  `github/<owner>/<repo>:decision/<document path without .md>/<n>`, or
  its short form `<name>#<n>` (apsu#70), which is an occurrence of the
  same target.

  - **Its identity** is the repository, the document and the number,
    never a line or a heading.
  - **Unpinned**, following reads the decision's current text on the
    default branch, its reason from the `.reasons.md` sibling and its
    chain (what it changes, what changes it), as apsu#56's reader
    (`Oneiroi.Apsu.Docs.Graph`) reads them: that reader's logic is
    shared, never copied.
  - **Pinned**, a pin is a commit: the follow opens the current text
    and, when the decision or its reason changed after the pin, says it
    was cited at the pin and amended since; the explicit pinned read
    gives the text at that commit.
  - **Superseded or retired**, the follow says so and names the
    replacement as its own citation, never following to it.
  - **Proposed and not built**, the mark is shown, so a proposal never
    reads as built.
  - **A number not on the default branch** is "no such decision on the
    default branch".
  - **Who may follow** is the code scope's rule (seshat#147): the
    repository the pull requests' port serves, read through it; nothing
    is fetched beyond the document and its reasons, and nothing runs.
  """

  alias Oneiroi.Apsu.Docs.Graph
  alias Oneiroi.Config
  alias Oneiroi.Ref
  alias Oneiroi.Seshat.Followed

  @doc "Follows a decision citation for a reader (`account` the reader's, for the port)."
  def follow(c, account, opts) do
    port = Config.fetch!(:seshat, :code)

    with "github/" <> repo <- c.slug || :unreachable,
         true <- port.code_repo?(repo) || :unreachable,
         {:ok, dir, name, n} <- parts(c.ref) do
      path = "#{dir}/#{name}.md"
      reasons = "#{dir}/#{name}.reasons.md"

      case port.code_file(account, repo, path, nil) do
        {:ok, text} ->
          graph = graph(name, text, read(port, account, repo, reasons, nil))
          decided(graph, {name, n}, c, port, account, repo, {path, reasons}, opts)

        :absent ->
          Followed.reason(:no_such_decision)

        _unread ->
          Followed.reason(:unreachable_repository)
      end
    else
      _unreachable -> Followed.reason(:unreachable_repository)
    end
  end

  defp parts(ref) do
    case Regex.run(~r{\A(.+)/([^/]+)/([1-9][0-9]*)\z}, ref) do
      [_all, dir, name, n] -> {:ok, dir, name, String.to_integer(n)}
      nil -> :unreachable
    end
  end

  defp read(port, account, repo, path, at) do
    case port.code_file(account, repo, path, at) do
      {:ok, text} -> text
      _none -> nil
    end
  end

  # One document read, every other decision document named (empty), so a
  # marker naming another system's decision (`Retired by sunna#94`) is
  # still an edge, and its status and replacement are read (seshat#169).
  defp graph(name, text, reasons) do
    named = for {_dir, doc} <- Ref.decision_documents(), into: %{}, do: {doc, ""}
    Graph.build(Map.put(named, name, text), if(reasons, do: %{name => reasons}, else: %{}))
  end

  defp decided(graph, {name, n} = ref, c, port, account, repo, files, opts) do
    case Graph.fetch(graph, ref) do
      {:ok, d} ->
        reason = Graph.reason(graph, ref)

        notices =
          Followed.anchor_notices(c) ++
            status(graph, ref) ++
            proposed(d) ++ pinned(c, port, account, repo, files, ref, {d, reason})

        content =
          if pinned_read?(c, opts),
            do: at_pin(port, account, repo, files, ref, c.pin),
            else: render(graph, d, reason)

        Followed.ok(
          "#{name}##{n} #{d.title} (#{repo})",
          Followed.opens(c.slug, "decision", elem(files, 0), number: n, commit: c[:pin]),
          notices,
          content
        )

      {:unknown, _why} ->
        Followed.reason(:no_such_decision)
    end
  end

  # Superseded or retired: said, and the replacement named as its own
  # citation, never followed to.
  defp status(graph, ref) do
    by =
      for {from, kind} <- Graph.changed_by(graph, ref),
          kind in ["retires", "supersedes", "replaces"],
          do: {cite(from), kind}

    case {Graph.status(graph, ref), by} do
      {nil, _} -> []
      {:retired, by} -> [Followed.notice(:decision_retired, by: names(by))]
      {:superseded, by} -> [Followed.notice(:decision_superseded, by: names(by))]
    end
  end

  defp names([]), do: "a later decision"
  defp names(by), do: by |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.join(", ")

  # A transfer's mark (sunna#153): a decision proposed and not built.
  defp proposed(%{text: text}) do
    first = text |> String.split("\n", parts: 2) |> hd()

    if Regex.match?(~r/proposed[^)]*not built/i, first),
      do: [Followed.notice(:decision_proposed)],
      else: []
  end

  defp pinned(%{pin: pin}, port, account, repo, {path, reasons}, {name, _n} = ref, {d, reason})
       when is_binary(pin) do
    case read(port, account, repo, path, pin) do
      nil ->
        [Followed.notice(:no_such_revision, path: path, pin: pin)]

      then_text ->
        then = graph(name, then_text, read(port, account, repo, reasons, pin))

        same? =
          match?({:ok, %{text: text}} when text == d.text, Graph.fetch(then, ref)) and
            Graph.reason(then, ref) == reason

        if same?, do: [], else: [Followed.notice(:decision_changed_since, pin: pin)]
    end
  end

  defp pinned(_c, _port, _account, _repo, _files, _ref, _now), do: []

  defp pinned_read?(%{pin: pin}, opts), do: is_binary(pin) and Keyword.get(opts, :pinned, false)
  defp pinned_read?(_c, _opts), do: false

  defp at_pin(port, account, repo, {path, reasons}, {name, _n} = ref, pin) do
    case read(port, account, repo, path, pin) do
      nil ->
        nil

      text ->
        then = graph(name, text, read(port, account, repo, reasons, pin))

        case Graph.fetch(then, ref) do
          {:ok, d} -> render(then, d, Graph.reason(then, ref))
          _absent -> nil
        end
    end
  end

  defp render(graph, d, reason) do
    changes = for {to, kind} <- Graph.changes(graph, d.ref), do: "#{kind} #{cite(to)}"

    changed_by =
      for {from, kind} <- Graph.changed_by(graph, d.ref), do: "#{cite(from)} #{kind} it"

    [
      String.trim(d.text),
      reason && "Reason:\n" <> elem(reason, 1),
      changes != [] && "What it changes: " <> Enum.join(changes, "; "),
      changed_by != [] && "What changes it: " <> Enum.join(changed_by, "; ")
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n\n")
  end

  defp cite({name, n}), do: "#{name}##{n}"
end
