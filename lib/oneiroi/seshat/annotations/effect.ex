defmodule Oneiroi.Seshat.Annotations.Effect do
  @moduledoc "The filing's effect and move history, folded identically on replay and readback (seshat#185 to #188)."

  alias Oneiroi.Seshat.Error

  @event_reasons ~w(occurrence_miscomputed observation_misplaced)

  def handling(reason, row, room) do
    domains = for %{"domain" => _, "person" => _} = label <- row["labels"], do: label

    {state, family} =
      if reason in ~w(other should_have_merged),
        do: {"no_effect", "none"},
        else: {"active", "hold"}

    build(state, family, row["id"], "noun", domains ++ room)
  end

  def correction(s, room) do
    state = if s.record_kind == "transcript", do: "active", else: "applied"
    family = if state == "active", do: "shown_beside", else: "applied"
    domains = if s.how == "annotation", do: s.domains ++ room, else: s.domains

    build(state, family, s.subject, s.record_kind, domains)
    |> Map.merge(%{"how" => s.how, "role" => s.role, "hash" => s.hash})
  end

  def miss("never_found", _, room), do: build("open", "none", nil, nil, room)
  def miss("other", _, room), do: build("no_effect", "none", nil, "other", room)

  def miss("found_later", s, room) do
    domains = s.domains ++ room

    if s.record_kind in ~w(bookmark journal_row scene) or s.path != nil do
      build("active", "face", s.subject, s.record_kind, domains)
      |> Map.put("path", s.path || day_path(s))
    else
      build("no_effect", "none", s.subject, s.record_kind, domains)
    end
  end

  defp day_path(%{record_kind: "journal_row", day: day}), do: "journal/#{day}.md"
  defp day_path(%{record_kind: "scene", day: day}), do: "scenes/#{day}.md"
  defp day_path(_), do: nil

  defp build(state, family, target, kind, domains),
    do: %{
      "state" => state,
      "family" => family,
      "target" => target,
      "kind" => kind,
      "domains" => Enum.uniq(domains)
    }

  def of(%{effect: nil} = f), do: initial(f, f.filed_by)
  def of(f), do: f.effect

  # Commanded restores nested event keys as atoms. The projection stores JSON.
  defp strings(map) when is_map(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), strings(v)} end)

  defp strings(list) when is_list(list), do: Enum.map(list, &strings/1)
  defp strings(value), do: value

  def initial(f, by) do
    effect = strings(f.effect) || Map.put(legacy(f), "legacy", true)
    at = DateTime.to_iso8601(Map.get(f, :filed_at) || f.at)
    actor = Map.get(f, :actor) || %{}
    id = Map.get(actor, :id) || Map.get(actor, "id")

    Map.merge(effect, %{
      "by_id" => id,
      "by" => by,
      "since" => at,
      "moves" => [],
      "initial" => effect["state"]
    })
  end

  defp legacy(%{kind: "not_found", reason: "found_later"} = f),
    do: build("inactive", "face", f.found, f.record_kind, [])

  defp legacy(%{kind: "not_found"} = f), do: miss(f.reason, nil, [])

  defp legacy(%{record_kind: "transcript"} = f),
    do: build("inactive", "shown_beside", f.subject, f.record_kind, [])

  defp legacy(f),
    do: Map.put(build("applied", "applied", f.subject, f.record_kind, []), "how", f.how)

  def moved(old, e) do
    at = DateTime.to_iso8601(e.at)
    next = Map.merge(old, strings(e.effect)) |> Map.put("since", at)

    move = %{
      "move" => e.move,
      "at" => at,
      "by" => old["by"],
      "request" => e.request,
      "state" => next["state"],
      "answer" =>
        if(e.move in ["activate", "report_found"],
          do: preview(next) <> " Since #{at}.",
          else: answer(next)
        )
    }

    if retry(old, e.move, e.request),
      do: old,
      else: Map.put(next, "moves", old["moves"] ++ [move])
  end

  def retry(effect, move, key) when is_binary(key),
    do: Enum.find(effect["moves"], &(&1["request"] == key and &1["move"] == move))

  def retry(_, _, _), do: nil

  def check(e, actor, move, request, target) do
    state = e["state"]
    previous = retry(e, move, request)

    cond do
      move in ~w(lapse resolve) ->
        ended(e, actor, move, previous)

      not filer?(e, actor) ->
        refuse("only the filer can #{move} this #{state} filing")

      other_citation?(previous, move, e, target) ->
        refuse("confirm belongs to another found citation")

      previous ->
        {:repeat, previous["answer"]}

      true ->
        fresh(e, move, state, target)
    end
  end

  defp filer?(e, actor),
    do: to_string(actor.kind) == e["by"] and (e["by_id"] == nil or actor.id == e["by_id"])

  defp other_citation?(previous, move, e, target),
    do: previous && move == "report_found" && target not in [e["target"], e["citation"]]

  # The two ends an event's effects reach without their filer
  # (seshat/memory_reports#6): `resolved`, recorded by the platform's
  # handling of the filing, and `lapsed`, when what was filed is
  # overtaken. Only the platform records them, only from active or
  # withdrawn, and a retry answers as the first did.
  defp ended(_e, _actor, _move, previous) when is_map(previous), do: {:repeat, previous["answer"]}

  defp ended(e, actor, move, nil) do
    reasons = if move == "resolve", do: ~w(occurrence_miscomputed), else: @event_reasons

    cond do
      actor.kind != :platform ->
        refuse("#{move} is the platform's to record, never a filer's move")

      e["reason"] not in reasons ->
        refuse("#{move} is unavailable for this filing's reason")

      e["state"] not in ~w(active withdrawn) ->
        refuse("#{move} is unavailable while the filing is #{e["state"]}.")

      true ->
        :ok
    end
  end

  defp fresh(e, move, state, target) do
    added = Enum.find(e["moves"], &(&1["move"] == "report_found"))

    cond do
      state in ~w(resolved lapsed) ->
        refuse(
          "#{move}: the effect ended #{state}, nothing to withdraw or restore. A new filing is the way back."
        )

      move == "report_found" && added ->
        again(e, target, added)

      {move, state} in [
        {"withdraw", "active"},
        {"restore", "withdrawn"},
        {"activate", "inactive"},
        {"report_found", "open"}
      ] ->
        :ok

      move == "withdraw" and state == "withdrawn" ->
        {:repeat, "Already withdrawn since #{e["since"]}."}

      state == "applied" ->
        refuse("#{move}: applied, nothing to withdraw. A later fix is a later correction.")

      true ->
        refuse("#{move} is unavailable while the filing is #{state}.")
    end
  end

  defp again(e, target, added) do
    if target in [e["target"], e["citation"]],
      do: {:repeat, "Already found at #{target}. State #{e["state"]} since #{e["since"]}."},
      else: refuse("report_found: #{e["state"]}, already found on #{added["at"]}.")
  end

  defp refuse(named),
    do: {:error, Error.new(:seshat_memory_args, :seshat_effect_move_refused, named: named)}

  def room(nil), do: []
  # Every domain of hers (kumbukumbu/retrieval#14): every effect is in it.
  def room(:all), do: :all
  def room(%{domain: d, person: p}) when is_binary(d), do: [%{"person" => p, "domain" => d}]
  def room(_), do: []

  def visible?(_effect, :all), do: true
  def visible?(effect, room), do: Enum.all?(effect["domains"], &(&1 in room))

  def domain(%{"domains" => []}), do: "common room"
  def domain(effect), do: Enum.map_join(effect["domains"], " and ", & &1["domain"])

  def line(e), do: "#{e["family"]} (#{e["state"]}, #{domain(e)}). " <> detail(e)
  def answer(e), do: line(e) <> " Since #{e["since"]}."

  defp detail(%{"reason" => "occurrence_miscomputed", "state" => "active"} = e),
    do:
      "By-time recall and the notice omit occurrence #{e["target"]} until withdrawal; read directly it shows under report. Its observations stay with it."

  defp detail(%{"reason" => "observation_misplaced", "state" => "active"} = e),
    do:
      "Placement #{e["target"]} is held out: its observation reads as one of the event as a whole, unless your own attachment or a later placement says where it goes, until withdrawal."

  defp detail(%{"state" => "resolved"} = e),
    do:
      "Ended resolved: #{e["why"]}. Nothing to withdraw or restore; the filing stays open for handling."

  defp detail(%{"state" => "lapsed"} = e),
    do:
      "Ended lapsed, overtaken: #{e["why"]}. Nothing to withdraw or restore; the filing stays open for handling."

  defp detail(%{"family" => "hold", "state" => "active"} = e),
    do:
      "Noun reads and search omit #{e["target"]} until withdrawal. No domain or identity changes."

  defp detail(%{"state" => "no_effect", "kind" => "noun"}),
    do: "Recorded only. No change to noun reads."

  defp detail(%{"state" => "open"}),
    do: "Nothing points anywhere yet. Use report_found with number and found."

  defp detail(%{"state" => "no_effect"} = e),
    do: "No surface reaches #{e["kind"]} #{e["target"]}."

  defp detail(%{"state" => "withdrawn"}), do: "Stopped until restored."
  defp detail(%{"state" => "inactive"}), do: "Filed before effects. Activate to opt in."

  defp detail(%{"family" => "shown_beside"} = e),
    do:
      "Transcript search shows the correction beside #{e["target"]}. The new words find it by phrase."

  defp detail(%{"family" => "face", "kind" => "bookmark"} = e),
    do: "The ranked index can match #{e["target"]} by what you looked for."

  defp detail(%{"family" => "face"} = e),
    do: "Library search can match #{e["target"]} by what you looked for."

  defp detail(%{"how" => "in_place"} = e),
    do: "In place at #{e["target"]}. The new words take the document's domain."

  defp detail(%{"how" => "revision"} = e),
    do: "Fact revision of #{e["target"]}. The new words take the bookmark's domain."

  defp detail(%{"kind" => k} = e) when k in ~w(scene journal_row),
    do: "Annotation beside #{e["target"]}, reached by library search through the day file."

  defp detail(e), do: "Annotation beside #{e["target"]} on reads alone."

  def untried, do: "Not yet acted. Nothing yet shows it works."
  def preview(e), do: line(e) <> if(e["state"] == "active", do: " " <> untried(), else: "")

  def readback(f, acts) do
    e = of(f)

    history =
      Enum.map_join(e["moves"], "\n", &"#{&1["at"]} #{&1["by"]} #{&1["move"]} → #{&1["state"]}")

    periods = periods(f, e)
    count = if e["state"] != "applied", do: length(acts)
    last = List.first(acts)

    text =
      [answer(e), history, periods, counted(count, last)]
      |> Enum.reject(&(&1 == ""))
      |> Enum.join("\n")

    %{
      id: "filing:#{f.number}",
      family: e["family"],
      state: e["state"],
      since: e["since"],
      domains: e["domains"],
      target: e["target"],
      moves: Enum.map(e["moves"], &Map.drop(&1, ~w(request answer))),
      text: text,
      periods: periods,
      count: count,
      last: last
    }
  end

  defp counted(nil, _), do: ""
  defp counted(0, _), do: untried()

  defp counted(n, last),
    do:
      "Acted in #{n} turn(s). Last turn #{last.turn_ref}: " <>
        Enum.map_join(last.records, ", ", &"#{&1.target} #{&1.how}")

  defp periods(f, e) do
    first = %{"state" => e["initial"], "at" => DateTime.to_iso8601(f.filed_at)}

    [first | e["moves"]]
    |> Enum.chunk_every(2, 1, [%{"at" => "now"}])
    |> Enum.filter(fn [a, _] -> a["state"] == "active" end)
    |> Enum.map_join("\n", fn [a, b] -> "Active from #{a["at"]} to #{b["at"]}." end)
  end
end
