defmodule Oneiroi.Sunna.Work.PluginSources do
  @moduledoc """
  What a plugin step's run reads (sunna/queue#38, #39, #40): the step's
  context its callbacks take, its declared state files, its run folder's
  pin and listing, and its guidance rendered from the closed list of
  sources. The files are the bound resident's library, reached through
  the wake port (`Oneiroi.Sunna.Wake`'s `work_files/3`), which this
  system does not read itself.

  - **Where.** Plugin-level files at `work/<plugin key>/`, per-task files
    and the run folder at `work/<plugin key>/task-<n>/`: the task's, never
    a day's, so two tasks never share one.
  - **Rendered.** Every declared variable read after setup, as the holder,
    each value inside its budget; a value from a state file, a result or
    a listing inside a block naming its citation and pin; a timing
    variable's absence in the manifest's words. A variable that cannot be
    read fails the render, naming it, before any turn. The record keeps
    the prompt file's hash and each value's pin, never the words again.
  """

  alias Oneiroi.Config
  alias Oneiroi.Nisaba
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Rules.Plugins.Manifest

  # ---- where ----

  @doc "The plugin's root in her repository (sunna/queue#39)."
  @spec root(Manifest.t()) :: String.t()
  # One root per plugin (sunna/queue#39), its enable unit's name: the
  # activities of one plugin in one task share its folder, influencer's
  # review and delivery reading the file its pass wrote.
  def root(%Manifest{plugin: unit}), do: "work/#{unit}/"

  @doc "The task's folder under the plugin's root: its per-task files and its run folder (sunna/queue#40)."
  @spec task_folder(Manifest.t(), pos_integer()) :: String.t()
  def task_folder(m, n), do: root(m) <> "task-#{n}/"

  @doc "A declared state file's path."
  def path(m, n, %{scope: :task, name: name}), do: task_folder(m, n) <> name
  def path(m, _n, %{name: name}), do: root(m) <> name

  @doc "Every declared file's path and its starting contents, for setup."
  def starting(m, n), do: for(f <- m.state_files, do: {path(m, n, f), f.initial})

  @doc "The declared files by path, each its fields and the opening's own, for the write rule."
  def declared(m, n),
    do:
      Map.new(m.state_files, fn f ->
        {path(m, n, f),
         %{fields: Map.get(f, :fields, []), opening: Map.get(f, :opening_fields, [])}}
      end)

  # ---- the port ----

  @doc "One operation on her work/ files, through the wake port."
  def files(resident_id, op, args) do
    port = Config.fetch!(:sunna, :wake)

    if Code.ensure_loaded?(port) and function_exported?(port, :work_files, 3),
      do: port.work_files(resident_id, op, args),
      else: {:unread, "no port gives her files"}
  end

  # ---- the context (Oneiroi.Sunna.Plugin) ----

  @doc """
  The step's context, as `Oneiroi.Sunna.Plugin` gives it: the task, the
  step, the run, the bound resident, her declared state files read at
  one commit and the earlier steps' results by slot.
  """
  def ctx(page, a, m, run, resident_id) do
    t = page.task

    %{
      household_id: t.household_id,
      task: %{number: t.number, title: t.title, timing: timing(t), owner: t.owner},
      act: %{
        id: a.act_id,
        plugin: Rules.plugins_ref(m),
        holder: a.assignee,
        settings: settings(a)
      },
      run: run && %{id: run.run_id, number: run.number},
      resident_id: resident_id,
      state: state(resident_id, m, t.number),
      slots: slots(page)
    }
  end

  @doc "The step's settings, frozen at its opening (sunna/queue#36); none before the field."
  def settings(a), do: Map.get(a, :settings) || %{}

  @doc "The task's timing (sunna/queue#36), or nil."
  def timing(t), do: Map.get(t, :timing)

  # The declared files, read at one commit: `%{name => %{citation, pin,
  # frontmatter, body, text}}`, a file not there left out, each under its
  # path too (a root file and a task's may share a name; the task's wins
  # the name). The files are its plugin's, every activity of it reading
  # the same task folder (sunna/queue#39): influencer's review and
  # delivery read the state file its pass declares.
  defp state(nil, _m, _n), do: %{}

  defp state(resident_id, m, n) do
    case unit_files(m) do
      [] -> %{}
      declared -> read_state(resident_id, m, n, declared)
    end
  end

  defp unit_files(m) do
    m.plugin
    |> Rules.plugins_of_unit()
    |> Enum.flat_map(& &1.state_files)
    |> Enum.concat(m.state_files)
    |> Enum.uniq_by(&{&1.scope, &1.name})
    |> Enum.sort_by(&if(&1.scope == :task, do: 1, else: 0))
  end

  defp read_state(resident_id, m, n, declared) do
    order = Enum.map(declared, &path(m, n, &1))
    named = Map.new(declared, &{path(m, n, &1), &1.name})

    with {:ok, %{commit: commit, files: files}} <-
           files(resident_id, :read, %{paths: Map.keys(named), at: nil}),
         {:ok, slug} <- files(resident_id, :slug, %{}) do
      read =
        for {path, text} <- files, into: %{} do
          {front, body} = frontmatter(text)

          {path,
           %{
             citation: citation(slug, path),
             pin: commit,
             frontmatter: front,
             body: body,
             text: text,
             path: path
           }}
        end

      for path <- order, f = read[path], reduce: read do
        acc -> Map.put(acc, named[path], f)
      end
    else
      _unread -> %{}
    end
  end

  @doc "A document of the work kind cited: `<slug>:work/<rest>`."
  def citation(slug, "work/" <> rest), do: "#{slug}:work/#{rest}"

  @doc "A folder's citation at a commit (seshat/citations#2): `<slug>:folder/<path>/@<commit>`."
  def folder_citation(slug, folder, pin),
    do: "#{slug}:folder/#{String.trim_trailing(folder, "/")}/@#{pin}"

  # The earlier steps' results by slot (sunna/queue#38): a finished step's
  # result or note, a skipped one's the note that it was skipped and why.
  defp slots(page) do
    for a <- List.flatten(page.layers),
        is_binary(a.slot),
        a.status in ["done", "skipped"],
        into: %{} do
      {a.slot,
       %{
         status: a.status,
         result: Map.get(a, :result),
         note: a.note,
         act: a.act_id
       }}
    end
  end

  @doc "A text's frontmatter (`key: value` lines between `---` fences) and its body."
  def frontmatter(text) do
    case Regex.run(~r/\A---\r?\n(.*?)\r?\n---\r?\n?(.*)\z/s, text) do
      [_whole, block, body] ->
        front =
          for line <- String.split(block, "\n"),
              [k, v] <- [String.split(line, ":", parts: 2)],
              into: %{},
              do: {String.trim(k), String.trim(v)}

        {front, body}

      nil ->
        {%{}, text}
    end
  end

  # ---- the folder (sunna/queue#40) ----

  @doc "The latest commit that touched the task's folder, or nil."
  def pin(resident_id, m, n) do
    case files(resident_id, :pin, %{folder: task_folder(m, n)}) do
      {:ok, pin} -> {:ok, pin}
      other -> other
    end
  end

  @doc """
  The task folder's listing at `pin`, each file marked `this_step` when
  this step's runs wrote it: anything but a starting file nobody changed.
  """
  def listing(resident_id, m, n, pin) do
    starting = Map.new(m.state_files, &{path(m, n, &1), &1})

    with {:ok, rows} <- files(resident_id, :listing, %{folder: task_folder(m, n), at: pin}) do
      {:ok,
       for row <- rows do
         Map.merge(Map.delete(row, :text), %{
           this_step: not platforms?(Map.get(starting, row.path), row.text)
         })
       end}
    end
  end

  # A starting file as the platform left it: its starting contents, the
  # opening's own fields aside, which the platform writes too.
  defp platforms?(nil, _text), do: false

  defp platforms?(file, text) do
    {front, body} = frontmatter(text)
    {initial, initial_body} = frontmatter(file.initial)
    opening = Map.get(file, :opening_fields, [])
    body == initial_body and Map.drop(front, opening) == Map.drop(initial, opening)
  end

  @doc "A listing in words: one line a file, its path, title and size, and whose it is."
  def listing_words([]), do: "(empty)"

  def listing_words(rows),
    do:
      Enum.map_join(rows, "\n", fn r ->
        "- #{r.path} · #{r.title} · #{r.bytes} bytes" <>
          if(r.this_step, do: " · written by this step", else: " · the platform's starting file")
      end)

  # ---- the render (sunna/queue#38) ----

  @doc """
  The guidance rendered for a run: `{:ok, text, record}`, `record` the
  prompt file's hash and each filled value's pin, or `{:unread, name, why}`
  naming the first variable that could not be read.
  """
  def render(%Manifest{guidance: guidance} = m, ctx, page, run) do
    text = Nisaba.prompt_text(guidance)

    with {:ok, values, pins} <- values(m, ctx, page, run),
         {:ok, rendered} <- fill(text, values) do
      {:ok, rendered, %{"hash" => Nisaba.prompt_hash(guidance), "pins" => pins}}
    end
  end

  defp fill(text, values) do
    case Rules.plugins_fill(text, values) do
      {:ok, rendered} -> {:ok, rendered}
      {:unfilled, name} -> {:unread, name, "the guidance names it and no value was read"}
    end
  end

  @doc "Each declared variable's value as the render fills it: `{:ok, values, pins}`, or `{:unread, name, why}`."
  def values(m, ctx, page, run) do
    Enum.reduce_while(m.variables, {:ok, %{}, %{}}, fn v, {:ok, values, pins} ->
      name = to_string(v.name)

      case value(v.source, v, m, ctx, page, run) do
        {:ok, text, pin} ->
          {:cont,
           {:ok, Map.put(values, name, bounded(text, v, pin, ctx)),
            if(pin, do: Map.put(pins, name, pin), else: pins)}}

        {:unread, why} ->
          {:halt, {:unread, name, why}}
      end
    end)
  end

  defp bounded(text, v, pin, _ctx),
    do:
      Rules.plugins_bounded(text, v.budget, fn offset ->
        "read the source again#{if pin, do: " at #{pin}", else: ""} from character #{offset}"
      end)

  defp value({:task, :number}, _v, _m, ctx, _page, _run), do: plain(ctx.task.number)
  defp value({:task, :title}, _v, _m, ctx, _page, _run), do: plain(ctx.task.title)
  defp value({:step, :act}, _v, _m, ctx, _page, _run), do: plain(ctx.act.id)
  defp value({:step, :holder}, _v, _m, ctx, _page, _run), do: plain(ctx.act.holder)
  defp value({:step, :run}, _v, _m, _ctx, _page, run), do: plain(run && run.number)

  defp value({:timing, field}, v, _m, ctx, _page, _run) do
    case field(ctx.task.timing, field) do
      nil -> plain(v.absent)
      "" -> plain(v.absent)
      at -> plain(at)
    end
  end

  defp value({:opening, field}, _v, _m, _ctx, _page, run) do
    case run && run.opened && Map.get(run.opened, to_string(field)) do
      nil -> {:unread, "the opening recorded no #{field}"}
      found -> plain(found)
    end
  end

  defp value(:turn_bound, _v, m, _ctx, _page, _run), do: plain(m.run.turn_bound)

  defp value({:setting, name}, _v, _m, ctx, _page, _run) do
    case field(ctx.act.settings, name) do
      nil -> {:unread, "the step has no setting #{name}"}
      found -> plain(found)
    end
  end

  defp value({:read, name}, _v, m, ctx, _page, _run) do
    if m.impl && Code.ensure_loaded?(m.impl) && function_exported?(m.impl, :reads, 2) do
      case m.impl.reads(name, ctx) do
        {:ok, text} -> plain(text)
        {:error, why} -> {:unread, to_string(why)}
      end
    else
      {:unread, "the plugin gives no read #{name}"}
    end
  end

  defp value({:slot, name}, _v, _m, ctx, _page, _run) do
    case Map.get(ctx.slots, name) do
      nil ->
        {:unread, "no step fills slot #{name} yet"}

      %{status: "skipped"} = s ->
        plain("The step #{s.act} was skipped: #{s.note || "no reason given"}. Its folder: none.")

      %{result: result} = s when is_binary(result) ->
        slot_result(result, s, ctx)

      s ->
        plain(s.note || "finished with no result")
    end
  end

  defp value({:state, file}, _v, _m, ctx, _page, _run) do
    case Map.get(ctx.state, file) do
      nil -> {:unread, "#{file} could not be read"}
      f -> {:ok, Rules.plugins_block(f.text, f.citation, f.pin), f.pin}
    end
  end

  defp value({:state, file, field}, _v, _m, ctx, _page, _run) do
    case Map.get(ctx.state, file) do
      nil ->
        {:unread, "#{file} could not be read"}

      f ->
        {:ok,
         Rules.plugins_block(
           Map.get(f.frontmatter, field, ""),
           f.citation <> "#" <> field,
           f.pin
         ), f.pin}
    end
  end

  defp value(:listing, _v, m, ctx, _page, _run) do
    with id when is_binary(id) <- ctx.resident_id,
         {:ok, pin} when is_binary(pin) <- pin(id, m, ctx.task.number),
         {:ok, rows} <- listing(id, m, ctx.task.number, pin),
         {:ok, slug} <- files(id, :slug, %{}) do
      {:ok,
       Rules.plugins_block(
         listing_words(rows),
         folder_citation(slug, task_folder(m, ctx.task.number), pin)
         |> String.replace_suffix("/@#{pin}", "/"),
         pin
       ), pin}
    else
      _unread -> {:unread, "the run folder could not be read"}
    end
  end

  # A folder's citation is given as its listing at its pin (sunna/queue#40),
  # never its files' words; any other result as its citation.
  defp slot_result(result, s, ctx) do
    with [_, _slug, folder, pin] <- Regex.run(~r/\A([^:]+):folder\/(.+)\/@([0-9a-f]+)\z/, result),
         id when is_binary(id) <- ctx.resident_id,
         {:ok, rows} <- files(id, :listing, %{folder: folder <> "/", at: pin}) do
      words = Enum.map_join(rows, "\n", &"- #{&1.path} · #{&1.title} · #{&1.bytes} bytes")
      {:ok, Rules.plugins_block(words <> note_line(s.note), result, nil), pin}
    else
      _other -> {:ok, Rules.plugins_block(result <> note_line(s.note), result, nil), nil}
    end
  end

  defp note_line(nil), do: ""
  defp note_line(note), do: "\n" <> note

  defp plain(nil), do: {:unread, "no value"}
  defp plain(value), do: {:ok, to_string(value), nil}

  defp field(nil, _key), do: nil

  defp field(map, key) when is_atom(key),
    do: Map.get(map, key) || Map.get(map, Atom.to_string(key))

  defp field(map, key), do: Map.get(map, key)
end
