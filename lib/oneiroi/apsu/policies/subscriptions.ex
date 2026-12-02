defmodule Oneiroi.Apsu.Policies.Subscriptions do
  @moduledoc """
  The `subscriptions` check (conventions §16, apsu#39): a subscription new
  to the log never replays it strongly. On 2026-12-02 three subscriptions
  added by #169 (`janus_workspace_roster`, the `gaia_workspace`
  projection, `sima_qian_workspace_readers`) were strong and read the log
  from its first event; until they caught up, about eight minutes and
  growing with the log, every strong dispatch on the platform timed out,
  sign-in included.

  Read at AST grade off `lib/`: every `use` of `Oneiroi.Projection`,
  `Oneiroi.Handler`, `Commanded.Event.Handler`,
  `Commanded.Projections.Ecto` or `Commanded.ProcessManagers.ProcessManager`
  is a subscription, named by its literal `name:`. It is reported when
  all three hold:

    * it is strong: `consistency: :strong`, or `Oneiroi.Projection`'s
      default, which is strong;
    * it starts from the origin: `start_from: :origin`, or the library's
      default, which is the origin;
    * its name is new: not in `priv/subscriptions.lock`, the names that
      have caught up in production.

  The lock is read beside the scope (`<root>/lib/**/*.ex` reads
  `<root>/priv/subscriptions.lock`, never the working directory, for the
  reason `Oneiroi.Apsu.Policies.Gates` gives), one name a line with its
  note after a `#`. An entry with no note, a name twice and a name no
  subscription has are reported too: the lock is a claim about the tree,
  and a renamed subscription is a new one.

  A `use` whose name, consistency or start is not a literal cannot be
  read and is reported, so it cannot pass by being clever; the two
  kernel macros that forward their caller's options carry the escape,
  `# oneiroi:allow subscriptions`, which covers any finding and is
  reported when it covers nothing.
  """

  @behaviour Oneiroi.Audit.Check

  alias Oneiroi.Audit.Source

  @lock "priv/subscriptions.lock"
  @tag "subscriptions"

  # What each `use` defaults to when it does not say. Commanded's handler,
  # process manager and Ecto projection are eventual; `Oneiroi.Projection`
  # is strong. Every one starts from the origin.
  @kinds %{
    Oneiroi.Projection => :strong,
    Oneiroi.Handler => :eventual,
    Commanded.Event.Handler => :eventual,
    Commanded.Projections.Ecto => :eventual,
    Commanded.ProcessManagers.ProcessManager => :eventual
  }

  @impl Oneiroi.Audit.Check
  def run(scope) do
    lock_path = lock_path(scope)

    case lock(lock_path) do
      {:ok, caught_up, lock_problems} ->
        files = scope |> Path.wildcard() |> Enum.sort()
        named = files |> Enum.flat_map(&names/1) |> MapSet.new()

        stale =
          for {name, line} <- caught_up, not MapSet.member?(named, name) do
            "#{lock_path}:#{line}: subscriptions: #{name} is locked but no subscription in lib/ " <>
              "has the name (remove it; a renamed subscription is a new one)"
          end

        listed = Map.new(caught_up)

        Source.scan(scope, @tag, fn source ->
          source.ast
          |> Source.collect(&subscription/1)
          |> Enum.flat_map(&violation(&1, listed))
        end) ++ lock_problems ++ stale

      {:error, problem} ->
        [problem]
    end
  end

  defp lock_path(scope) do
    case String.split(scope, "lib/", parts: 2) do
      [root, _glob] -> Path.join(root, @lock)
      [_no_lib] -> @lock
    end
  end

  ## The lock

  # Sobelow reads `File.read(path)` as a traversal; `path` is the lock
  # beside the registered scope, never a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp lock(path) do
    case File.read(path) do
      {:ok, text} ->
        {entries, problems} =
          text
          |> String.split("\n")
          |> Enum.with_index(1)
          |> Enum.reduce({[], []}, &entry(path, &1, &2))

        {entries, problems} = Enum.reverse(entries) |> twice(path, Enum.reverse(problems))
        {:ok, entries, problems}

      {:error, reason} ->
        {:error,
         "#{path}: subscriptions: cannot be read (#{:file.format_error(reason)}); " <>
           "it lists the subscriptions caught up in production"}
    end
  end

  defp entry(path, {raw, line}, {entries, problems}) do
    text = String.trim(raw)

    if text == "" or String.starts_with?(text, "#") do
      {entries, problems}
    else
      {name, note} = split(text)
      entries = [{name, line} | entries]
      if note == "", do: {entries, [unnoted(path, line) | problems]}, else: {entries, problems}
    end
  end

  defp split(text) do
    case String.split(text, "#", parts: 2) do
      [name, note] -> {String.trim(name), String.trim(note)}
      [name] -> {String.trim(name), ""}
    end
  end

  defp unnoted(path, line),
    do:
      "#{path}:#{line}: subscriptions: an entry carries its note after a # " <>
        "(why it is caught up: added deliberately, never by habit)"

  defp twice(entries, path, problems) do
    {_seen, doubled} =
      Enum.reduce(entries, {MapSet.new(), []}, fn {name, line}, {seen, doubled} ->
        if MapSet.member?(seen, name),
          do: {seen, ["#{path}:#{line}: subscriptions: #{name} is locked twice" | doubled]},
          else: {MapSet.put(seen, name), doubled}
      end)

    {entries, problems ++ Enum.reverse(doubled)}
  end

  ## The subscriptions

  defp names(path) do
    case Source.read(path) do
      {:ok, source} ->
        source.ast
        |> Source.collect(&subscription/1)
        |> Enum.flat_map(fn
          {:ok, _line, %{name: name}} -> [name]
          _unread -> []
        end)

      {:error, _problem} ->
        []
    end
  end

  defp subscription({:use, meta, [{:__aliases__, _alias_meta, parts} | rest]}) do
    module = Module.concat(parts)

    case Map.fetch(@kinds, module) do
      {:ok, default} -> [read(Keyword.get(meta, :line, 0), module, default, rest)]
      :error -> []
    end
  end

  defp subscription(_node), do: []

  defp read(line, module, default, [opts]) when is_list(opts) do
    with true <- Keyword.keyword?(opts),
         {:ok, name} when is_binary(name) <- Keyword.fetch(opts, :name),
         consistency when consistency in [:strong, :eventual] <-
           Keyword.get(opts, :consistency, default),
         start when is_atom(start) or is_integer(start) <- Keyword.get(opts, :start_from, :origin) do
      {:ok, line, %{module: module, name: name, consistency: consistency, start_from: start}}
    else
      _unreadable -> {:unreadable, line, module}
    end
  end

  defp read(line, module, _default, _opts), do: {:unreadable, line, module}

  defp violation({:ok, line, %{name: name, consistency: :strong, start_from: :origin}}, listed) do
    if Map.has_key?(listed, name),
      do: [],
      else: [
        {line,
         "subscriptions: #{name} is strong and replays the log from its origin, and it has not " <>
           "caught up in production (not in #{@lock}): until it does, every strong dispatch " <>
           "waits on it. Seed it from the tables and start it at :current, eventual " <>
           "(conventions §16); or, once it is caught up, lock it with a note"}
      ]
  end

  defp violation({:ok, _line, _subscription}, _listed), do: []

  defp violation({:unreadable, line, module}, _listed),
    do: [
      {line,
       "subscriptions: a use of #{inspect(module)} whose name, consistency or start_from is not " <>
         "a literal, so this check cannot read whether it replays the log strongly"}
    ]
end
