defmodule Oneiroi.Xenia.Projectors.Presence do
  @moduledoc """
  Folds the presence stream (xenia#26): the switch, the follow list
  (accounts gone from a new fetch kept and marked unfollowed, so their
  history stays), the mask, each pass with its reads and the cursor it
  leaves, and every interaction's way to being sent.
  """
  use Oneiroi.Projection, name: "xenia_presence"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Xenia.Events

  alias Oneiroi.Xenia.Store.{
    Presence,
    PresenceAccount,
    PresenceInteraction,
    PresencePass,
    PresenceRead
  }

  fold(%Events.PresenceSet{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :presence,
      %Presence{resident_id: e.id, enabled: e.enabled, handle: e.handle, set_at: e.at},
      on_conflict: {:replace, [:enabled, :handle, :set_at]},
      conflict_target: [:resident_id]
    )
  end)

  fold(%Events.FollowsRecorded{} = e, _metadata, fn multi ->
    accounts = Enum.map(e.accounts, &string_keyed/1)
    keys = Enum.map(accounts, & &1["key"])

    rows =
      for a <- accounts do
        %{
          resident_id: e.id,
          key: a["key"],
          name: a["name"],
          host: a["host"],
          publication_id: a["publication_id"],
          author_id: a["author_id"],
          first_seen_at: e.at,
          followed: true
        }
      end

    multi
    |> Multi.insert(
      :presence,
      %Presence{resident_id: e.id, follows_at: e.at, visible: e.visible},
      on_conflict: {:replace, [:follows_at, :visible]},
      conflict_target: [:resident_id]
    )
    |> Multi.insert_all(:accounts, PresenceAccount, rows,
      on_conflict: {:replace, [:name, :host, :publication_id, :author_id, :followed]},
      conflict_target: [:resident_id, :key]
    )
    |> Multi.update_all(
      :unfollowed,
      from(a in PresenceAccount, where: a.resident_id == ^e.id and a.key not in ^keys),
      set: [followed: false]
    )
  end)

  fold(%Events.AccountExcluded{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :account,
      from(a in PresenceAccount, where: a.resident_id == ^e.id and a.key == ^e.key),
      set: [excluded: true, excluded_at: e.at, reason: e.note]
    )
  end)

  fold(%Events.AccountIncluded{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :account,
      from(a in PresenceAccount, where: a.resident_id == ^e.id and a.key == ^e.key),
      set: [excluded: false, excluded_at: nil, reason: nil]
    )
  end)

  fold(%Events.PassDrawn{} = e, _metadata, fn multi ->
    accounts = Enum.map(e.accounts, &to_string/1)

    reads =
      for r <- Enum.map(e.reads, &string_keyed/1) do
        %{
          resident_id: e.id,
          pass: e.number,
          item: r["key"],
          account: r["account"],
          kind: r["kind"],
          title: r["title"],
          url: r["url"],
          published_at: instant(r["at"]),
          likes: r["likes"] || 0,
          comments: r["comments"] || 0,
          restacks: r["restacks"] || 0,
          score: r["score"] || 0,
          cut: r["cut"],
          excerpt: r["excerpt"]
        }
      end

    multi
    |> Multi.insert(
      :pass,
      %PresencePass{
        resident_id: e.id,
        number: e.number,
        day: e.day,
        accounts: accounts,
        pool: e.pool,
        ranked: e.ranked,
        serendipity: e.serendipity,
        cap: e.cap,
        drawn_at: e.at,
        task: e.task,
        household: e.household
      },
      on_conflict: :nothing
    )
    |> Multi.insert_all(:reads, PresenceRead, reads, on_conflict: :nothing)
    |> Multi.update_all(
      :sampled,
      from(a in PresenceAccount, where: a.resident_id == ^e.id and a.key in ^accounts),
      set: [last_sampled_at: e.at]
    )
    |> Multi.insert(
      :cursor,
      %Presence{resident_id: e.id, cursor: List.last(accounts)},
      on_conflict: {:replace, [:cursor]},
      conflict_target: [:resident_id]
    )
  end)

  fold(%Events.ItemRead{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :read,
      from(r in PresenceRead,
        where: r.resident_id == ^e.id and r.pass == ^e.pass and r.item == ^e.item
      ),
      set: [read_at: e.at]
    )
  end)

  fold(%Events.InteractionStaged{} = e, _metadata, fn multi ->
    multi =
      Multi.insert(
        multi,
        :interaction,
        %PresenceInteraction{
          resident_id: e.id,
          number: e.number,
          pass: e.pass,
          item: e.item,
          account: e.account,
          kind: e.kind,
          text: e.text,
          supersedes: e.supersedes,
          state: "staged",
          staged_at: e.at
        },
        on_conflict: :nothing
      )

    if e.supersedes,
      do:
        Multi.update_all(
          multi,
          :superseded,
          interaction(e.id, e.supersedes),
          set: [state: "superseded", superseded_by: e.number]
        ),
      else: multi
  end)

  fold(%Events.InteractionDecided{} = e, _metadata, fn multi ->
    state =
      case e.decision do
        "approve" -> "approved"
        "revise" -> "revise"
        _pass -> "passed"
      end

    Multi.update_all(multi, :decided, interaction(e.id, e.number),
      set: [state: state, comment: e.comment, release_at: e.release_at, decided_at: e.at]
    )
  end)

  fold(%Events.InteractionSent{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :sent, interaction(e.id, e.number),
      set: [state: "sent", url: e.url, sent_at: e.at]
    )
  end)

  fold(%Events.InteractionFailed{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :failed, interaction(e.id, e.number),
      set: [state: "failed", reason: e.reason, posted: e.posted, sent_at: e.at]
    )
  end)

  # ---- influencer (xenia#26 to #31) ----

  fold(%Events.PresenceAttested{} = e, _metadata, fn multi ->
    field = if e.what == "mask", do: :mask_attested_at, else: :subscription_attested_at

    Multi.insert(
      multi,
      :presence,
      struct(Presence, [{:resident_id, e.id}, {field, e.at}]),
      on_conflict: {:replace, [field]},
      conflict_target: [:resident_id]
    )
  end)

  fold(%Events.PassStepDone{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :done, pass(e.id, e.pass), set: [done_at: e.at])
  end)

  fold(%Events.DayClosed{} = e, _metadata, fn multi ->
    set = Enum.map(e.set, &to_integer/1)

    multi
    |> Multi.update_all(:closed, pass(e.id, e.pass), set: [closed_at: e.at, closed_by: e.by])
    |> Multi.update_all(
      :in_set,
      from(i in PresenceInteraction,
        where: i.resident_id == ^e.id and i.pass == ^e.pass and i.number in ^set
      ),
      set: [in_set: true]
    )
  end)

  fold(%Events.InteractionsPassed{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :passed, interactions(e.id, e.numbers),
      set: [state: "passed", reason: e.note, decided_at: e.at]
    )
  end)

  fold(%Events.DaySettled{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(:undecided, interactions(e.id, e.undecided),
      set: [state: "passed", reason: "task ended, undecided", decided_at: e.at]
    )
    |> Multi.update_all(:not_sent, interactions(e.id, e.not_sent),
      set: [state: "not_sent", reason: "task ended, not sent"]
    )
    |> Multi.update_all(:settled, pass(e.id, e.pass), set: [settled_at: e.at])
  end)

  fold(%Events.StepOpened{} = e, _metadata, fn multi ->
    set =
      if e.step == "review",
        do: [review_act: e.act],
        else: [deliver_act: e.act, gated: e.gated]

    Multi.update_all(multi, :step, pass(e.id, e.pass), set: set)
  end)

  fold(%Events.InteractionClaimed{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :claimed, interaction(e.id, e.number),
      set: [state: "sending", token: e.token, claimed_at: e.at]
    )
  end)

  fold(%Events.InteractionUncertain{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :uncertain, interaction(e.id, e.number), set: [state: "uncertain"])
  end)

  fold(%Events.InteractionRetried{} = e, _metadata, fn multi ->
    Multi.update_all(multi, :retried, interaction(e.id, e.number),
      set: [state: "approved", release_at: e.release_at, token: nil, posted: nil, reason: nil]
    )
  end)

  defp pass(id, number),
    do: from(p in PresencePass, where: p.resident_id == ^id and p.number == ^number)

  defp interactions(id, numbers) do
    numbers = Enum.map(numbers, &to_integer/1)
    from(i in PresenceInteraction, where: i.resident_id == ^id and i.number in ^numbers)
  end

  defp to_integer(n) when is_integer(n), do: n
  defp to_integer(n) when is_binary(n), do: String.to_integer(n)

  defp interaction(id, number),
    do: from(i in PresenceInteraction, where: i.resident_id == ^id and i.number == ^number)

  defp string_keyed(map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)

  defp instant(%DateTime{} = at), do: at

  defp instant(text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> at
      _bad -> nil
    end
  end

  defp instant(_none), do: nil
end
