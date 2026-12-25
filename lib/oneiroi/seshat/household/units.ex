defmodule Oneiroi.Seshat.Household.Units do
  @moduledoc """
  Deterministic view of the canonical shelf. Each classification act is a
  versioned house file, recorded by the existing HouseFileWritten stream.
  A later act can restrict an earlier one without moving its source pin.
  """
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu.Audience
  alias Oneiroi.Kumbukumbu.Audience.HousePolicy
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Workspace

  @acts "CLASSIFICATIONS.json"
  def load(actor) do
    Workspace.core_reading(actor, fn w ->
      with {:ok, view} <- Workspace.core_read_view(w), do: {:ok, w, enumerate(w, view)}
    end)
  end

  @doc "`load/1` with the house's head commit it was read at (seshat#199)."
  def load_head(actor) do
    Workspace.core_reading(actor, fn w ->
      with {:ok, view} <- Workspace.core_read_view(w),
           {:ok, head} <- Workspace.files_head(view),
           do: {:ok, w, enumerate(w, view), head}
    end)
  end

  @doc """
  The house's head commit alone, the cheap recheck of a load (seshat#199):
  every edit, post and classification act moves it. An error once the
  member can no longer read the house.
  """
  def head(actor) do
    Workspace.core_reading(actor, fn w ->
      with {:ok, view} <- Workspace.core_read_view(w), do: Workspace.files_head(view)
    end)
  end

  def enumerate(w, view) do
    revisions = Workspace.files_revisions(view)
    # The house's acts grouped by unit once per load, in their order.
    history = view |> acts() |> Enum.filter(&(&1["house"] == w.id)) |> Enum.group_by(& &1["unit"])

    threads =
      Enum.map(Workspace.files_house_thread_ids(view), fn id ->
        path = "threads/" <> id
        {:ok, t} = Workspace.files_load_thread(view, path)
        {path, t}
      end)

    docs =
      for d <- Workspace.files_documents(view) do
        {meta, words} = Workspace.files_frontmatter(Workspace.files_file(view, d.path))
        links = for {path, t} <- threads, t.trunk.meta["doc"] == d.path, do: path

        build(
          {w, history},
          d.path,
          "doc/" <> d.path,
          d.kind,
          d.title,
          meta,
          words,
          revisions[d.path]
        )
        |> Map.put(:discussion, links)
      end

    posts =
      Enum.flat_map(threads, fn {path, t} ->
        ref = String.replace_prefix(path, "threads/", "thread/")
        title = t.trunk.meta["title"]

        trunk =
          build(
            {w, history},
            path,
            ref,
            "thread",
            title,
            t.trunk.meta,
            t.trunk.body,
            revisions[t.trunk.path]
          )

        replies =
          for r <- t.replies, r.meta["draft"] != "changed" do
            row =
              build(
                {w, history},
                path,
                ref <> "/" <> to_string(r.meta["reply"]),
                "reply",
                title,
                r.meta,
                r.body,
                revisions[r.path]
              )

            inherit(%{row | document: trunk.document}, trunk)
          end

        [trunk | replies]
      end)

    Enum.sort_by(docs ++ posts, & &1.unit)
  end

  def counts(rows) do
    rows
    |> Enum.group_by(& &1.kind)
    |> Map.new(fn {kind, units} -> {kind, Enum.frequencies_by(units, & &1.state)} end)
  end

  def governed?(%{model: %{governed: value}}) when is_boolean(value), do: value
  def governed?(view), do: Workspace.files_present(view, [@acts]) != []

  defp acts(view) do
    case Workspace.files_file(view, @acts) do
      nil -> []
      text -> Jason.decode!(text)
    end
  end

  defp build({w, history}, path, unit, kind, title, m, text, rev) do
    own = Map.get(history, unit, [])
    last = List.last(own)

    state = classification(last, rev, kind, path, m)
    domains = if last, do: last["domains"], else: []
    fields(w, {path, unit, kind, title}, {m, text, rev}, {own, state, domains})
  end

  defp classification(last, rev, kind, path, m) do
    cond do
      is_nil(rev) or not provenance?(kind, path, m) -> "unresolved"
      last == nil -> "unclassified"
      last["state"] == "conflicting" -> "conflicting"
      last["revision"] != rev -> "unclassified"
      true -> last["state"]
    end
  end

  defp fields(w, {path, unit, kind, title}, {m, text, rev}, {own, state, domains}) do
    citation = citation(w.slug, unit, rev)

    %{
      unit: unit,
      house: w.id,
      path: path,
      kind: kind,
      title: title,
      text: text,
      revision: rev,
      citation: citation,
      # An unnamed house has no public citation. Its ledger can still
      # recheck a read by house id, unit and exact revision.
      ledger_ref: citation || "house//#{w.id}/#{unit}@#{rev}",
      author: m["edited_by"] || m["by"],
      author_id: m["edited_by_id"] || m["by_id"],
      owner: m["owner_id"] || m["by_id"],
      at: m["edited_at"] || m["promoted_at"] || m["at"] || m["posted_at"],
      turn: m["written_in"],
      document: m["doc"],
      draft: m["doc_commit"],
      source: m["source"],
      current: is_nil(m["unpromoted_at"]),
      history: own,
      state: state,
      domains: domains,
      labels: labels(w.id, domains, state),
      projection: 1
    }
  end

  defp citation(slug, unit, rev) when is_binary(slug) and is_binary(rev),
    do: "house/#{slug}:#{unit}@#{Workspace.files_short(rev)}"

  defp citation(_, _, _), do: nil

  defp provenance?("shared", path, %{"source" => s, "mode" => "mirror"}) do
    case Regex.run(~r/\A([^:]+):(.+)@[a-f0-9]{7,40}\z/, s) do
      [_, slug, file] -> path == "shared/#{slug}/#{file}"
      _ -> false
    end
  end

  defp provenance?(kind, _, _), do: kind != "shared"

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

  # No classified inputs means no policy to fetch. A deliberate dyad
  # read still records the decision, with an empty policy snapshot.
  def decide(_, [], audience),
    do: Audience.decide([], audience, %{version: nil, policies: []}, :hard)

  def decide(id, rows, audience) do
    inputs =
      for r <- rows,
          do: %{
            id: r.unit,
            labels: for(l <- r.labels, do: %{person: l["person"], domain: l["domain"]})
          }

    Audience.decide_for(id, inputs, audience, :hard)
  end

  def allowed(_, [], _), do: []

  def allowed(id, rows, audience) do
    eligible =
      Enum.filter(rows, &(&1.state == "classified" and &1.current and is_binary(&1.citation)))

    decision = decide(id, eligible, audience)
    allowed = MapSet.new(decision.allowed)
    for r <- eligible, MapSet.member?(allowed, r.unit), do: Map.put(r, :decision, decision.id)
  end

  def metadata(id, targets) do
    rows =
      case load(Actor.new(:resident, id)) do
        {:ok, _, rs} -> rs
        _ -> []
      end

    metadata_from(lookup(rows), targets)
  end

  @doc "The current units by every name a target may give them."
  def lookup(rows), do: for(row <- rows, row.current, key <- keys(row), into: %{}, do: {key, row})

  @doc "`metadata/2` from a lookup already built, with no read."
  def metadata_from(lookup, targets),
    do: Map.new(targets, fn target -> {target, metadata_for(lookup[target], target)} end)

  defp keys(%{citation: nil} = row), do: [row.ledger_ref]
  defp keys(row), do: [row.citation, hd(String.split(row.citation, "@"))]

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
    with {:ok, w} <- Workspace.core_participate(actor) do
      Workspace.files_locked(w, fn view ->
        rows = Map.new(enumerate(w, view), &{&1.citation, &1})
        catalogue = Gaia.house_domains(w.id)

        result = batch_acts(rows, catalogue, actor, citations, {domains, reason, turn})
        record(w, view, actor, result)
      end)
    end
  end

  def classify(actor, citation, domains, action, reason, turn) do
    with {:ok, w} <- Workspace.core_participate(actor) do
      Workspace.files_locked(w, fn view ->
        row = Enum.find(enumerate(w, view), &(&1.citation == citation and is_binary(citation)))

        row = with_turn(row, turn)

        record(
          w,
          view,
          actor,
          act(row, actor.id, domains, action, reason, Gaia.house_domains(w.id))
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

  defp record(w, view, actor, result) do
    with {:ok, act} <- result,
         change =
           {:put, @acts, Jason.encode!(acts(view) ++ List.wrap(act)),
            Workspace.files_files(view)[@acts]},
         {:ok, _} <-
           Workspace.files_commit(
             view,
             [change],
             "Classify house unit",
             Workspace.core_author(w, actor)
           ) do
      {:ok, act}
    end
  end

  def act(nil, _, _, _, _, _),
    do:
      {:error,
       %{
         Error.new(:seshat_household_invalid, :seshat_house_unknown_revision)
         | remedy: "Give the citation of the current house revision."
       }}

  def act(row, id, domains, action, reason, catalogue) do
    declared = Enum.map(HousePolicy.domains(catalogue), & &1["slug"])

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
         "at" => Workspace.files_iso(Clock.now())
       }}
    end
  end
end
