defmodule Oneiroi.Sunna.Queue.Records do
  @moduledoc """
  Work's Records (client#35) as the house queue reads it: each task's
  records grouped by slot, what is operative first and its superseded
  pins beneath, with the assignee filter and the task picker combining;
  and the tasks a document is being worked on in now, for the threads
  of a work document (seshat#129).

  A record is one document of a task, keyed as sunna#108 keys a document
  (its path without the pin), or a slot not yet filled. Its group is its
  slot or role: `design` the proposal under review, `pr` the pull request
  and implementation, anything else supporting. Review evidence is read
  apart: each review step's document at the pin it decided on, with its
  decision (a reading of client#35).

  Rows are read under the platform scope by name (gaia#17's rule); the
  caller has already checked the household is the reader's.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Store.Queue, as: S

  @groups ~w(proposal review_evidence pr supporting)
  @live ~w(ready active)
  # The history lines that record a pin a step decided or finished on.
  @pinned ["done", "decided", "pr attached", "merged by the platform"]
  @decisions ~w(decided waived)

  @doc """
  Each task's records (client#35): `filter` holds `task`, one task's
  number or nil for every open one, and `who`, a member whose ready or
  active steps in a task's open layer a record must be under, a
  resident's Claude Code's counting as hers, or nil for everyone; the
  two combine. With `who`, a task none of whose records match is left
  out. `may_move` says the viewer may add, change and detach the task's
  documents (sunna#91): its owner, a witness, or the holder of one of
  its activities, while it is open.
  """
  def records(household_id, filter, viewer) do
    who = member(filter[:who])

    Scope.platform(fn ->
      tasks = tasks(household_id, filter[:task])
      numbers = Enum.map(tasks, & &1.number)
      acts = group(household_id, numbers, S.Activity, [:layer, :position])
      history = group(household_id, numbers, S.History, [:at, :id])
      docs = group(household_id, numbers, S.Document, [:attached_at])

      for t <- tasks,
          groups =
            groups(Map.get(acts, t.number, []), Map.get(history, t.number, []), docs[t.number]),
          groups = narrow(groups, who),
          is_nil(who) or groups != [] do
        %{
          number: t.number,
          title: t.title,
          owner: t.owner,
          labels: t.labels,
          priority: t.priority,
          mark: t.mark,
          earlier: earlier(Map.get(history, t.number, [])),
          may_move: may_move?(t, Map.get(acts, t.number, []), viewer),
          groups: groups
        }
      end
    end)
  end

  @doc """
  The open tasks with a ready or active step on a document (seshat#129):
  its artifact that document, at any pin, keyed as sunna#108 keys it, or
  `slot:<name>` for a slot not yet filled. Each `%{number, title,
  project}`, by number.
  """
  def working_on(household_id, document) do
    key = key(to_string(document))
    bare = String.replace_suffix(key, ".md", "")

    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          join: t in S.Task,
          on: t.household_id == a.household_id and t.number == a.task,
          where:
            a.household_id == ^household_id and t.status == "open" and is_nil(t.archived_at) and
              a.view in ^@live and
              (a.artifact in ^[key, bare] or like(a.artifact, ^(key <> "@%")) or
                 like(a.artifact, ^(bare <> "@%"))),
          distinct: true,
          order_by: t.number,
          select: %{number: t.number, title: t.title, project: t.project}
        )
      )
    end)
  end

  # ---- reading ----

  defp tasks(household_id, number) when is_integer(number),
    do:
      Repo.all(
        from(t in S.Task,
          where: t.household_id == ^household_id and t.number == ^number and is_nil(t.archived_at)
        )
      )

  defp tasks(household_id, _every),
    do:
      Repo.all(
        from(t in S.Task,
          where: t.household_id == ^household_id and t.status == "open" and is_nil(t.archived_at),
          order_by: t.number
        )
      )

  defp group(_household_id, [], _schema, _order), do: %{}

  defp group(household_id, numbers, schema, order) do
    from(r in schema,
      where: r.household_id == ^household_id and r.task in ^numbers,
      order_by: ^order
    )
    |> Repo.all()
    |> Enum.group_by(& &1.task)
  end

  # ---- one task's records ----

  # Keep the same attributed lines as the task page, separately from
  # the pins eligible to supply the current outcome's operative record.
  defp earlier(history) do
    history
    |> Reads.annotate_outcomes()
    |> Enum.reverse()
    |> Enum.drop_while(&(&1.what != "outcome changed"))
    |> Enum.reverse()
    |> Enum.map(&Map.take(&1, ~w(act_id what outcome pin note actor_kind actor_id at)a))
  end

  defp groups(acts, history, docs) do
    history =
      history
      |> Enum.reverse()
      |> Enum.take_while(&(&1.what != "outcome changed"))
      |> Enum.reverse()

    frozen = Reads.frozen(acts)
    worked = worked(acts)
    attached = attached(docs || [])

    records =
      (worked ++ attached)
      |> Enum.group_by(& &1.key)
      |> Enum.map(fn {key, [first | _] = all} ->
        {first.order, merge(key, all)}
      end)
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map(&elem(&1, 1))

    plain =
      for r <- records do
        on = Enum.filter(acts, &(record_key(&1.artifact) == r.key))
        {group_of(r), record(r, on, history, frozen)}
      end

    evidence =
      for r <- records,
          reviews = Enum.filter(acts, &(&1.type == "review" and record_key(&1.artifact) == r.key)),
          e = evidence(r, reviews, history),
          do: {"review_evidence", e}

    entries = plain ++ evidence

    for g <- @groups,
        rs = for({^g, rec} <- entries, do: rec),
        rs != [],
        do: %{group: g, records: rs}
  end

  # What its activities work on, in their order: a filled slot or a
  # document under its key, an unfilled slot as `slot:<name>`.
  defp worked(acts) do
    for {a, i} <- Enum.with_index(acts), key = record_key(a.artifact), key != nil do
      %{
        key: key,
        order: {0, i},
        slot: a.slot || slot_name(a.artifact),
        role: a.slot || slot_name(a.artifact) || "worked on",
        citation: citation(a.artifact),
        attached: false
      }
    end
  end

  defp attached(docs) do
    for {d, i} <- Enum.with_index(docs) do
      %{key: d.key, order: {1, i}, slot: nil, role: d.role, citation: d.citation, attached: true}
    end
  end

  # One record from its sightings: its slot from the first naming one,
  # attached when any is.
  defp merge(key, all) do
    %{
      key: key,
      slot: Enum.find_value(all, & &1.slot),
      role: Enum.find_value(all, & &1.role),
      citation: Enum.find_value(all, & &1.citation),
      attached: Enum.any?(all, & &1.attached)
    }
  end

  defp group_of(%{slot: "design"}), do: "proposal"
  defp group_of(%{slot: "pr"}), do: "pr"
  defp group_of(%{slot: nil, role: "design"}), do: "proposal"
  defp group_of(%{slot: nil, role: "pr"}), do: "pr"
  defp group_of(_record), do: "supporting"

  # A record with what is operative and what it superseded (client#35).
  defp record(r, on, history, frozen) do
    ids = MapSet.new(on, & &1.act_id)

    pins =
      for h <- history,
          h.act_id in ids,
          h.what in @pinned,
          is_binary(h.pin),
          do: h

    operative = operative(r, on, pins, frozen)

    %{
      key: r.key,
      slot: r.slot,
      role: r.role,
      operative: operative,
      superseded: superseded(base(r), Enum.map(pins, & &1.pin), operative.pin),
      attached: r.attached,
      matched_by: matched(on)
    }
  end

  # What is operative now: an approved behavior proposal's frozen pin
  # (sunna#152); else the pin the task's open step on it points at (its
  # citation's pin, or the last pin recorded on it, the head it reads);
  # else the pin its latest decided or finished step recorded; else its
  # current pin (a reading of client#35), none when it names none.
  defp operative(r, on, pins, frozen) do
    open = Enum.find(on, &(&1.view in @live))
    last = List.last(pins)

    cond do
      frozen && record_key(frozen.artifact) == r.key ->
        at(r, frozen.pin, "the approved proposal, frozen at #{frozen.act} (sunna#152)")

      open != nil ->
        at(r, pin(open.artifact) || (last && last.pin), "#{open.act_id} is #{open.view} on it")

      last != nil ->
        at(r, last.pin, said(last))

      true ->
        at(r, pin(r.citation), "its current pin: no step has decided on it")
    end
  end

  defp said(%{what: "decided", outcome: o, act_id: act}), do: "#{act} decided: #{o}"
  defp said(%{what: what, act_id: act}), do: "#{act} #{what}"

  defp at(r, pin, why), do: %{citation: cite(base(r), pin), pin: pin, why: why}

  # The pins before the operative one, newest first, each superseded by
  # the pin after it, the newest by the operative pin (or the head).
  defp superseded(base, pins, operative) do
    sequence =
      pins
      |> Enum.reverse()
      |> Enum.uniq()
      |> Enum.reverse()
      |> Enum.reject(&(&1 == operative))

    sequence
    |> Enum.zip(tl(sequence ++ [operative || "the head"]))
    |> Enum.map(fn {pin, next} ->
      %{citation: cite(base, pin), pin: pin, superseded_by: next}
    end)
    |> Enum.reverse()
  end

  # Review evidence (a reading of client#35): a reviewed record's review
  # decisions, the latest operative and the earlier pins beneath; nil for
  # a record no review has decided on.
  defp evidence(r, reviews, history) do
    ids = MapSet.new(reviews, & &1.act_id)
    decided = for h <- history, h.act_id in ids, h.what in @decisions, do: h

    case List.last(decided) do
      nil ->
        nil

      last ->
        %{
          key: r.key,
          slot: r.slot,
          role: "review",
          operative: %{
            citation: cite(base(r), last.pin),
            pin: last.pin,
            why: "#{last.act_id} #{last.outcome || last.what}"
          },
          superseded:
            superseded(
              base(r),
              decided |> Enum.drop(-1) |> Enum.map(& &1.pin) |> Enum.filter(&is_binary/1),
              last.pin
            ),
          attached: false,
          matched_by: matched(reviews)
        }
    end
  end

  # Who a record is under now (client#35): the holders of its ready or
  # active steps, a resident's Claude Code counted as her.
  defp matched(on) do
    for a <- on,
        a.view in @live,
        is_binary(a.assignee),
        uniq: true,
        do: Reads.member_of(a.assignee)
  end

  defp narrow(groups, nil), do: groups

  defp narrow(groups, who) do
    for g <- groups,
        rs = Enum.filter(g.records, &(who in &1.matched_by)),
        rs != [],
        do: %{g | records: rs}
  end

  defp member(nil), do: nil
  defp member(who), do: Reads.member_of(who)

  # sunna#91's own rule, as the move checks it.
  defp may_move?(%{status: "open"} = t, acts, viewer) do
    me = Household.me(viewer)

    match?(%{kind: :witness}, viewer) or (is_binary(me) and me == t.owner) or
      (is_binary(me) and Enum.any?(acts, &(&1.assignee == me)))
  end

  defp may_move?(_closed, _acts, _viewer), do: false

  # ---- citations ----

  defp record_key(nil), do: nil
  defp record_key("slot:" <> _ = slot), do: slot
  defp record_key(citation), do: Household.doc_key(citation)

  defp key("slot:" <> _ = slot), do: slot
  defp key(citation), do: Household.doc_key(citation)

  defp slot_name("slot:" <> name), do: name
  defp slot_name(_other), do: nil

  defp citation("slot:" <> _), do: nil
  defp citation(c), do: c

  defp pin(nil), do: nil

  defp pin(citation) do
    case String.split(citation, "@", parts: 2) do
      [_path, pin] when pin != "" -> pin
      _none -> nil
    end
  end

  # The citation as written, without its pin; the key for an unfilled
  # slot.
  defp base(%{citation: nil, key: key}), do: key
  defp base(%{citation: c}), do: c |> String.split("@", parts: 2) |> hd()

  defp cite(base, nil), do: base
  defp cite(base, pin), do: base <> "@" <> pin
end
