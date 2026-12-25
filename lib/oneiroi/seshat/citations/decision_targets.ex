defmodule Oneiroi.Seshat.Citations.DecisionTargets do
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
  - **A split system** (apsu#91): a system decision is read from its top
    file and every subsystem file its rendered list names, so a legacy
    `sunna#80` moved into `systems/sunna/queue.md` resolves there, and a
    subsystem's `sunna/queue#<n>` from its own file.
  - **Who may follow** is the code scope's rule (seshat#147): the
    repository the pull requests' port serves, read through it; nothing
    is fetched beyond the document and its reasons, and nothing runs.
  """

  alias Oneiroi.Apsu.Docs.Graph
  alias Oneiroi.Apsu.Docs.Subsystems
  alias Oneiroi.Config
  alias Oneiroi.Ref
  alias Oneiroi.Seshat.Citations.Followed

  @doc "Follows a decision citation for a reader (`account` the reader's, for the port)."
  def follow(c, account, opts) do
    port = Config.fetch!(:seshat, :code)

    with "github/" <> repo <- c.slug || :unreachable,
         true <- port.code_repo?(repo) || :unreachable,
         {:ok, dir, name, n} <- parts(c.ref) do
      at = {port, account, repo}

      case docs(at, dir, name, nil) do
        {:ok, docs, reasons} ->
          graph = graph(docs, reasons)
          decided(graph, {name, n}, c, at, {dir, name}, opts)

        :absent ->
          Followed.reason(:no_such_decision)

        _unread ->
          Followed.reason(:unreachable_repository)
      end
    else
      _unreachable -> Followed.reason(:unreachable_repository)
    end
  end

  # `systems/sunna/80` is `{"systems", "sunna", 80}`; a subsystem's
  # `systems/sunna/queue/3` is `{"systems", "sunna/queue", 3}` (apsu#91).
  defp parts(ref) do
    case Regex.run(~r{\A(systems|screens)/(.+)/([1-9][0-9]*)\z}, ref) do
      [_all, "systems", name, n] -> {:ok, "systems", name, String.to_integer(n)}
      [_all, "screens", name, n] when name != "" -> screen(name, n)
      nil -> other(ref)
    end
  end

  defp screen(name, n) do
    if String.contains?(name, "/"),
      do: :unreachable,
      else: {:ok, "screens", name, String.to_integer(n)}
  end

  defp other(ref) do
    case Regex.run(~r{\A(.+)/([^/]+)/([1-9][0-9]*)\z}, ref) do
      [_all, dir, name, n] -> {:ok, dir, name, String.to_integer(n)}
      nil -> :unreachable
    end
  end

  # The documents a decision may be in, at `at` (a commit, or nil for the
  # default branch), each by its namespace, with their reasons: one
  # document, or for a system its top file and the subsystem files its
  # rendered list names, and a subsystem's own file (apsu#91).
  defp docs({port, account, repo}, "systems", name, at) do
    system = name |> String.split("/", parts: 2) |> hd()
    top = port.code_file(account, repo, "systems/#{system}.md", at)

    listed =
      case top do
        {:ok, text} -> for path <- Subsystems.files(text), do: ns_of(path)
        _none -> []
      end

    docs =
      for ns <- Enum.uniq([system | listed] ++ [name]),
          {:ok, text} <- [
            if(ns == system, do: top, else: port.code_file(account, repo, "systems/#{ns}.md", at))
          ],
          into: %{},
          do: {ns, text}

    found({port, account, repo}, {name, top}, docs, at)
  end

  defp docs({port, account, repo}, dir, name, at) do
    case port.code_file(account, repo, "#{dir}/#{name}.md", at) do
      {:ok, text} -> {:ok, %{name => text}, reasons({port, account, repo}, dir, [name], at)}
      other -> other
    end
  end

  # Found when the namespace asked for was read, or, for a system, any of
  # its files; otherwise absent, or the top file's own failure.
  defp found(source, {name, top}, docs, at) do
    cond do
      Map.has_key?(docs, name) or (docs != %{} and not String.contains?(name, "/")) ->
        {:ok, docs, reasons(source, "systems", Map.keys(docs), at)}

      match?({:ok, _text}, top) or top == :absent ->
        :absent

      true ->
        top
    end
  end

  defp ns_of(path),
    do: path |> String.replace_prefix("systems/", "") |> String.replace_suffix(".md", "")

  defp reasons({port, account, repo}, dir, names, at) do
    for ns <- names,
        text when is_binary(text) <- [read(port, account, repo, "#{dir}/#{ns}.reasons.md", at)],
        into: %{},
        do: {ns, text}
  end

  defp read(port, account, repo, path, at) do
    case port.code_file(account, repo, path, at) do
      {:ok, text} -> text
      _none -> nil
    end
  end

  # The documents read, every other decision document named (empty), so a
  # marker naming another system's decision (`Retired by sunna#94`) is
  # still an edge, and its status and replacement are read (seshat#169).
  defp graph(docs, reasons) do
    named = for {_dir, doc} <- Ref.decision_documents(), into: %{}, do: {doc, ""}
    Graph.build(Map.merge(named, docs), reasons)
  end

  defp decided(graph, {name, n} = ref, c, {_port, _account, repo} = at, where, opts) do
    case Graph.fetch(graph, ref) do
      {:ok, d} ->
        reason = Graph.reason(graph, ref)

        notices =
          Followed.anchor_notices(c) ++
            status(graph, ref) ++
            proposed(d) ++ pinned(c, at, where, ref, {d, reason})

        content =
          if pinned_read?(c, opts),
            do: at_pin(at, where, ref, c.pin),
            else: render(graph, d, reason)

        Followed.ok(
          "#{name}##{n} #{d.title} (#{repo})",
          Followed.opens(c.slug, "decision", opened(where, d), number: n, commit: c[:pin]),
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

  # The file a decision opens at: the one it is in (a system decision's
  # path names its file, the top one or a subsystem's), else its
  # document's.
  defp opened({"systems", _name}, d), do: d.path
  defp opened({dir, name}, _d), do: "#{dir}/#{name}.md"

  defp pinned(%{pin: pin}, at, {dir, name} = where, ref, {d, reason}) when is_binary(pin) do
    case docs(at, dir, name, pin) do
      {:ok, docs, reasons} ->
        then = graph(docs, reasons)

        same? =
          match?({:ok, %{text: text}} when text == d.text, Graph.fetch(then, ref)) and
            Graph.reason(then, ref) == reason

        if same?, do: [], else: [Followed.notice(:decision_changed_since, pin: pin)]

      _none ->
        [Followed.notice(:no_such_revision, path: opened(where, d), pin: pin)]
    end
  end

  defp pinned(_c, _at, _where, _ref, _now), do: []

  defp pinned_read?(%{pin: pin}, opts), do: is_binary(pin) and Keyword.get(opts, :pinned, false)
  defp pinned_read?(_c, _opts), do: false

  defp at_pin(at, {dir, name}, ref, pin) do
    case docs(at, dir, name, pin) do
      {:ok, docs, reasons} ->
        then = graph(docs, reasons)

        case Graph.fetch(then, ref) do
          {:ok, d} -> render(then, d, Graph.reason(then, ref))
          _absent -> nil
        end

      _none ->
        nil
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
