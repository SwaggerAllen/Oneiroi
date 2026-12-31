defmodule Oneiroi.Seshat.MemoryReports.Consent do
  @moduledoc """
  Per-filing release (seshat/memory_reports#8 to #10). A grant binds its
  owner to the previewed text. Recheck the owners separately for the
  original and the addition. Only the operator receives stored text.
  """
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.MemoryReports.Commands.ChangeMemoryConsent
  alias Oneiroi.Seshat.MemoryReports.ConsentOwners
  alias Oneiroi.Seshat.MemoryReports.MemoryReportLedger
  alias Oneiroi.Seshat.MemoryReports.MemoryReportsRouter
  alias Oneiroi.Seshat.Store.MemoryFiling

  @dates "Dates follow consent decisions, but changes in classification, domain or owner can start or stop showing in between without a recorded date."
  @warning "The operator will see this whole private part once all owners consent. Revoking consent stops future showing but cannot unread what was read. Once one owner consents, the operator sees every owner’s name and state, even before the others agree."

  def decide(id, attrs, actor, turn) do
    with :ok <- party(id, actor),
         :ok <- validate(attrs),
         %MemoryFiling{} = f <- filing(id, attrs["number"]) do
      by = Atom.to_string(actor.kind)
      owner = if attrs["decision"] == "ask", do: other(by), else: by
      c = context(f, actor.kind)

      with :ok <- authorize(c, attrs["decision"], owner) do
        answer(c, attrs, owner, actor, turn)
      end
    else
      nil -> refuse("number: no filing #{inspect(attrs["number"])}")
      error -> error
    end
  end

  defp party(id, %{kind: :resident, id: id}), do: :ok

  defp party(id, %{kind: :witness, id: account}) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{account_id: ^account}} -> :ok
      _ -> refuse("Only this filing’s witness may answer.")
    end
  end

  defp party(_, _), do: refuse("Only this filing’s resident and witness may answer.")

  defp validate(a) do
    extra = Map.keys(a) -- ~w(number decision confirm)

    cond do
      extra != [] ->
        refuse("Unknown consent arguments: #{inspect(extra)}")

      not is_integer(a["number"]) ->
        refuse("number must be a filing number")

      a["decision"] not in ~w(give revoke ask decline) ->
        refuse("decision must be give, revoke, ask or decline")

      Map.has_key?(a, "confirm") and (a["decision"] != "give" or not is_binary(a["confirm"])) ->
        refuse("confirm must be the preview code for give only")

      true ->
        :ok
    end
  end

  defp authorize(c, "revoke", owner) do
    if latest(c, owner), do: :ok, else: refuse("There is no consent of yours to revoke.")
  end

  defp authorize(c, "decline", owner) do
    if pending(c, owner), do: :ok, else: refuse("There is no open ask for you.")
  end

  defp authorize(c, decision, owner) do
    cond do
      decision == "ask" and c.f.filed_by != other(owner) ->
        refuse("Only the filer may ask.")

      c.blockers != [] ->
        refuse(Enum.join(c.blockers, "\n"))

      owner not in c.owners ->
        names = Enum.map_join(c.owners, " and ", &c.names[&1])
        refuse("#{c.names[owner]} is not an owner. Consent needed from #{names}.")

      true ->
        :ok
    end
  end

  defp answer(c, %{"decision" => "give"} = attrs, owner, actor, _turn) do
    body = private_part(c.f, c.addition)
    code = digest({c.f.resident_id, c.f.number, actor.id, c.revision, body, latest(c, owner)})
    confirm = attrs["confirm"]

    cond do
      is_nil(confirm) ->
        {:ok, %{text: @warning, body: body, confirm: code}}

      repeated?(c, owner, confirm) ->
        readback(c)

      confirm != code ->
        refuse("confirm does not match this filing’s current preview. Preview again.")

      grant(c, owner) ->
        readback(c)

      true ->
        record(c, actor, owner, "give", code, body)
    end
  end

  defp answer(c, %{"decision" => "ask"}, owner, actor, _) do
    cond do
      ask = asked(c, owner) -> asked_at(ask)
      grant(c, owner) -> readback(c)
      true -> record(c, actor, owner, "ask", digest({"ask", owner, c.revision}), nil)
    end
  end

  defp answer(c, %{"decision" => decision}, owner, actor, turn) do
    # Keep the recorded decision and retry key compatible with earlier events.
    decision = if decision == "revoke", do: "withdraw", else: decision
    key = digest({owner, decision, (turn && Map.get(turn, :turn_ref)) || length(c.f.consents)})

    if repeated?(c, owner, key) or
         (decision == "withdraw" and latest(c, owner)["decision"] == "withdraw"),
       do: readback(c),
       else: record(c, actor, owner, decision, key, nil)
  end

  defp repeated?(c, owner, key),
    do: Enum.any?(c.f.consents, &(&1["owner"] == owner and &1["request"] == key))

  defp digest(term),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(term)) |> Base.url_encode64(padding: false)

  defp record(c, actor, owner, decision, key, body) do
    f = c.f

    entry = %{
      "actor_id" => actor.id,
      "decision" => decision,
      "owner" => owner,
      "revision" => c.revision,
      "body" => body
    }

    updated = %{f | consents: f.consents ++ [entry]}

    command = %ChangeMemoryConsent{
      id: f.resident_id,
      number: f.number,
      actor: actor,
      at: Clock.now(),
      note: "Memory filing #{f.number} consent: #{decision}",
      decision: decision,
      revision: c.revision,
      owner: owner,
      request: key,
      expected: length(f.consents),
      body: body,
      showing_before: released(c) != nil,
      showing: released(%{c | f: updated}) != nil
    }

    with {:ok, _} <- MemoryReportsRouter.dispatch_recorded(command),
         {:ok, current} <- recorded(command) do
      if decision == "ask", do: asked_at(asked(current, owner)), else: readback(current)
    end
  end

  # A consistency timeout means recorded. Wait for that exact request,
  # never redispatch or answer from an earlier projection (#12).
  defp recorded(command) do
    read = fn ->
      f = filing(command.id, command.number)
      if Enum.any?(f.consents, &(&1["request"] == command.request)), do: f
    end

    case Oneiroi.Awaited.readable(read, Library.late_row_wait_ms()) do
      nil ->
        {:error,
         Error.caught(:seshat_recorded_late, :seshat_memory_consent_late, :consistency_timeout,
           number: command.number
         )}

      f ->
        {:ok, context(f, command.actor.kind)}
    end
  end

  defp asked_at(ask), do: {:ok, %{text: "First asked on #{ask["at"]}."}}
  defp readback(c), do: {:ok, %{text: describe(c)}}

  defp refuse(text),
    do:
      {:error,
       Error.new(:seshat_memory_consent_refused, :seshat_memory_consent_refusal, named: text)}

  defp other("resident"), do: "witness"
  defp other("witness"), do: "resident"

  defp filing(id, n) do
    Scope.resident(id, fn ->
      Repo.one(from(f in MemoryFiling, where: f.resident_id == ^id and f.number == ^n))
    end)
  end

  def history(id, number) do
    entries =
      case filing(id, number) do
        nil -> []
        f -> f.consents
      end

    %{
      decisions: Enum.map(entries, &Map.take(&1, ~w(at decision owner revision))),
      periods: periods(entries, :record)
    }
  end

  defp context(f, viewer), do: version(f, get_in(f.effect, ["citation"]), viewer)

  defp version(f, addition, viewer) do
    ConsentOwners.resolve(f, addition, viewer)
    |> Map.merge(%{f: f, revision: if(addition, do: 1, else: 0), addition: addition})
  end

  defp private_part(%{kind: "not_found"} = f, addition) do
    looked =
      Enum.map(f.looked, fn place ->
        if place["cited"], do: "Looked at: " <> place["cited"], else: "Search: " <> place["named"]
      end)

    lines(["What: " <> f.what] ++ looked ++ [found(addition || f.found), reason(f)])
  end

  defp private_part(%{kind: "correction"} = f, _),
    do: lines(["Record: " <> f.subject, "Old: " <> f.old, "New: " <> f.new, reason(f)])

  defp private_part(f, _), do: lines(["Subject: " <> f.subject, reason(f)])

  defp reason(f),
    do:
      "Reason: " <>
        String.replace(f.reason, "_", " ") <> if(f.other, do: " — " <> f.other, else: "")

  defp found(nil), do: nil
  defp found(citation), do: "Where it turned up: " <> citation
  defp lines(parts), do: parts |> Enum.reject(&is_nil/1) |> Enum.join("\n")

  # A withdrawal revokes both versions. A grant for the addition never
  # overwrites the earlier grant that still releases the original.
  defp latest(c, owner) do
    Enum.find(Enum.reverse(c.f.consents), fn e ->
      e["owner"] == owner and e["actor_id"] == c.ids[owner] and
        (e["decision"] == "withdraw" or
           (e["decision"] == "give" and e["revision"] <= c.revision))
    end)
  end

  defp grant(c, owner) do
    case latest(c, owner) do
      %{"decision" => "give", "revision" => revision} = e when revision == c.revision -> e
      _ -> nil
    end
  end

  defp asked(c, owner),
    do:
      Enum.find(
        c.f.consents,
        &(&1["decision"] == "ask" and &1["owner"] == owner and &1["revision"] == c.revision)
      )

  defp pending(c, owner) do
    last =
      Enum.find(
        Enum.reverse(c.f.consents),
        &(&1["owner"] == owner and &1["decision"] in ~w(ask give decline))
      )

    if last && last["decision"] == "ask", do: last
  end

  def asks(id, owner) do
    rows =
      Scope.resident(id, fn ->
        Repo.all(
          from(f in MemoryFiling,
            where: f.resident_id == ^id and f.consents != [],
            select: map(f, [:number, :kind, :consents])
          )
        )
      end)

    for f <- rows, ask = pending(%{f: f}, owner), ask != nil do
      {:ok, at, _} = DateTime.from_iso8601(ask["at"])
      %{number: f.number, kind: f.kind, at: at, ref: "consent:#{f.number}:#{ask["revision"]}"}
    end
  end

  defp released(c) do
    grants = Enum.map(c.owners, &grant(c, &1))
    bodies = Enum.uniq(Enum.map(grants, fn e -> e && e["body"] end))

    case {c.blockers, bodies, c.revision} do
      {[], [body], _} when is_binary(body) -> {c, body}
      {_, _, 1} -> released(version(c.f, nil, :resident))
      _ -> nil
    end
  end

  def visible?(key) do
    case consented_filing(key) do
      nil -> false
      c -> not is_nil(released(c))
    end
  end

  def operator(key) do
    if c = consented_filing(key) do
      case released(c) do
        nil -> %{text: withheld(c)}
        {shown, body} -> %{text: statuses(shown), body: body}
      end
    end
  end

  defp withheld(c) do
    # An ask or decline changes no grant. A grant can fall outside the
    # current owner set even before the first unanimous release.
    last = Enum.find(Enum.reverse(c.f.consents), &(&1["decision"] in ~w(give withdraw)))
    displaced = Enum.any?(~w(resident witness) -- c.owners, &grant(c, &1))

    note =
      if c.blockers != [] or displaced or last["showing"] do
        "Withheld: the filing’s owners or classifications have changed since consent."
      end

    lines([statuses(c), note] -- [""])
  end

  defp consented_filing(nil), do: nil

  defp consented_filing(key) do
    with [id, number] <- String.split(key, ":"),
         {n, ""} <- Integer.parse(number),
         %MemoryFiling{} = f <- filing(id, n),
         true <- Enum.any?(f.consents, &(&1["decision"] == "give")),
         true <- caught_up?(f) do
      context(f, :resident)
    else
      _ -> nil
    end
  end

  # A withdrawal may already be recorded while the eventual projection
  # still has the previous grant. Fail closed for that entire interval.
  defp caught_up?(f) do
    stream = MemoryReportsRouter.__stream_prefix__() <> f.resident_id

    ledger =
      Commanded.aggregate_state(Module.concat([Oneiroi, Commanded]), MemoryReportLedger, stream)

    ledger.consents[f.number] == MapSet.new(f.consents, & &1["request"])
  end

  def state(f, viewer) do
    c = context(f, viewer)

    %{
      text: describe(c),
      can_give: ("witness" in c.owners or c.blockers != []) and is_nil(grant(c, "witness")),
      can_revoke: match?(%{"decision" => "give"}, latest(c, "witness")),
      can_decline: not is_nil(pending(c, "witness")),
      can_ask:
        f.filed_by == "witness" and ("resident" in c.owners or c.blockers != []) and
          is_nil(asked(c, "resident")) and is_nil(grant(c, "resident"))
    }
  end

  defp statuses(c) do
    Enum.map_join(c.owners, "\n", fn owner ->
      status =
        case latest(c, owner) do
          %{"decision" => "withdraw", "at" => at} -> "revoked on #{at}"
          %{"revision" => rev, "at" => at} when rev == c.revision -> "consented since #{at}"
          _ -> "outstanding"
        end

      "#{c.names[owner]} — #{status}"
    end)
  end

  defp describe(c) do
    addition =
      if c.addition && (c.blockers != [] or not Enum.all?(c.owners, &grant(c, &1))) do
        "Where it turned up needs separate consent.\nOriginal filing:\n" <>
          statuses(version(c.f, nil, :resident))
      end

    answers =
      for e <- c.f.consents, e["decision"] in ~w(ask decline) do
        verb = if e["decision"] == "ask", do: "was asked", else: "said no"
        "#{c.names[e["owner"]]} #{verb} on #{e["at"]}."
      end

    lines(
      [statuses(c), addition] ++
        c.blockers ++ answers ++ periods(c.f.consents, released(c) != nil)
    )
  end

  defp periods(entries, showing) do
    {past, start} = Enum.reduce(entries, {[], nil}, &period/2)

    case Enum.reverse(past, current_period(start, showing)) do
      [] -> []
      periods -> periods ++ [@dates]
    end
  end

  defp current_period(nil, true), do: ["Shown under the current classifications."]
  defp current_period(nil, _), do: []
  # The reading copy changes on decisions alone and cannot speak for the live count.
  defp current_period(at, :record), do: ["Shown at #{at}."]
  defp current_period(at, true), do: ["Shown since #{at}."]

  defp current_period(at, false),
    do: ["Shown from #{at}. Currently withheld because the owners or classifications changed."]

  defp period(%{"showing_before" => true, "at" => at} = entry, {past, nil}) do
    period = "Shown until #{at}. The start date was not kept."
    {[period | past], if(entry["showing"], do: at)}
  end

  defp period(%{"showing" => true, "at" => at}, {past, start}), do: {past, start || at}
  defp period(_, {_, nil} = state), do: state
  defp period(%{"at" => at}, {past, start}), do: {["Shown from #{start} to #{at}." | past], nil}
end
