defmodule Oneiroi.Xenia.Presence do
  @moduledoc """
  Presence on Substack (xenia#26 to #31, the ledger's service under the
  `influencer` plugin, `Oneiroi.Xenia.Influencer`): read the followed
  community like a resident, react like a reader, never like a growth
  machine.

  1. The follow list is the witness's handle's public subscriptions,
     fetched and checked against the count the profile claims, minus the
     mask he keeps (each exclusion dated, with its reason).
  2. A day's pass takes a random number of accounts, up to
     `XENIA_PRESENCE_ACCOUNTS_MAX`, from the cursor on, so every eligible
     account is reached in turn; it collects everything each posted
     since its last sample, ranked by likes ×1, comments ×2, restacks ×3.
  3. A random number off the top of the ranking is read, then a random
     number from below what was read, at random: each up to 10% of the
     pool or `XENIA_PRESENCE_CUT_MAX`, whichever is lower.
  4. The resident reads them whole and stages likes, comments and
     restacks, up to a random cap of 10% of the reads or the same max,
     which may go unmet; at most one interaction per account per day.
  5. The witness approves, asks for a revision or passes over each, with
     a comment if he likes; an approved one is released at a random
     instant within `XENIA_PRESENCE_RELEASE_MINUTES`, and the reader sends
     it from his own browser.

  Randomness is a design element: no stage's size is fixed.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Xenia.Commands
  alias Oneiroi.Xenia.Error
  alias Oneiroi.Xenia.PresenceRouter
  alias Oneiroi.Xenia.Store
  alias Oneiroi.Xenia.Substack

  @handle ~r/\A[a-z0-9][a-z0-9_-]{0,63}\z/
  @kinds ~w(like comment restack)

  # ---- settings ----

  @doc "The switch, the handle, when the follow list was last fetched and the count it was checked against."
  def settings(resident_id) do
    case Scope.resident(resident_id, fn -> Store.presence() end) do
      nil ->
        %{
          enabled: false,
          handle: nil,
          set_at: nil,
          follows_at: nil,
          visible: nil,
          cursor: nil,
          subscription_attested_at: nil,
          mask_attested_at: nil
        }

      p ->
        Map.take(p, [
          :enabled,
          :handle,
          :set_at,
          :follows_at,
          :visible,
          :cursor,
          :subscription_attested_at,
          :mask_attested_at
        ])
    end
  end

  @doc "The witness turns presence on or off and names the Substack handle whose subscriptions it reads."
  def set(resident_id, enabled, handle, %Actor{} = actor) do
    handle =
      handle |> to_string() |> String.trim() |> String.trim_leading("@") |> String.downcase()

    if Regex.match?(@handle, handle),
      do:
        %Commands.SetPresence{
          actor: actor,
          at: Clock.now(),
          id: resident_id,
          enabled: enabled == true,
          handle: handle
        }
        |> PresenceRouter.dispatch_sited()
        |> ok(),
      else: {:error, Error.new(:xenia_presence_invalid, :xenia_presence_handle_invalid)}
  end

  # ---- the follow list ----

  @doc """
  Fetches the handle's public subscriptions and records them, once the
  list's length matches the count the profile claims (the endpoint
  verified against itself on every fetch, not only the first).
  """
  def refresh_follows(resident_id, %Actor{} = actor) do
    with {:ok, handle} <- handle(resident_id),
         {:ok, profile} <- Substack.client().profile(handle),
         :ok <- verified(profile) do
      %Commands.RecordFollows{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        accounts:
          Enum.map(
            profile.accounts,
            &Map.take(&1, [:key, :name, :host, :publication_id, :author_id])
          ),
        visible: profile.visible
      }
      |> PresenceRouter.dispatch_sited()
      |> case do
        {:ok, _} -> {:ok, length(profile.accounts)}
        refused -> refused
      end
    end
  end

  defp handle(resident_id) do
    case settings(resident_id).handle do
      nil -> {:error, Error.new(:xenia_presence_invalid, :xenia_presence_no_handle)}
      handle -> {:ok, handle}
    end
  end

  defp verified(%{visible: visible, accounts: accounts})
       when is_integer(visible) and visible != length(accounts),
       do:
         {:error,
          Error.new(:xenia_presence_unverified, :xenia_presence_follows_count,
            listed: length(accounts),
            claimed: visible
          )}

  defp verified(_profile), do: :ok

  @doc "Every account on the list, followed or not, masked or not, with its last sample."
  def accounts(resident_id), do: Scope.resident(resident_id, fn -> Store.presence_accounts() end)

  @doc "The witness masks an account, with a one-line reason: it stays followed, and the rotation passes over it."
  def exclude(resident_id, key, reason, %Actor{} = actor),
    do:
      mask(%Commands.ExcludeAccount{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        key: key,
        note: reason
      })

  @doc "The witness lifts a mask, with a note."
  def include(resident_id, key, note, %Actor{} = actor),
    do:
      mask(%Commands.IncludeAccount{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        key: key,
        note: note
      })

  defp mask(command), do: command |> PresenceRouter.dispatch_sited() |> ok()

  @doc "The witness attests a precondition of enabling influencer (xenia#26): `subscription` or `mask`, with a note."
  def attest(resident_id, what, note, %Actor{} = actor),
    do:
      %Commands.AttestPresence{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        what: to_string(what),
        note: note
      }
      |> PresenceRouter.dispatch_sited()
      |> ok()

  # ---- the day's pass ----

  @doc "The pass of number `number`, or nil."
  def pass(resident_id, number),
    do: Scope.resident(resident_id, fn -> Store.presence_pass_number(number) end)

  @doc "The pass drawn on her local `day`, whichever task drew it, or nil."
  def pass_on(resident_id, day),
    do: Scope.resident(resident_id, fn -> Store.presence_pass(day) end)

  @doc "The pass an influencer task drew (xenia#30), or nil."
  def pass_of_task(_resident_id, nil), do: nil

  def pass_of_task(resident_id, task),
    do: Scope.resident(resident_id, fn -> Store.presence_pass_of_task(task) end)

  @doc "A pass's interactions, oldest first."
  def pass_interactions(resident_id, number),
    do: Scope.resident(resident_id, fn -> Store.presence_pass_interactions(number) end)

  @doc """
  Draws a pass for an influencer task (xenia#26, #30) on her local
  `day`: `{:ok, pass}` with its reads, or `:empty` when no account is
  eligible (nothing recorded) or the sample held nothing new to read (the
  draw recorded, the cursor moved on). The follow list is fetched again
  first; a fetch that fails or does not verify leaves the last list
  standing. `binding` is the task's `%{task: n, household: id}`.
  """
  def draw(resident_id, day, binding, %Actor{} = actor) do
    case pass_of_task(resident_id, binding[:task]) do
      nil ->
        _ = refresh_follows(resident_id, actor)
        sample(resident_id, day, binding, actor)

      pass ->
        {:error,
         Error.new(:xenia_presence_task_drawn, :xenia_presence_draw_task_drawn,
           task: binding[:task],
           pass: pass.number
         )}
    end
  end

  defp sample(resident_id, day, binding, actor) do
    eligible = eligible(resident_id)

    case eligible do
      [] ->
        :empty

      _ ->
        n = draw_up_to(min(Config.fetch!(:xenia, :presence_accounts_max), length(eligible)))
        accounts = from_cursor(eligible, settings(resident_id).cursor) |> Enum.take(n)
        pool = Enum.flat_map(accounts, &items(&1))
        reads = cuts(pool)
        cap = draw_up_to(min(max(div(length(reads), 10), 1), cut_max()))
        recorded = record(resident_id, day, binding, accounts, pool, reads, cap, actor)

        case {reads, recorded} do
          {[], {:ok, _pass}} -> :empty
          _other -> recorded
        end
    end
  end

  defp eligible(resident_id),
    do: for(a <- accounts(resident_id), a.followed and not a.excluded, do: a)

  # The traversal starts after the last account sampled and wraps, so
  # coverage is the cursor's, and only the count is random.
  @doc false
  def from_cursor(accounts, nil), do: accounts

  def from_cursor(accounts, cursor) do
    {before, rest} = Enum.split_with(accounts, &(&1.key <= cursor))
    rest ++ before
  end

  defp items(account) do
    since =
      account.last_sampled_at ||
        DateTime.add(Clock.now(), -Config.fetch!(:xenia, :presence_lookback_days) * 86_400)

    case Substack.client().items(account_map(account), since) do
      {:ok, items} -> Enum.map(items, &Map.put(&1, :score, score(&1)))
      {:error, _} -> []
    end
  end

  defp account_map(a),
    do: %{
      key: a.key,
      name: a.name,
      host: a.host,
      publication_id: a.publication_id,
      author_id: a.author_id
    }

  @doc "The inbound weight (his): likes 1, comments 2, restacks 3."
  def score(item), do: item.likes + 2 * item.comments + 3 * item.restacks

  # The ranked cut off the top; the serendipity cut at random from the
  # unread remainder below it, never the next slice of the same order.
  @doc false
  def cuts([]), do: []

  def cuts(pool) do
    ranked = Enum.sort_by(pool, &{-&1.score, -DateTime.to_unix(&1.at)})
    max = min(max(div(length(pool), 10), 1), cut_max())
    {top, rest} = Enum.split(ranked, draw_up_to(max))
    below = rest |> Enum.shuffle() |> Enum.take(draw_up_to(min(max, length(rest))))

    Enum.map(top, &Map.put(&1, :cut, "ranked")) ++
      Enum.map(below, &Map.put(&1, :cut, "serendipity"))
  end

  defp cut_max, do: Config.fetch!(:xenia, :presence_cut_max)

  # A uniform draw in 1..max (0 when max is 0): the caps keep the shape,
  # the draw keeps it from being a metronome. Tune the shape at setup.
  defp draw_up_to(max) when max < 1, do: 0
  defp draw_up_to(max), do: :rand.uniform(max)

  defp record(resident_id, day, binding, accounts, pool, reads, cap, actor) do
    ranked = Enum.count(reads, &(&1.cut == "ranked"))

    command = %Commands.DrawPass{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      day: day,
      accounts: Enum.map(accounts, & &1.key),
      pool: length(pool),
      ranked: ranked,
      serendipity: length(reads) - ranked,
      cap: cap,
      reads: Enum.map(reads, &read_entry/1),
      task: binding[:task],
      household: binding[:household]
    }

    with {:ok, _events} <- PresenceRouter.dispatch_sited(command) do
      pass = pass_on(resident_id, day)
      _ = render(resident_id, pass.number)
      {:ok, with_reads(resident_id, pass)}
    end
  end

  defp read_entry(item),
    do: %{
      key: item.key,
      kind: item.kind,
      account: item.account,
      title: item.title,
      url: item.url,
      at: DateTime.to_iso8601(item.at),
      likes: item.likes,
      comments: item.comments,
      restacks: item.restacks,
      score: item.score,
      cut: item.cut,
      excerpt: item.excerpt
    }

  @doc "A pass with its reads."
  def with_reads(resident_id, pass),
    do: %{
      pass: pass,
      reads: Scope.resident(resident_id, fn -> Store.presence_reads(pass.number) end)
    }

  # ---- the resident's ----

  @doc """
  The resident reads an item of a named pass whole (brain/bookmarks#3):
  its text, and the read recorded. `task`, when the caller knows it, must
  be the task the pass was drawn for.
  """
  def read(resident_id, pass, item, %Actor{} = actor, task \\ nil) do
    with {:ok, number} <- pass_number(pass),
         %Store.PresenceRead{} = row <-
           Scope.resident(resident_id, fn -> Store.presence_read(number, item) end) ||
             {:error, Error.new(:xenia_presence_not_drawn, :xenia_presence_read_row_absent)},
         {:ok, _} <-
           PresenceRouter.dispatch_sited(%Commands.ReadItem{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             pass: number,
             item: item,
             task: task
           }),
         {:ok, text} <- Substack.client().text(%{key: row.item, url: row.url}) do
      {:ok, %{read: row, text: text}}
    end
  end

  defp pass_number(n) when is_integer(n) and n > 0, do: {:ok, n}

  defp pass_number(n) when is_binary(n) do
    case Integer.parse(n) do
      {number, ""} when number > 0 -> {:ok, number}
      _bad -> pass_number(nil)
    end
  end

  defp pass_number(_none),
    do: {:error, Error.new(:xenia_presence_not_drawn, :xenia_presence_pass_unnamed)}

  @doc """
  The resident stages a like, a comment (with its words) or a restack for
  an item read in the named pass; `supersedes` revises one waiting, in its
  own pass.
  """
  def stage(resident_id, attrs, %Actor{} = actor) do
    kind = to_string(attrs[:kind] || "")
    pass = attrs[:pass]

    with true <- kind in @kinds or :kind,
         {:ok, number} <- pass_or_supersedes(pass, attrs[:supersedes]) do
      %Commands.StageInteraction{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        pass: number,
        task: attrs[:task],
        item: to_string(attrs[:item] || ""),
        kind: kind,
        text: if(kind == "comment", do: attrs[:text]),
        supersedes: attrs[:supersedes]
      }
      |> PresenceRouter.dispatch_sited()
      |> case do
        {:ok, [%{number: number, pass: p} | _]} ->
          _ = render(resident_id, p)
          {:ok, number}

        refused ->
          refused
      end
    else
      :kind -> {:error, Error.new(:xenia_presence_invalid, :xenia_presence_stage_kind_invalid)}
      refused -> refused
    end
  end

  # A revision may leave its pass to the one it supersedes.
  defp pass_or_supersedes(nil, n) when is_integer(n), do: {:ok, nil}
  defp pass_or_supersedes(pass, _supersedes), do: pass_number(pass)

  @doc "The platform records the pass's step done (xenia#28, #30): the events it wrote."
  def finish_pass(resident_id, number, task),
    do:
      dispatch(resident_id, %Commands.FinishPass{
        actor: Actor.platform(),
        at: Clock.now(),
        id: resident_id,
        pass: number,
        task: task
      })

  # ---- the review ----

  @doc """
  The witness decides an interaction: `approve` (released at a random
  instant within `XENIA_PRESENCE_RELEASE_MINUTES`), `revise` (with the
  comment that says how) or `pass`; a comment is his to add to any.
  `{:ok, events}`: the decision, and the day's close when it closed it.
  """
  def decide(resident_id, number, decision, comment, %Actor{} = actor) do
    release =
      if decision == "approve",
        do: DateTime.add(Clock.now(), release_after(), :second)

    dispatch(resident_id, %Commands.DecideInteraction{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      number: number,
      decision: decision,
      comment: comment,
      release_at: release
    })
  end

  @doc "\"Close the day; the rest don't go\" (xenia#28): his act; the events it wrote."
  def close_day(resident_id, pass, %Actor{} = actor),
    do:
      dispatch(resident_id, %Commands.CloseDay{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        pass: pass,
        note: "closed undecided"
      })

  @doc "A later step of the task bound to its pass (xenia#28, #29): `step` review or deliver."
  def open_step(resident_id, pass, task, step, act, gated),
    do:
      dispatch(resident_id, %Commands.OpenStep{
        actor: Actor.platform(),
        at: Clock.now(),
        id: resident_id,
        pass: pass,
        task: task,
        step: step,
        act: act,
        gated: gated
      })

  @doc "The platform's settlement of a task's day before its drop (xenia#31); safe to run again."
  def settle(resident_id, task, note),
    do:
      dispatch(resident_id, %Commands.SettleDay{
        actor: Actor.platform(),
        at: Clock.now(),
        id: resident_id,
        task: task,
        note: note
      })

  @doc "The night chain's passes from before the plugin, settled once as a dropped day is."
  def settle_legacy(resident_id),
    do:
      dispatch(resident_id, %Commands.SettleLegacy{
        actor: Actor.platform(),
        at: Clock.now(),
        id: resident_id,
        note: "drawn before influencer was a plugin; nothing carries over"
      })

  # At least five minutes, so a mistaken approval can be seen in time;
  # the rest of the window at random.
  defp release_after do
    window = max(Config.fetch!(:xenia, :presence_release_minutes) * 60 - 300, 1)
    300 + :rand.uniform(window)
  end

  @doc "Interactions by state (every one when nil), newest first, each with the item it answers."
  def interactions(resident_id, states \\ nil) do
    Scope.resident(resident_id, fn ->
      for i <- Store.presence_interactions(states),
          do: %{interaction: i, read: Store.presence_read(i.pass, i.item)}
    end)
  end

  @doc "The latest passes, newest first, with their reads."
  def passes(resident_id, limit) do
    Scope.resident(resident_id, fn ->
      for p <- Store.presence_passes(limit), do: %{pass: p, reads: Store.presence_reads(p.number)}
    end)
  end

  # ---- the reader's ----

  @doc """
  What the reader has to send now (xenia#27, #28): approved interactions
  whose release has come, in an open delivery's set, oldest release
  first; `task` narrows it to one task's. A claim left unsettled past
  the window is made uncertain first.
  """
  def due(resident_id, task \\ nil) do
    _ = sweep(resident_id)
    now = Clock.now()

    Scope.resident(resident_id, fn ->
      for i <- Store.presence_due(now, task),
          do: outgoing(%{interaction: i, read: Store.presence_read(i.pass, i.item)})
    end)
  end

  # What the reader needs to send it from the right origin: a post's
  # like and comment go from its publication's own page, a note's and
  # every restack from substack.com (the probe of 2026-11-15).
  defp outgoing(%{interaction: i, read: r}) do
    uri = URI.parse(r.url)
    {kind, id} = item_id(i.item)

    %{
      number: i.number,
      action: i.kind,
      target: kind,
      id: id,
      host: "#{uri.scheme}://#{uri.host}",
      url: r.url,
      text: i.text
    }
  end

  defp item_id("p-" <> id), do: {"post", String.to_integer(id)}
  defp item_id("c-" <> id), do: {"note", String.to_integer(id)}

  @doc "The reader claims an interaction before posting it (xenia#27), with its attempt token."
  def claim(resident_id, number, token, %Actor{} = actor, task \\ nil),
    do:
      %Commands.ClaimInteraction{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        token: token,
        task: task
      }
      |> PresenceRouter.dispatch_sited()
      |> done(resident_id)

  @doc "A claim settled as sent, with its address if there is one; the witness settles one nobody did."
  def mark_sent(resident_id, number, url, token, %Actor{} = actor),
    do:
      %Commands.MarkInteractionSent{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        url: url,
        token: token
      }
      |> PresenceRouter.dispatch_sited()
      |> done(resident_id)

  @doc "A claim settled as failed, and why; `posted` says whether anything reached Substack."
  def fail(resident_id, number, reason, posted, token, %Actor{} = actor),
    do:
      %Commands.FailInteraction{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        reason: reason,
        posted: posted,
        token: token
      }
      |> PresenceRouter.dispatch_sited()
      |> done(resident_id)

  @doc "His retry of a failure that reached nothing (xenia#27): approved again, a fresh release time."
  def retry(resident_id, number, note, %Actor{} = actor),
    do:
      %Commands.RetryInteraction{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        release_at: DateTime.add(Clock.now(), release_after(), :second),
        note: note || "retried"
      }
      |> PresenceRouter.dispatch_sited()
      |> done(resident_id)

  @doc "Claims left unsettled past XENIA_PRESENCE_UNCERTAIN_MINUTES go uncertain (xenia#27)."
  def sweep(resident_id) do
    minutes = Config.fetch!(:xenia, :presence_uncertain_minutes)

    %Commands.SweepUncertain{
      actor: Actor.platform(),
      at: Clock.now(),
      id: resident_id,
      before: DateTime.add(Clock.now(), -minutes * 60, :second)
    }
    |> PresenceRouter.dispatch_sited()
    |> ok()
  end

  defp done(result, resident_id) do
    case result do
      {:ok, events} ->
        _ = render_latest(resident_id)
        {:ok, events}

      refused ->
        refused
    end
  end

  defp dispatch(resident_id, command) do
    case PresenceRouter.dispatch_sited(command) do
      {:ok, events} ->
        _ = render_of(resident_id, events, command)
        {:ok, events}

      refused ->
        refused
    end
  end

  defp render_of(resident_id, events, command) do
    case Enum.find_value(events, &Map.get(&1, :pass)) || Map.get(command, :pass) do
      n when is_integer(n) -> render(resident_id, n)
      _none -> render_latest(resident_id)
    end
  end

  # ---- the repository (spec §6.10): each pass as a file she can read ----

  defp render_latest(resident_id) do
    case Scope.resident(resident_id, fn -> Store.presence_passes(1) end) do
      [pass] -> render(resident_id, pass.number)
      [] -> :ok
    end
  end

  defp render(resident_id, number) do
    {pass, reads, interactions} =
      Scope.resident(resident_id, fn ->
        pass = Store.presence_pass_number(number)
        reads = Store.presence_reads(number)
        mine = for i <- Store.presence_interactions(nil), i.pass == number, do: i
        {pass, reads, Enum.sort_by(mine, & &1.number)}
      end)

    # Written as the platform writes, as a route lands (xenia#19).
    Seshat.land(
      resident_id,
      "feeds/presence/#{pass.day}.md",
      page(pass, reads, interactions),
      Actor.new(:job, "xenia_presence")
    )
  end

  defp page(pass, reads, interactions) do
    """
    # Presence, #{pass.day}

    Pass #{pass.number}: #{length(pass.accounts)} accounts sampled (#{Enum.join(pass.accounts, ", ")}), #{pass.pool} items in the pool, #{pass.ranked} read off the top and #{pass.serendipity} from below, up to #{pass.cap} interactions.

    ## Read

    #{Enum.map_join(reads, "\n", &read_line/1)}

    ## Interactions

    #{if interactions == [], do: "None staged.", else: Enum.map_join(interactions, "\n", &interaction_line/1)}
    """
  end

  defp read_line(r) do
    title = r.title || "a note"
    read = if r.read_at, do: "read", else: "not read"

    "- #{r.item} (#{r.cut}, #{r.account}): [#{title}](#{r.url}) · #{r.likes} likes, #{r.comments} comments, #{r.restacks} restacks · #{read}"
  end

  defp interaction_line(i) do
    words = if i.text, do: ": \"#{i.text}\"", else: ""
    comment = if i.comment, do: " (his comment: #{i.comment})", else: ""
    "- ##{i.number} #{i.kind} on #{i.item} (#{i.account})#{words} · #{i.state}#{comment}"
  end

  # ---- dispatch ----

  defp ok({:ok, _events}), do: :ok
  defp ok(other), do: other
end
