defmodule Oneiroi.Seshat.Household.Units do
  @moduledoc """
  Deterministic view of the canonical shelf. Each classification act's
  result is its unit's own file's front matter, written in the act's
  commit and recorded by the existing HouseFileWritten stream
  (seshat/household#23). A later act can restrict an earlier one without
  moving its source pin.
  """
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace

  @acts "CLASSIFICATIONS.json"
  def load(actor) do
    Workspace.reading(actor, fn w ->
      with {:ok, view} <- Workspace.read_view(w), do: {:ok, w, enumerate(w, view)}
    end)
  end

  @doc "`load/1` with the house's head commit it was read at (seshat/household#4)."
  def load_head(actor) do
    Workspace.reading(actor, fn w ->
      with {:ok, view} <- Workspace.read_view(w),
           {:ok, head} <- Workspace.head(view),
           do: {:ok, w, enumerate(w, view), head}
    end)
  end

  @doc "The house and its head commit, nothing of it loaded (seshat/household#5)."
  def space_head(actor) do
    Workspace.reading(actor, fn w ->
      with {:ok, view} <- Workspace.read_view(w),
           {:ok, head} <- Workspace.head(view),
           do: {:ok, w, head}
    end)
  end

  @doc """
  The house's head commit alone, the cheap recheck of a load (seshat/household#4):
  every edit, post and classification act moves it. An error once the
  member can no longer read the house.
  """
  def head(actor) do
    Workspace.reading(actor, fn w ->
      with {:ok, view} <- Workspace.read_view(w), do: Workspace.head(view)
    end)
  end

  def enumerate(w, view) do
    revisions = Workspace.revisions(view)

    threads =
      Enum.map(Workspace.house_thread_ids(view), fn id ->
        path = "threads/" <> id
        {:ok, t} = Workspace.load_thread(view, path)

        %{
          path: path,
          trunk: Map.put(t.trunk, :revision, revisions[t.trunk.path]),
          replies: for(r <- t.replies, do: Map.put(r, :revision, revisions[r.path]))
        }
      end)

    docs =
      for d <- Workspace.documents(view) do
        {meta, words} = Words.front_matter(Workspace.file(view, d.path))

        %{
          path: d.path,
          kind: d.kind,
          title: d.title,
          meta: meta,
          words: words,
          revision: revisions[d.path]
        }
      end

    # The derivation the house's unit rows are folded by (seshat/household#5).
    rows = Workspace.house_units_build(w.id, acts(view), docs, threads)

    for row <- rows, do: discussion(Workspace.house_unit_cite(row, w.slug), threads)
  end

  # A document's threads, the ones whose trunk names it.
  defp discussion(%{kind: kind} = row, _threads) when kind in ["thread", "reply"], do: row

  defp discussion(row, threads),
    do: Map.put(row, :discussion, for(t <- threads, t.trunk.meta["doc"] == row.path, do: t.path))

  def counts(rows) do
    rows
    |> Enum.group_by(& &1.kind)
    |> Map.new(fn {kind, units} -> {kind, Enum.frequencies_by(units, & &1.state)} end)
  end

  @doc """
  Whether the house has any classification act recorded
  (seshat/household#23): a read space's from its rows, as the read found
  it; a space not yet imported from its units' files.
  """
  def governed?(_w, %{model: %{governed: value}}) when is_boolean(value), do: value

  def governed?(w, view),
    do:
      Workspace.present_paths(view, [@acts]) != [] or
        Enum.any?(enumerate(w, view), &is_map(&1.classification))

  @doc "The legacy acts file's path, until each house's migration takes it away (seshat/household#23)."
  def acts_path, do: @acts

  # A house's legacy acts file, until its migration takes it away
  # (seshat/household#23): each unit whose file carries no classification
  # yet is read by its latest act there.
  defp acts(view) do
    case Workspace.file(view, @acts) do
      nil -> []
      text -> Jason.decode!(text)
    end
  end

  @doc """
  The units her recall reaches and the index worker embeds: every
  current, citable unit whose provenance resolves, classified or not
  (seshat/household#2, seshat/household#4). No domain policy decides
  which (kumbukumbu/domains#3, kumbukumbu/domains#5): a unit's labels
  decide only its leaving the house (kumbukumbu/retrieval#2).
  """
  def reachable(rows),
    do: Enum.filter(rows, &(&1.state != "unresolved" and &1.current and is_binary(&1.citation)))

  def metadata(id, targets) do
    rows =
      case load(Actor.new(:resident, id)) do
        {:ok, _, rs} -> rs
        _ -> []
      end

    metadata_from(lookup(rows), targets)
  end

  @doc """
  `metadata/2` read from the named units' rows alone (seshat/household#5),
  never the house whole, for a traversal's hops (kumbukumbu/retrieval#7):
  a unit not current, not named or in a house she cannot read answers
  unlabelled.
  """
  def metadata_named(id, targets), do: metadata_from(lookup(named_rows(id, targets)), targets)

  @doc """
  The current units `targets` name, for the citations a traversal
  follows out of them (kumbukumbu/traversal#5): `names`, each target
  naming a current unit, to its citation; `texts`, each such unit's
  words by its citation. Read from their rows (seshat/household#5),
  never the house whole; nothing once she cannot read the house.
  """
  def texts(id, targets) do
    rows = for r <- named_rows(id, targets), is_binary(r.citation), do: r
    look = lookup(rows)
    names = for t <- targets, r = look[t], r != nil, into: %{}, do: {t, r.citation}
    %{names: names, texts: Map.new(rows, &{&1.citation, &1.text || ""})}
  end

  # The current units `targets` name, each with its citation, read from
  # their rows for a member: none for one who cannot read the house.
  defp named_rows(_id, []), do: []

  defp named_rows(id, targets) do
    case Workspace.reading(Actor.new(:resident, id), &{:ok, &1}) do
      {:ok, w} ->
        Enum.map(Workspace.house_units_named(w, targets), &Workspace.house_unit_cite(&1, w.slug))

      _none ->
        []
    end
  end

  @doc "The current units by every name a target may give them."
  def lookup(rows), do: for(row <- rows, row.current, key <- keys(row), into: %{}, do: {key, row})

  @doc "`metadata/2` from a lookup already built, with no read."
  def metadata_from(lookup, targets),
    do: Map.new(targets, fn target -> {target, metadata_for(lookup[target], target)} end)

  defp keys(%{citation: nil} = row), do: [row.ledger_ref]
  defp keys(row), do: [row.citation, Ref.unpinned(row.citation)]

  defp metadata_for(nil, _), do: %{labels: []}

  defp metadata_for(row, target) do
    meta = Map.take(row, [:labels, :revision, :unit, :state]) |> Map.put(:target, row.citation)

    if target == row.ledger_ref and is_binary(row.revision),
      do: Map.put(meta, :source_house, row.house),
      else: meta
  end

  def classify(actor, citation, domains, action, reason, turn \\ nil)
  # A batch requires its own grant on every unit. Record all acts in one commit.
  def classify(actor, [_ | _] = citations, domains, "classify", reason, turn) do
    with {:ok, w} <- Workspace.participate(actor) do
      Workspace.under_lock(w, fn view ->
        rows = Map.new(enumerate(w, view), &{&1.citation, &1})
        catalogue = Gaia.house_domains(w.id)

        result = batch_acts(rows, catalogue, actor, citations, {domains, reason, turn})
        record(w, view, actor, result, Map.values(rows))
      end)
    end
  end

  def classify(actor, citation, domains, action, reason, turn) do
    with {:ok, w} <- Workspace.participate(actor) do
      Workspace.under_lock(w, fn view ->
        row = Enum.find(enumerate(w, view), &(&1.citation == citation and is_binary(citation)))

        row = with_turn(row, turn)

        record(
          w,
          view,
          actor,
          act(row, actor.id, domains, action, reason, Gaia.house_domains(w.id)),
          List.wrap(row)
        )
      end)
    end
  end

  defp batch_acts(rows, catalogue, actor, citations, {domains, reason, turn}) do
    Enum.reduce_while(Enum.uniq(citations), {:ok, []}, fn ref, {:ok, acc} ->
      row = if is_binary(ref), do: with_turn(rows[ref], turn)

      case act(row, actor.id, domains, "bulk", reason, catalogue) do
        {:ok, entry} -> {:cont, {:ok, [entry | acc]}}
        error -> {:halt, error}
      end
    end)
  end

  defp with_turn(row, turn) when is_map(row) and is_binary(turn), do: %{row | turn: turn}
  defp with_turn(row, _), do: row

  # Each act's result is written into its unit's own file's front matter
  # (seshat/household#23), every act of a batch in one commit, which keeps
  # each file's revision: the act classified the unit, it did not edit it
  # (seshat/workspace#3).
  defp record(w, view, actor, result, rows) do
    with {:ok, act} <- result,
         {:ok, changes, keep} <- fronts(view, List.wrap(act), rows),
         {:ok, _} <-
           Workspace.commit(
             view,
             changes,
             Workspace.classification_subject(),
             Workspace.commit_author(w, actor),
             keep
           ) do
      {:ok, act}
    end
  end

  defp fronts(view, acts, rows) do
    by_unit = Map.new(rows, &{&1.unit, &1})
    shas = Workspace.file_shas(view)

    changes =
      for a <- acts, row = by_unit[a["unit"]] do
        text = Workspace.file(view, row.file) || ""
        value = Workspace.house_unit_classification(a)

        {:put, row.file, Library.platform_matter_put(text, "classification", value),
         shas[row.file]}
      end

    keep = Map.new(acts, &{by_unit[&1["unit"]].file, by_unit[&1["unit"]].revision})
    {:ok, changes, keep}
  end

  def act(nil, _, _, _, _, _),
    do:
      {:error,
       %{
         Error.new(:seshat_household_invalid, :seshat_house_unknown_revision)
         | remedy: "Give the citation of the current house revision."
       }}

  def act(row, id, domains, action, reason, catalogue) do
    declared = Enum.map(Kumbukumbu.house_policy_domains(catalogue), & &1["slug"])

    cond do
      not is_binary(reason) or String.trim(reason) == "" ->
        {:error,
         %{
           Error.new(:seshat_household_invalid, :seshat_house_missing_reason)
           | remedy: "Give a reason for the classification."
         }}

      not is_list(domains) or domains == [] or domains -- declared != [] ->
        {:error,
         %{
           Error.new(:seshat_household_invalid, :seshat_house_undeclared_domain)
           | remedy: "Name one or more domains in force or common-room."
         }}

      action not in ~w(classify restrict correct dispute resolve bulk) ->
        {:error,
         %{
           Error.new(:seshat_household_invalid, :seshat_house_unknown_classification_action)
           | remedy: "Choose classify, restrict, dispute, correct or resolve."
         }}

      true ->
        transition(row, id, domains, action, reason, catalogue["authority"])
    end
  end

  defp transition(row, id, domains, action, reason, rules) do
    roles = [
      id,
      "member",
      if(row.owner == id, do: "owner"),
      if(row.author_id == id, do: "author")
    ]

    allowed =
      Enum.any?(
        Map.get(rules, action, if(action == "classify", do: ["author"], else: [])),
        &(&1 in roles)
      )

    state = next_state(row, action, allowed)
    finish(row, id, domains, action, reason, state, allowed)
  end

  defp next_state(row, action, allowed) do
    cond do
      action in ["classify", "bulk"] and not allowed -> :refused
      action == "dispute" -> "conflicting"
      row.state == "conflicting" and action != "resolve" -> "conflicting"
      action == "restrict" -> row.state
      not allowed -> "conflicting"
      true -> "classified"
    end
  end

  defp finish(row, id, domains, action, reason, state, allowed) do
    if state == :refused do
      {:error,
       %{
         Error.new(:seshat_household_invalid, :seshat_house_classification_authority)
         | remedy: "Only the author or a classifier the contract names may classify this unit."
       }}
    else
      effective =
        if allowed and action in ["correct", "resolve"],
          do: domains,
          else: Enum.uniq(row.domains ++ domains)

      {:ok,
       %{
         "version" => 1,
         "house" => row.house,
         "unit" => row.unit,
         "revision" => row.revision,
         "turn" => row.turn,
         "actor" => id,
         "action" => action,
         "reason" => reason,
         "domains" => effective,
         "requested" => domains,
         "state" => state,
         "at" => Words.iso(Clock.now())
       }}
    end
  end
end
