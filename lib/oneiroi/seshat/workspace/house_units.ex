defmodule Oneiroi.Seshat.Workspace.HouseUnits do
  @moduledoc """
  A house's units (seshat/household#5): what its shelf documents, its
  house threads' trunks and their replies are as units, each at its
  revision with its classification's state, domains and labels, built
  from the files alone. `Household.Units` builds them from a view of the
  house; `Projectors.HouseModel` folds them into `Store.HouseUnit` rows
  from the read model's rows, in the transaction that wrote those, so the
  two are one derivation. The reads here are a turn's: the units its
  evidence names, never the house whole.
  """
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Config
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Store.HouseCommit
  alias Oneiroi.Seshat.Store.HouseFile
  alias Oneiroi.Seshat.Store.HousePost
  alias Oneiroi.Seshat.Store.HouseThread
  alias Oneiroi.Seshat.Store.HouseUnit
  alias Oneiroi.Seshat.Words

  @acts "CLASSIFICATIONS.json"
  @trunk "trunk.md"
  @key "classification"
  @space "household"
  # The read model's rows that are no shelf document.
  @not_documents ~w(house descriptor reacts)

  @typedoc "A shelf document as the units read it."
  @type doc :: %{
          path: String.t(),
          kind: String.t(),
          title: String.t(),
          meta: map(),
          words: String.t(),
          revision: String.t() | nil
        }

  @typedoc "A house thread as the units read it: its trunk and its replies, each `%{meta, body, revision}`."
  @type thread :: %{path: String.t(), trunk: map(), replies: [map()]}

  # ---- the derivation ----

  @doc """
  The units of the house `house` from its shelf documents and its house
  threads, in unit order; no citation, which is its name's (`cite/2`).
  Each unit's classification is its own file's front matter
  (seshat/household#24); `acts`, a house's `CLASSIFICATIONS.json` not yet
  migrated, stands in for a unit whose file carries none, its latest act
  for that unit.
  """
  @spec units(String.t(), [map()], [doc()], [thread()]) :: [map()]
  def units(house, acts, docs, threads) do
    history = acts |> Enum.filter(&(&1["house"] == house)) |> Enum.group_by(& &1["unit"])
    at = {house, history}

    docs =
      for d <- docs,
          do:
            build(
              at,
              {d.path, d.path},
              "doc/" <> d.path,
              d.kind,
              d.title,
              d.meta,
              d.words,
              d.revision
            )

    posts =
      Enum.flat_map(threads, fn t ->
        ref = String.replace_prefix(t.path, "threads/", "thread/")
        title = t.trunk.meta["title"]

        trunk =
          build(
            at,
            {t.path, t.trunk.path},
            ref,
            "thread",
            title,
            t.trunk.meta,
            t.trunk.body,
            t.trunk.revision
          )

        replies =
          for r <- t.replies, r.meta["draft"] != "changed" do
            unit = ref <> "/" <> to_string(r.meta["reply"])
            row = build(at, {t.path, r.path}, unit, "reply", title, r.meta, r.body, r.revision)
            inherit(%{row | document: trunk.document}, trunk)
          end

        [trunk | replies]
      end)

    Enum.sort_by(docs ++ posts, & &1.unit)
  end

  defp build({house, history}, {path, file}, unit, kind, title, m, text, rev) do
    last = current(m, List.last(Map.get(history, unit, [])))
    state = classification(last, rev, kind, path, m)
    domains = if last, do: last["domains"], else: []

    %{
      unit: unit,
      house: house,
      path: path,
      file: file,
      kind: kind,
      title: title,
      text: text,
      revision: rev,
      author: m["edited_by"] || m["by"],
      author_id: m["edited_by_id"] || m["by_id"],
      owner: m["owner_id"] || m["by_id"],
      at: m["edited_at"] || m["promoted_at"] || m["at"] || m["posted_at"],
      turn: m["written_in"],
      document: m["doc"],
      draft: m["doc_commit"],
      source: m["source"],
      current: is_nil(m["unpromoted_at"]),
      classification: last,
      state: state,
      domains: domains,
      labels: labels(house, domains, state),
      projection: 1
    }
  end

  defp classification(last, rev, kind, path, m) do
    cond do
      is_nil(rev) or not provenance?(kind, path, m) -> "unresolved"
      last == nil -> "unclassified"
      last["state"] == "conflicting" -> "conflicting"
      last["of"] != rev -> "unclassified"
      true -> last["state"]
    end
  end

  # A unit's classification now: its file's, else its latest legacy act's.
  defp current(meta, legacy) do
    case decode(meta[@key]) do
      %{} = own -> own
      nil -> legacy && classification_of(legacy)
    end
  end

  defp decode(value) when is_binary(value) do
    case Jason.decode(value) do
      {:ok, %{} = c} -> c
      _other -> nil
    end
  end

  defp decode(_value), do: nil

  @doc """
  What a classification act leaves in its unit's front matter
  (seshat/household#24): its result, who made it, when, why, and the
  revision it was about (`of`), so a later act can restrict an earlier
  one without moving its source pin.
  """
  @spec classification_of(map()) :: map()
  def classification_of(act) do
    %{
      "state" => act["state"],
      "domains" => act["domains"],
      "requested" => act["requested"],
      "action" => act["action"],
      "of" => act["revision"],
      "by" => act["actor"],
      "turn" => act["turn"],
      "reason" => act["reason"],
      "at" => act["at"]
    }
    |> Map.reject(fn {_k, v} -> is_nil(v) end)
  end

  @doc "The front-matter key a unit's classification is kept under."
  def key, do: @key

  defp provenance?("shared", path, %{"source" => s, "mode" => "mirror"}) do
    case Regex.run(~r/\A([^:]+):(.+)@[a-f0-9]{7,40}\z/, s) do
      [_, slug, file] -> path == "shared/#{slug}/#{file}"
      _ -> false
    end
  end

  defp provenance?(kind, _, _), do: kind != "shared"

  @doc "A reply's state and domains under its trunk's: a conflict either side, else the trunk's classification first."
  def inherit(row, parent) do
    state =
      cond do
        "conflicting" in [row.state, parent.state] -> "conflicting"
        parent.state != "classified" -> "unclassified"
        true -> row.state
      end

    domains = Enum.uniq(parent.domains ++ row.domains)
    %{row | domains: domains, state: state, labels: labels(row.house, domains, state)}
  end

  defp labels(id, domains, "classified"),
    do: for(d <- domains, do: %{"person" => "house/" <> id, "domain" => d})

  defp labels(_, _, _), do: []

  @doc """
  `row` with its citation under the house's name `slug`, nil while
  the house has none or the unit no revision, and the ledger's reference
  that rechecks it by house id, unit and exact revision either way.
  """
  def cite(row, slug) do
    citation = citation(slug, row.unit, row.revision)

    Map.merge(row, %{
      citation: citation,
      ledger_ref: citation || "house//#{row.house}/#{row.unit}@#{row.revision}"
    })
  end

  defp citation(slug, unit, rev) when is_binary(slug) and is_binary(rev),
    do: "house/#{slug}:" <> key(unit, rev)

  defp citation(_, _, _), do: nil

  defp key(unit, rev) when is_binary(rev), do: "#{unit}@#{Words.short_sha(rev)}"
  defp key(_unit, _rev), do: nil

  @doc "A unit's words as its passages are cut (seshat/household#4)."
  def chunks(row),
    do: Library.passage_splitter_chunk(row.text, Config.fetch!(:seshat, :chunk_chars))

  @doc "A unit's passages' key: its unit, revision, projection, domains, model and chunks."
  def stamp(row) do
    :crypto.hash(
      :sha256,
      :erlang.term_to_binary(
        {row.unit, row.revision, row.projection, row.domains, model(), chunks(row)}
      )
    )
    |> Base.encode16(case: :lower)
  end

  defp model, do: Config.fetch!(:kumbukumbu, :embedding_model)

  @doc "What a stored stamp was cut under: the model and the chunk bound."
  def basis, do: "#{model()}|#{Config.fetch!(:seshat, :chunk_chars)}"

  # ---- the fold ----

  @doc """
  The units of the space `key` folded again from the read model's rows
  in `repo` (seshat/household#5): every unit for `:all`, else those of
  the shelf documents and house threads `paths` touch, or every unit
  when they touch the classification acts. A succession workspace has
  none.
  """
  def refold(repo, {@space, id} = key, scope) do
    acts = acts(repo, key)
    scope = if is_list(scope) and @acts in scope, do: :all, else: scope
    {docs, threads} = affected(scope)
    rows = units(id, acts, doc_rows(repo, key, docs), thread_rows(repo, key, threads))
    basis = basis()

    gone =
      case scope do
        :all ->
          from(u in HouseUnit, where: u.space_kind == ^@space and u.space_id == ^id)

        _paths ->
          from(u in HouseUnit,
            where: u.space_kind == ^@space and u.space_id == ^id and u.path in ^(docs ++ threads)
          )
      end

    repo.delete_all(gone)
    repo.insert_all(HouseUnit, Enum.map(rows, &unit_row(&1, basis)))
    {:ok, length(rows)}
  end

  def refold(_repo, _key, _scope), do: {:ok, 0}

  defp affected(:all), do: {:all, :all}

  defp affected(paths) do
    {threads, docs} = Enum.split_with(paths, &String.starts_with?(&1, "threads/"))

    threads =
      for "threads/" <> rest <- threads, uniq: true, do: "threads/" <> hd(String.split(rest, "/"))

    {docs, threads}
  end

  defp acts(repo, {kind, id}) do
    # oneiroi:allow projector_scope: the space's id is unique across the store, and every row is within it
    text =
      repo.one(
        from(f in HouseFile,
          where: f.space_kind == ^kind and f.space_id == ^id and f.path == ^@acts,
          select: f.text
        )
      )

    case text && Jason.decode(text) do
      {:ok, acts} when is_list(acts) -> acts
      _none -> []
    end
  end

  defp doc_rows(_repo, _key, []), do: []

  defp doc_rows(repo, {kind, id}, paths) do
    # oneiroi:allow projector_scope: the space's id is unique across the store, and every row is within it
    query =
      from(f in HouseFile,
        where: f.space_kind == ^kind and f.space_id == ^id and f.kind not in ^@not_documents,
        order_by: f.path,
        select: {f.path, f.kind, f.text, f.last_commit}
      )

    query = if paths == :all, do: query, else: from(f in query, where: f.path in ^paths)

    for {path, kind, text, rev} <- repo.all(query) do
      {meta, words} = Words.front_matter(text)

      %{
        path: path,
        kind: kind,
        title: meta["title"] || Path.basename(path),
        meta: meta,
        words: words,
        revision: rev
      }
    end
  end

  defp thread_rows(_repo, _key, []), do: []

  defp thread_rows(repo, {kind, id}, paths) do
    # oneiroi:allow projector_scope: the space's id is unique across the store, and every row is within it
    threads =
      from(t in HouseThread,
        where: t.space_kind == ^kind and t.space_id == ^id and t.thread_kind == "house",
        select: t.path
      )

    threads = if paths == :all, do: threads, else: from(t in threads, where: t.path in ^paths)

    posts =
      repo.all(
        # oneiroi:allow projector_scope: the space's id is unique across the store, and every row is within it
        from(p in HousePost,
          left_join: c in HouseCommit,
          on: c.space_id == p.space_id and c.space_kind == p.space_kind and c.seq == p.seq,
          where: p.space_kind == ^kind and p.space_id == ^id and p.thread in subquery(threads),
          order_by: [p.thread, p.path],
          select: {p.thread, p.path, p.text, coalesce(p.last_commit, c.sha)}
        )
      )

    for {thread, rows} <- Enum.group_by(posts, &elem(&1, 0)),
        {[trunk], replies} <- [Enum.split_with(rows, &(elem(&1, 1) == Path.join(thread, @trunk)))] do
      %{
        path: thread,
        trunk: post(trunk),
        replies: Enum.map(Enum.sort_by(replies, &elem(&1, 1)), &post/1)
      }
    end
    |> Enum.sort_by(& &1.path)
  end

  defp post({_thread, path, text, rev}) do
    {meta, body} = Words.front_matter(text)
    %{path: path, meta: meta, body: body, revision: rev}
  end

  defp unit_row(row, basis) do
    %{
      space_kind: @space,
      space_id: row.house,
      unit: row.unit,
      path: row.path,
      kind: row.kind,
      revision: row.revision,
      cite_key: key(row.unit, row.revision),
      author_id: string(row.author_id),
      state: row.state,
      current: row.current,
      labels: row.labels,
      text: row.text,
      fields: Map.drop(row, [:text, :house]),
      stamp: stamp(row),
      basis: basis,
      chunked: chunks(row) != []
    }
  end

  defp string(v) when is_binary(v) or is_nil(v), do: v
  defp string(v), do: to_string(v)

  # ---- a turn's reads ----

  @fields ~w(unit path file kind title revision author author_id owner at turn document draft source current classification state domains labels projection)a

  @doc "A unit row as `Household.Units` builds it, from its stored row."
  def row(%HouseUnit{} = u) do
    fields = Map.new(@fields, &{&1, Map.get(u.fields, Atom.to_string(&1))})
    Map.merge(fields, %{house: u.space_id, text: u.text})
  end

  defp reachable(house) do
    from(u in HouseUnit,
      as: :unit,
      where:
        u.space_kind == ^@space and u.space_id == ^house and u.state != "unresolved" and u.current and
          not is_nil(u.cite_key)
    )
  end

  defp platform(fun), do: Scope.platform(fun)

  @doc "The house's units by `targets`' names, current ones only: a citation, the citation before its revision, or for an unnamed house its ledger reference."
  def named(%{id: house, slug: slug}, targets) do
    {keys, ledger} = names(slug, house, targets)

    if keys == [] and ledger == [] do
      []
    else
      query =
        from(u in HouseUnit,
          where: u.space_kind == ^@space and u.space_id == ^house and u.current,
          where:
            u.cite_key in ^keys or fragment("split_part(?, '@', 1)", u.cite_key) in ^keys or
              fragment("? || '@' || ?", u.unit, u.revision) in ^ledger,
          order_by: u.unit
        )

      platform(fn -> query |> Repo.all() |> Enum.map(&row/1) end)
    end
  end

  defp names(slug, house, targets) do
    prefix = if slug, do: "house/#{slug}:"
    ledger = "house//#{house}/"

    Enum.reduce(targets, {[], []}, fn t, {keys, refs} ->
      cond do
        is_binary(prefix) and String.starts_with?(t, prefix) ->
          {[String.replace_prefix(t, prefix, "") | keys], refs}

        is_nil(slug) and String.starts_with?(t, ledger) ->
          {keys, [String.replace_prefix(t, ledger, "") | refs]}

        true ->
          {keys, refs}
      end
    end)
  end

  @doc "Her units of the house `house` her recall reaches, of `kind` (her promoted snapshots, `shared`)."
  def authored(house, id, kind) do
    platform(fn ->
      Repo.all(
        from(u in reachable(house),
          where: u.author_id == ^id and u.kind == ^kind,
          order_by: u.unit
        )
      )
      |> Enum.map(&row/1)
    end)
  end

  @doc "The reachable units at `paths` she wrote, by path."
  def authored_at(_house, _id, []), do: %{}

  def authored_at(house, id, paths) do
    platform(fn ->
      Repo.all(
        from(u in reachable(house),
          where: u.author_id == ^id and u.path in ^paths,
          order_by: u.unit
        )
      )
    end)
    |> Enum.group_by(& &1.path, &row/1)
  end

  @doc """
  The stamps of every unit her recall reaches with words to cut, past
  `excluded` (cite keys): a query for the stamps stored under the
  basis in force, and the stamps of those stored under another,
  computed from their words.
  """
  def stamps(house, excluded) do
    basis = basis()
    query = from(u in reachable(house), where: u.chunked and u.cite_key not in ^excluded)

    stale =
      platform(fn -> Repo.all(from(u in query, where: u.basis != ^basis)) end)
      |> Enum.map(&stamp(row(&1)))

    {from(u in query, where: u.basis == ^basis, select: u.stamp), stale}
  end

  @doc """
  Whether a unit her recall reaches has words with no passages at its
  stamp under the model in force (seshat/household#4): one statement for
  the stamps stored under the basis in force; a unit stored under
  another is answered by `waiting` from its row.
  """
  def waiting?(house, waiting) do
    basis = basis()
    model = model()
    query = from(u in reachable(house), where: u.chunked)

    missing =
      from(u in query,
        where: u.basis == ^basis,
        where:
          not exists(
            from(p in "seshat_house_passage",
              where:
                p.house == ^house and p.stamp == parent_as(:unit).stamp and p.model == ^model and
                  p.projection == 1,
              select: 1
            )
          )
      )

    platform(fn ->
      Repo.exists?(missing) or
        waiting.(Enum.map(Repo.all(from(u in query, where: u.basis != ^basis)), &row/1)) != []
    end)
  end

  @doc "How many units `stamps/2` names."
  def count(house, excluded) do
    platform(fn ->
      Repo.aggregate(
        from(u in reachable(house), where: u.chunked and u.cite_key not in ^excluded),
        :count
      )
    end)
  end

  @doc "The units by name, `unit => row`."
  def by_unit(_house, []), do: %{}

  def by_unit(house, units) do
    platform(fn ->
      Repo.all(
        from(u in HouseUnit,
          where: u.space_kind == ^@space and u.space_id == ^house and u.unit in ^units
        )
      )
    end)
    |> Map.new(&{&1.unit, row(&1)})
  end
end
