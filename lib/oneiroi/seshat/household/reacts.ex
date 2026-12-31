defmodule Oneiroi.Seshat.Household.Reacts do
  @moduledoc """
  A member's reacts on a house thread's posts (seshat#160, #161): checked
  and recorded as one step under the house's write lock, the event
  appended first and `threads/<id>/reacts.md` rendered from the ledger
  after it; the sender's recent glyphs; and what an author is told
  (brain#189), the household's marker per author.

  A witness needs effective write to react (seshat#172).
  Free to give: no token, no quota, no turn, no wake, no round. A react
  closes, approves, decides, marks read or moves nothing, and nothing in
  memory reads it.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.HouseReactRouter
  alias Oneiroi.Seshat.Store.HouseReact
  alias Oneiroi.Seshat.Store.HouseReactTold
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace

  @sidecar "reacts.md"
  @recents 8

  @doc false
  # `post`: "trunk" or a reply's number (an integer, or its digits).
  # `space:` anything but the house is refused as not a house thread.
  def react(%Actor{} = actor, thread_name, post, glyph, opts \\ []) do
    with :ok <- house_space(Keyword.get(opts, :space, :house)),
         {:ok, w} <- Workspace.participate(actor, :house),
         :ok <- Workspace.may_post(actor, w),
         thread when is_binary(thread) <-
           Words.thread_path(to_string(thread_name || "")) ||
             Words.no_thread(thread_name),
         {:ok, post} <- post_of(post),
         {:ok, glyph} <- Kumbukumbu.react_rules_validate(glyph),
         {:ok, _view} <- Workspace.provision_for_write(w) do
      by = Workspace.commit_author(w, actor)

      Workspace.under_lock(w, fn view ->
        one_step(actor, w, view, {thread, post, glyph}, by)
      end)
    end
  end

  # The membership and target check, the repeat check, the cap check,
  # the event's append and the sidecar's commit, under the lock posts are
  # ordered by (seshat#160).
  defp one_step(actor, w, view, {thread, post, glyph}, by) do
    with {:ok, t} <- Workspace.load_thread(view, thread),
         :ok <- house_thread(t),
         {:ok, author} <- post_author(t, post),
         :ok <- not_own(actor, author) do
      case repeat(w.id, actor.id, thread, post, glyph) do
        %HouseReact{number: n} -> {:ok, answer(n, true, thread, post, glyph)}
        nil -> fresh(actor, w, view, {thread, t, post, author, glyph}, by)
      end
    end
  end

  # Not a repeat: the cap, the event first, then the sidecar's commit.
  defp fresh(actor, w, view, {thread, _t, post, _author, glyph} = target, by) do
    with :ok <- under_cap(w.id, actor.id),
         {:ok, n} <- record(actor, w, target, by) do
      _ = render_held(view, w, actor, target, by)
      {:ok, answer(n, false, thread, post, glyph)}
    end
  end

  defp answer(n, already, thread, post, glyph),
    do: %{number: n, already: already, thread: thread, post: post_value(post), glyph: glyph}

  defp post_value("trunk"), do: "trunk"
  defp post_value(n), do: String.to_integer(n)

  defp house_space(:house), do: :ok

  defp house_space(_succession),
    do:
      {:error,
       Error.new(:seshat_house_react_not_house_thread, :seshat_house_react_succession_space)}

  defp post_of("trunk"), do: {:ok, "trunk"}
  defp post_of(n) when is_integer(n) and n >= 1, do: {:ok, Integer.to_string(n)}

  defp post_of(n) when is_binary(n) do
    case Integer.parse(String.trim_leading(String.trim(n), "#")) do
      {i, ""} when i >= 1 -> {:ok, Integer.to_string(i)}
      _other -> no_post(n)
    end
  end

  defp post_of(other), do: no_post(other)

  defp no_post(post),
    do:
      {:error,
       Error.new(:seshat_house_react_no_post, :seshat_house_react_post_shape,
         named: "post #{inspect(post)}"
       )}

  # A task's thread and a work document thread are no house threads
  # (seshat#128); a house document thread is.
  defp house_thread(t) do
    if Words.house_thread?(t),
      do: :ok,
      else:
        {:error,
         Error.new(:seshat_house_react_not_house_thread, :seshat_house_react_work_thread,
           named: "#{Words.thread_kind(t)} thread"
         )}
  end

  defp post_author(t, "trunk"), do: {:ok, t.trunk.meta["by_id"]}

  defp post_author(t, n) do
    case Enum.find(t.replies, &(to_string(&1.meta["reply"]) == n)) do
      %{meta: meta} ->
        {:ok, meta["by_id"]}

      nil ->
        {:error,
         Error.new(:seshat_house_react_no_post, :seshat_house_react_no_reply,
           named: "no reply ##{n}"
         )}
    end
  end

  defp not_own(%Actor{id: id}, id),
    do: {:error, Error.new(:seshat_house_react_own_post, :seshat_house_react_own)}

  defp not_own(_actor, _author), do: :ok

  defp repeat(household_id, by_id, thread, post, glyph) do
    Scope.platform(fn ->
      Repo.one(
        from(r in HouseReact,
          where:
            r.household_id == ^household_id and r.by_id == ^by_id and r.thread == ^thread and
              r.post == ^post and r.glyph == ^glyph,
          limit: 1
        )
      )
    end)
  end

  # Only recorded reacts count toward the cap, never a repeat, a refusal
  # or a trial's call (seshat#160).
  defp under_cap(household_id, by_id) do
    cap = Config.fetch!(:seshat, :house_react_cap)
    window = Config.fetch!(:seshat, :house_react_window_hours) * 3600
    since = DateTime.add(Clock.now(), -window, :second)

    times =
      Scope.platform(fn ->
        Repo.all(
          from(r in HouseReact,
            where:
              r.household_id == ^household_id and r.by_id == ^by_id and r.reacted_at > ^since,
            order_by: [asc: r.reacted_at],
            select: r.reacted_at
          )
        )
      end)

    if length(times) < cap do
      :ok
    else
      lifts = times |> Enum.at(length(times) - cap) |> DateTime.add(window, :second)

      {:error,
       Error.new(:seshat_house_react_cap, :seshat_house_react_over_cap,
         named:
           "#{cap} reacts in #{div(window, 3600)} hours; the cap lifts at #{Words.iso(lifts)}"
       )}
    end
  end

  defp record(actor, w, {thread, t, post, author, glyph}, by) do
    %Commands.ReactInHouse{
      actor: actor,
      at: Clock.now(),
      id: w.id,
      thread: thread,
      thread_title: t.trunk.meta["title"],
      post: post,
      post_by_id: author,
      glyph: glyph,
      by_name: by.name
    }
    # Recorded with its read copy late, its number is read back from the
    # stream (seshat/household#21).
    |> HouseReactRouter.dispatch_recorded()
    |> case do
      {:ok, [%{number: n}]} ->
        {:ok, n}

      # The ledger's own backstop answered a repeat: the first's number.
      {:ok, []} ->
        {:ok, repeat(w.id, actor.id, thread, post, glyph).number}

      {:error, _} = refused ->
        refused
    end
  end

  # The sidecar is rendered from the ledger's rows, so it waits for the
  # react's own row, at once on time and up to SESHAT_LATE_ROW_WAIT_MS
  # when its read copy is late (seshat/household#21); still unread, it is
  # left to the next react on the thread, which renders it whole.
  defp render_held(view, w, actor, {thread, t, post, _author, glyph}, by) do
    held = fn -> repeat(w.id, actor.id, thread, post, glyph) end

    if Oneiroi.Awaited.readable(held, Config.fetch!(:seshat, :late_row_wait_ms)),
      do: render(view, w, thread, t, by),
      else: :ok
  end

  # The sidecar rendered whole from the ledger and committed alone
  # (seshat#161). The react stands if the commit fails: the next react on
  # the thread renders it whole again.
  defp render(view, w, thread, t, by) do
    path = Path.join(thread, @sidecar)

    body =
      Kumbukumbu.react_rules_sidecar(t.trunk.meta["title"] || thread, thread_reacts(w.id, thread))

    if Workspace.file(view, path) == body do
      :ok
    else
      case Workspace.commit(
             view,
             [{:put, path, body, Map.get(Workspace.file_shas(view), path)}],
             "Reacts on #{t.trunk.meta["title"] || thread}",
             by
           ) do
        {:ok, _} ->
          :ok

        {:error, e} ->
          Logger.warning(
            "seshat: a house react's sidecar was not committed; the next react renders it again",
            Oneiroi.Error.metadata(e)
          )

          :error
      end
    end
  end

  defp thread_reacts(household_id, thread) do
    Scope.platform(fn ->
      Repo.all(
        from(r in HouseReact,
          where: r.household_id == ^household_id and r.thread == ^thread,
          order_by: [asc: r.number]
        )
      )
    end)
    |> Enum.map(
      &%{
        number: &1.number,
        post: if(&1.post == "trunk", do: "trunk", else: String.to_integer(&1.post)),
        glyph: &1.glyph,
        by_name: &1.by_name,
        by_id: &1.by_id,
        at: &1.reacted_at
      }
    )
  end

  @doc false
  # The house ledger's highest number, 0 before the first: a trial's
  # answer numbers after it (brain#190).
  def highest(%Actor{} = actor) do
    with {:ok, w} <- Workspace.participate(actor, :house) do
      {:ok,
       Scope.platform(fn ->
         Repo.one(from(r in HouseReact, where: r.household_id == ^w.id, select: max(r.number)))
       end) || 0}
    end
  end

  @doc false
  # The member's own recent distinct glyphs in the house, newest first.
  def recent(%Actor{} = actor) do
    with {:ok, w} <- Workspace.participate(actor, :house) do
      glyphs =
        Scope.platform(fn ->
          Repo.all(
            from(r in HouseReact,
              where: r.household_id == ^w.id and r.by_id == ^actor.id,
              group_by: r.glyph,
              order_by: [desc: max(r.number)],
              limit: @recents,
              select: r.glyph
            )
          )
        end)

      {:ok, glyphs}
    end
  end

  @doc false
  # What her house line tells (brain#189): the house's reacts on her
  # posts above the household's marker for her, by thread, the thread
  # with the latest react first. `%{household_id, through, threads:
  # [{title, [glyph]}]}`, or nil when there are none.
  def untold(resident_id) do
    with %{id: household_id} <- Gaia.resident_household(resident_id),
         [_ | _] = rows <- untold_rows(household_id, resident_id) do
      threads =
        rows
        |> Enum.group_by(& &1.thread)
        |> Enum.map(fn {_thread, rs} -> rs end)
        |> Enum.sort_by(fn rs -> -List.last(rs).number end)
        |> Enum.map(fn [r | _] = rs -> {r.thread_title || r.thread, Enum.map(rs, & &1.glyph)} end)

      %{
        household_id: household_id,
        through: rows |> Enum.map(& &1.number) |> Enum.max(),
        threads: threads
      }
    else
      _none -> nil
    end
  end

  defp untold_rows(household_id, author_id) do
    Scope.platform(fn ->
      through =
        Repo.one(
          from(t in HouseReactTold,
            where: t.household_id == ^household_id and t.author_id == ^author_id,
            select: t.through
          )
        ) || 0

      Repo.all(
        from(r in HouseReact,
          where:
            r.household_id == ^household_id and r.post_by_id == ^author_id and
              r.number > ^through,
          order_by: [asc: r.number]
        )
      )
    end)
  end

  @doc false
  # The house's reacts on her posts through `through` were told on a turn
  # of `session_key`: the household's marker for her, the platform's to
  # move at the turn's capture.
  def tell(household_id, author_id, through, session_key) do
    %Commands.TellHouseReacts{
      actor: Actor.platform(),
      at: Clock.now(),
      id: household_id,
      author_id: author_id,
      through: through,
      session_key: session_key
    }
    |> HouseReactRouter.dispatch_sited()
    |> case do
      {:ok, _} -> :ok
      # Recorded, its read copy late: the marker moved (seshat/household#21).
      {:error, %{cause: :consistency_timeout}} -> :ok
      other -> other
    end
  end
end
