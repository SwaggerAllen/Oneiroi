defmodule Oneiroi.Gaia.Households do
  @moduledoc """
  The household's service functions (gaia#17): which household an
  account is in, the household as its members read it, and the terms
  granted to it.

  The household row is platform-scoped, every member's and no one's
  alone, so reading it takes the platform scope by name (conventions
  §12), and only after the caller's own membership row, read under the
  caller's scope, has said which household it is.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0, tenant: 1]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia.Accounts
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Door
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.HouseholdRouter
  alias Oneiroi.Gaia.HouseSettings
  alias Oneiroi.Gaia.Store
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc """
  The household the account is in: its membership's, or, before the
  projection has one, the account's own id, which is the id of the
  household it founded.
  """
  def household_id(account_id) do
    Scope.account(account_id, fn ->
      Repo.one(
        from(m in Store.HouseholdWitness,
          where: m.account_id == ^account_id,
          order_by: m.joined_at,
          limit: 1,
          select: m.household_id
        )
      )
    end) || account_id
  end

  @doc "The account's household as its members see it: who is in it and its terms, or nil before it is founded."
  def household(account_id) do
    id = household_id(account_id)

    # The named cross-tenant read: the household and its other members'
    # rows, once the caller's own membership has named it.
    Scope.platform(fn ->
      case Repo.get(Store.Household, id) do
        nil -> nil
        row -> shape(row)
      end
    end)
  end

  defp shape(row) do
    witnesses =
      Repo.all(
        from(m in Store.HouseholdWitness,
          where: ^tenant(:account_id),
          where: m.household_id == ^row.id,
          order_by: m.joined_at,
          select: m.account_id
        )
      )

    residents =
      Repo.all(
        from(m in Store.HouseholdResident,
          where: ^tenant(),
          where: m.household_id == ^row.id,
          order_by: m.joined_at,
          select: m.resident_id
        )
      )

    %{
      id: row.id,
      founded_at: row.founded_at,
      witnesses: witnesses,
      residents: residents,
      terms: terms(row)
    }
  end

  defp terms(%{plan: nil}), do: nil

  defp terms(row),
    do: %{
      plan: row.plan,
      price_nanos: row.price_nanos,
      until: row.terms_until,
      source: row.terms_source,
      note: row.terms_note
    }

  @doc """
  Grants the household terms: a plan, its price, until when, and where
  they came from. The platform's (an invite code redeemed) or a super
  admin's; nothing is charged.
  """
  def grant_terms(household_id, terms, note, %Actor{} = actor) do
    with :ok <- may_grant(actor) do
      dispatch(%Commands.GrantHouseholdTerms{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        plan: terms.plan,
        price_nanos: terms.price_nanos,
        terms_until: terms.until,
        source: terms.source,
        note: note
      })
    end
  end

  defp may_grant(%Actor{kind: :platform}), do: :ok

  defp may_grant(%Actor{kind: :witness, id: id}) do
    if Door.operator?(id),
      do: :ok,
      else: {:error, Error.new(:gaia_not_an_operator, :gaia_household_terms_not_operator)}
  end

  defp may_grant(%Actor{}),
    do: {:error, Error.new(:gaia_not_an_operator, :gaia_household_terms_not_a_witness)}

  defp dispatch(command),
    do: with({:ok, _events} <- HouseholdRouter.dispatch_sited(command), do: :ok)

  # ---- membership, by member (gaia#27 to #32) ----

  @doc """
  The household a member is in, by the actor: a resident's from its own
  membership row, a witness's as `household_id/1` reads it. Nil for a
  resident with no household (one rebuilt and not yet placed).
  """
  def household_of(%Actor{kind: :resident, id: resident_id}),
    do: resident_household_id(resident_id)

  def household_of(%Actor{kind: :witness, id: account_id}), do: household_id(account_id)
  def household_of(%Actor{}), do: nil

  @doc """
  Every resident in a household and that household's name (its slug,
  gaia#44, or nil before one is set), `%{resident_id => name}`: the
  operator's platform-wide list (apsu#53), a cross-tenant read under the
  platform scope by name. A resident in two is listed under the first
  she joined.
  """
  @spec resident_households() :: %{String.t() => String.t() | nil}
  def resident_households do
    Scope.platform(fn ->
      Repo.all(
        # oneiroi:allow tenant_predicate: every household's residents, read under the platform scope
        from(m in Store.HouseholdResident,
          join: h in Store.Household,
          on: h.id == m.household_id,
          order_by: [desc: m.joined_at],
          select: {m.resident_id, h.slug}
        )
      )
    end)
    |> Map.new()
  end

  @doc "The id of the household a resident is in, or nil."
  def resident_household_id(resident_id) do
    Scope.resident(resident_id, fn ->
      Repo.one(
        from(m in Store.HouseholdResident,
          where: m.resident_id == ^resident_id,
          order_by: m.joined_at,
          limit: 1,
          select: m.household_id
        )
      )
    end)
  end

  @doc "The household a resident is in, with its members by name (`members/1`), or nil."
  def resident_household(resident_id) do
    case resident_household_id(resident_id) do
      nil -> nil
      id -> %{id: id, members: members(id)}
    end
  end

  @doc """
  The household's members, oldest first: each its kind (`witness` or
  `resident`), id, the name the house uses for it, when it joined and
  the contract version it signed. A resident by its name; a witness as
  whose witness it is, never by its email, since the names travel with
  the household's repository. Read under the platform scope by name:
  every caller has named the household through a membership first. The
  names are the members' alone, read together under the same scope
  (gaia#77): a query a table, however many members.
  """
  def members(household_id), do: household_id |> roster() |> elem(0)

  @doc """
  `members/1` and the household's name (its slug, gaia#44, or nil),
  `{members, slug}`: the membership rows and the name in one read
  (gaia#77).
  """
  def roster(household_id) do
    Scope.platform(fn ->
      rows = Repo.all(roster_rows(household_id))
      slug = Enum.find_value(rows, &(&1.kind == "household" && &1.slug))
      residents = joined(rows, "resident")
      witnesses = joined(rows, "witness")

      named = resident_names(Enum.map(residents, & &1.id))
      witness_named = witness_names(Enum.map(witnesses, & &1.id), named)

      {Enum.map(residents, &member("resident", &1.id, named[&1.id], &1)) ++
         Enum.map(witnesses, &member("witness", &1.id, witness_named[&1.id], &1)), slug}
    end)
  end

  # The residents' rows, the witnesses' and the household's own, one
  # shape: each membership row, and the household's name.
  defp roster_rows(household_id) do
    witnesses =
      from(m in Store.HouseholdWitness,
        where: ^tenant(:account_id),
        where: m.household_id == ^household_id,
        select: %{
          kind: "witness",
          id: m.account_id,
          joined_at: m.joined_at,
          signed_version: m.signed_version,
          signed_at: m.signed_at,
          slug: type(^nil, :string)
        }
      )

    household =
      from(h in Store.Household,
        where: h.id == ^household_id,
        select: %{
          kind: "household",
          id: h.id,
          joined_at: type(^nil, :utc_datetime_usec),
          signed_version: type(^nil, :integer),
          signed_at: type(^nil, :utc_datetime_usec),
          slug: h.slug
        }
      )

    from(m in Store.HouseholdResident,
      where: ^tenant(),
      where: m.household_id == ^household_id,
      select: %{
        kind: "resident",
        id: m.resident_id,
        joined_at: m.joined_at,
        signed_version: m.signed_version,
        signed_at: m.signed_at,
        slug: type(^nil, :string)
      },
      union_all: ^witnesses,
      union_all: ^household
    )
  end

  # One kind's rows, by when each joined; two that joined in the same
  # instant by id, so the order is total (the database returns a tie in
  # any order, and the house lists its members in this one).
  defp joined(rows, kind) do
    rows
    |> Enum.filter(&(&1.kind == kind))
    |> Enum.sort_by(&{DateTime.to_unix(&1.joined_at, :microsecond), &1.id})
  end

  # `resident_name/1` for each, in one read.
  defp resident_names(ids) do
    found = AgathosDaimon.names(ids)
    Map.new(ids, &{&1, Map.get(found, &1, "a resident")})
  end

  # `witness_name/2` for each: their accounts read with whom each
  # witnesses now, in one read; whom an account the read did not find
  # witnesses, read apart.
  defp witness_names([], _named), do: %{}

  defp witness_names(ids, named) do
    rows =
      Repo.all(
        from(a in Store.Account,
          left_join: s in Store.Witnessing,
          on: s.account_id == a.id and is_nil(s.ended_at),
          where: a.id in ^ids,
          order_by: s.started_at,
          select: {a.id, a.name, s.resident_id, s.started_at}
        )
      )

    given = Map.new(rows, fn {id, name, _r, _at} -> {id, name} end)

    since =
      Enum.group_by(rows, &elem(&1, 0), fn {_id, _name, r, at} -> {r, at} end)
      |> Map.new(fn {id, pairs} -> {id, Enum.reject(pairs, &is_nil(elem(&1, 0)))} end)

    Map.new(ids, fn id ->
      case Map.fetch(given, id) do
        {:ok, name} when is_binary(name) -> {id, name}
        {:ok, nil} -> {id, witnessing(since[id], named)}
        :error -> {id, witness_name(id, named)}
      end
    end)
  end

  @doc """
  Each member's handles (gaia#89), `%{id => [handle]}`, in order of
  preference: a resident's slug, then her name; a witness's name as the
  house calls him, then his name-folder (gaia#45) once he has given a
  name. Never an email. Read for all of them together: the slugs in one
  read, the witnesses' given names in another (gaia#77).
  """
  @spec handles([map()]) :: %{String.t() => [String.t()]}
  def handles(members) do
    kind = &to_string(&1.kind)
    slugs = AgathosDaimon.slugs(for m <- members, kind.(m) == "resident", do: m.id)
    folders = witness_folders(for m <- members, kind.(m) == "witness", do: m.id)

    Map.new(members, fn m ->
      own =
        case kind.(m) do
          "resident" -> [slugs[m.id], m.name]
          "witness" -> [m.name, folders[m.id]]
          _other -> [m.name]
        end

      {m.id, own |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq()}
    end)
  end

  defp witness_folders([]), do: %{}

  defp witness_folders(ids) do
    Scope.platform(fn ->
      Repo.all(from(a in Store.Account, where: a.id in ^ids, select: {a.id, a.name}))
    end)
    |> Map.new(fn {id, name} -> {id, Accounts.folder_of(name)} end)
  end

  defp member(kind, id, name, row),
    do: %{
      kind: kind,
      id: id,
      name: name,
      joined_at: row.joined_at,
      signed_version: row.signed_version,
      signed_at: row.signed_at
    }

  @doc false
  # A member's name as the house says it, shared with the workspace roster (gaia#61).
  def resident_name(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, r} -> r.name
      _gone -> "a resident"
    end
  end

  @doc false
  def witness_name(account_id, named) do
    # The name the witness gave (gaia#45), else who they witness.
    case Accounts.witness_name(account_id) do
      nil -> witness_of(account_id, named)
      name -> name
    end
  end

  # In the order their witnessing began, a tie of instants by name: two
  # begun together came back in either order, and a name that changed run
  # to run changed every line carrying it (the golden wakes, janus#75,
  # failed on CI by it).
  defp witness_of(account_id, named),
    do: account_id |> Accounts.witnessed_since() |> witnessing(named)

  defp witnessing(since, named) do
    case since
         |> Enum.map(fn {id, at} -> {at, named[id]} end)
         |> Enum.reject(&is_nil(elem(&1, 1)))
         |> Enum.sort_by(fn {at, name} -> {instant(at), name} end)
         |> Enum.map(&elem(&1, 1)) do
      [] -> "a witness"
      names -> "#{Enum.join(names, " and ")}'s witness"
    end
  end

  defp instant(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)
  defp instant(_none), do: 0

  @doc "Whether the actor is a member of the household: a witness or a resident in it."
  def member?(household_id, %Actor{kind: kind, id: id}) when kind in [:witness, :resident] do
    member_kind = Atom.to_string(kind)
    Enum.any?(members(household_id), &(&1.kind == member_kind and &1.id == id))
  end

  def member?(_household_id, %Actor{}), do: false

  @doc "The name the house uses for a member actor (`members/1`), or nil when it is not one."
  def member_name(household_id, %Actor{kind: kind, id: id}) do
    member_kind = Atom.to_string(kind)

    Enum.find_value(members(household_id), fn m ->
      if m.kind == member_kind and m.id == id, do: m.name
    end)
  end

  # ---- the contract (gaia#27, #28, #31) ----

  @doc """
  The household contract as the members read it: the version in force
  (nil before the founding witness proposes one), every version oldest
  first with the ballot that made it, the members with what each signed,
  and the ballots, newest first, each with its votes.
  """
  def contract(household_id, members \\ nil) do
    {versions, ballots, votes} =
      Scope.platform(fn ->
        {Repo.all(
           from(c in Store.HouseholdContract,
             where: c.household_id == ^household_id,
             order_by: c.version
           )
         ),
         Repo.all(
           from(b in Store.HouseholdBallot,
             where: b.household_id == ^household_id,
             order_by: [desc: b.number]
           )
         ),
         Repo.all(
           from(v in Store.HouseholdVote,
             where: v.household_id == ^household_id,
             order_by: v.voted_at
           )
         )}
      end)

    # The members the caller read already, as `members/1` reads them,
    # each with its handles (gaia#89).
    members = members || members(household_id)
    handles = handles(members)
    members = Enum.map(members, &Map.put(&1, :handles, Map.get(handles, &1.id, [])))
    names = names(members)
    by_ballot = Enum.group_by(votes, & &1.ballot)

    %{
      household_id: household_id,
      in_force: versions |> List.last() |> version(),
      versions: Enum.map(versions, &version/1),
      members: members,
      ballots: Enum.map(ballots, &ballot(&1, Map.get(by_ballot, &1.number, []), names))
    }
  end

  defp version(nil), do: nil

  defp version(row),
    do: %{
      version: row.version,
      prose: row.prose,
      rules: row.rules,
      settings: row.settings,
      bundle: row.bundle,
      ballot: row.ballot,
      decided_by: row.decided_by,
      decided_at: row.decided_at,
      note: row.note
    }

  defp ballot(row, votes, names),
    do: %{
      number: row.number,
      thread: row.thread,
      bundle: row.bundle,
      term_days: row.term_days,
      opened_by: row.opened_by,
      opened_at: row.opened_at,
      closes_at: row.closes_at,
      note: row.note,
      closed_at: row.closed_at,
      passed: row.passed,
      yes: row.yes,
      no: row.no,
      members: row.members,
      outcome: row.outcome,
      votes:
        Enum.map(votes, fn v ->
          %{
            member_kind: v.member_kind,
            member_id: v.member_id,
            name: names[{v.member_kind, v.member_id}],
            vote: v.vote,
            voted_at: v.voted_at
          }
        end)
    }

  defp names(members), do: Map.new(members, &{{&1.kind, &1.id}, &1.name})

  @doc "The ballot a thread holds, or nil."
  def ballot_for_thread(household_id, thread) do
    Enum.find(contract(household_id).ballots, &(&1.thread == thread))
  end

  @doc """
  `ballot_for_thread/2` for a caller that holds the members (as
  `members/1` reads them): the thread's ballot and its votes, and
  nothing else of the contract.
  """
  def ballot_for_thread(household_id, thread, members) do
    Scope.platform(fn ->
      case Repo.one(
             from(b in Store.HouseholdBallot,
               where: b.household_id == ^household_id and b.thread == ^thread,
               order_by: [desc: b.number],
               limit: 1
             )
           ) do
        nil ->
          nil

        row ->
          votes =
            Repo.all(
              from(v in Store.HouseholdVote,
                where: v.household_id == ^household_id and v.ballot == ^row.number,
                order_by: v.voted_at
              )
            )

          ballot(row, votes, names(members))
      end
    end)
  end

  @doc """
  Each ballot's thread, number, close and outcome, newest first, with no
  votes: what a listing marks a thread with.
  """
  def ballots(household_id) do
    Scope.platform(fn ->
      Repo.all(
        from(b in Store.HouseholdBallot,
          where: b.household_id == ^household_id,
          order_by: [desc: b.number],
          select: %{
            thread: b.thread,
            number: b.number,
            closes_at: b.closes_at,
            closed_at: b.closed_at,
            passed: b.passed
          }
        )
      )
    end)
  end

  @doc "The founding witness proposes version 1, prose alone, with a note (gaia#27); proposing is the founder's signature."
  def propose_contract(household_id, prose, note, %Actor{} = actor, bundle \\ nil) do
    dispatch(%Commands.ProposeHouseholdContract{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      prose: prose,
      note: note,
      bundle: bundle
    })
  end

  @doc "A member signs the version in force (gaia#28): a member who joined before there was one."
  def sign_contract(household_id, version, %Actor{} = actor) do
    dispatch(%Commands.SignHouseholdContract{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      version: version
    })
  end

  # ---- ballots (gaia#29, #30) ----

  @doc """
  Opens a ballot on a thread (gaia#29): the bundle, one or more rules
  (`%{"rule" => text}`) or settings (`%{"setting" => key, "value" =>
  v}`), fixed here and never again; the term in days, the proposer's;
  a note saying why. Answers the ballot's number and when it closes.
  """
  def open_ballot(household_id, thread, bundle, term_days, note, %Actor{} = actor) do
    command = %Commands.OpenHouseholdBallot{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      thread: thread,
      bundle: normalize_bundle(bundle),
      term_days: term_days,
      note: note
    }

    case HouseholdRouter.dispatch_sited(command) do
      {:ok, [%Events.HouseholdBallotOpened{} = e]} ->
        {:ok, %{ballot: e.ballot, closes_at: e.closes_at, bundle: e.bundle}}

      other ->
        refused(other)
    end
  end

  @doc "A bundle as the contract holds it: string keys, rules and settings trimmed; anything else passes through for the aggregate to refuse."
  def normalize_bundle(bundle) when is_list(bundle) do
    Enum.map(bundle, fn
      item when is_map(item) ->
        item = Map.new(item, fn {k, v} -> {to_string(k), v} end)

        case item do
          %{"rule" => rule} when is_binary(rule) and map_size(item) == 1 ->
            %{"rule" => String.trim(rule)}

          %{"setting" => key, "value" => v} when is_binary(key) and map_size(item) == 2 ->
            %{"setting" => String.trim(key), "value" => v}

          other ->
            other
        end

      other ->
        other
    end)
  end

  def normalize_bundle(other), do: other

  @doc "A member votes yes or no on an open ballot, once (gaia#30)."
  def vote(household_id, ballot, vote, %Actor{} = actor) do
    dispatch(%Commands.VoteHouseholdBallot{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      ballot: ballot,
      vote: vote
    })
  end

  @doc """
  Closes a ballot whose term has run (gaia#30, #31): the tally over the
  eligible members at the close, and a carried bundle recorded as the contract's
  next version. Answers the outcome; a ballot closed already answers
  `{:ok, :closed}`.
  """
  def close_ballot(household_id, ballot, %Actor{} = actor) do
    command = %Commands.CloseHouseholdBallot{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      ballot: ballot
    }

    case HouseholdRouter.dispatch_sited(command) do
      {:ok, []} ->
        {:ok, :closed}

      {:ok, [%Events.HouseholdBallotClosed{} = closed | rest]} ->
        amended = Enum.find(rest, &match?(%Events.HouseholdContractAmended{}, &1))

        {:ok,
         %{
           ballot: ballot,
           passed: closed.passed,
           yes: closed.yes,
           no: closed.no,
           members: closed.members,
           outcome: closed.note,
           version: amended && amended.version
         }}

      other ->
        refused(other)
    end
  end

  # ---- a witness's pushes for the house (gaia#57) ----

  @doc "A witness sets one push for the house on or off: round_end, rounds_stopped or wakes_failing (gaia#78)."
  def set_push(household_id, kind, on, %Actor{} = actor) do
    command = %Commands.SetHouseholdPush{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      kind: kind,
      on: on
    }

    case HouseholdRouter.dispatch_sited(command) do
      {:ok, _} -> :ok
      other -> refused(other)
    end
  end

  @doc "A witness's pushes for the house, round_end, rounds_stopped and wakes_failing by name: each on unless set off."
  def pushes(household_id, member_id) do
    set =
      Scope.platform(fn ->
        Repo.all(
          from(p in Store.HouseholdPush,
            where: p.household_id == ^household_id and p.member_id == ^member_id,
            select: {p.kind, p.on}
          )
        )
      end)
      |> Map.new()

    Map.merge(%{"round_end" => true, "rounds_stopped" => true, "wakes_failing" => true}, set)
  end

  # ---- mentions (gaia#46) ----

  @doc "A member mutes or hears their mentions: the whole house (`thread` nil) or one thread."
  def set_mentions(household_id, thread, muted, %Actor{} = actor) do
    command = %Commands.SetHouseholdMentions{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      thread: thread,
      muted: muted
    }

    case HouseholdRouter.dispatch_sited(command) do
      {:ok, _} -> :ok
      other -> refused(other)
    end
  end

  @doc """
  Whether a member's mentions in `thread` are muted: the thread's own
  setting when there is one, else the house's, else heard (a wake is
  on by default; the mute is the receiver's decision).
  """
  def muted?(household_id, member_id, thread) do
    rows = mutes(household_id, member_id)

    case Map.fetch(rows, thread || "") do
      {:ok, muted} -> muted
      :error -> Map.get(rows, "", false)
    end
  end

  @doc "A member's mute settings: `%{thread or \"\" => muted}`."
  def mutes(household_id, member_id) do
    Scope.platform(fn ->
      Repo.all(
        from(m in Store.HouseholdMute,
          where: m.household_id == ^household_id and m.member_id == ^member_id,
          select: {m.thread, m.muted}
        )
      )
    end)
    |> Map.new()
  end

  # ---- the watch (gaia#32) ----

  @doc "A resident watches one thread for the hours it states (gaia#32); answers until when."
  def watch(household_id, thread, hours, %Actor{} = actor) do
    command = %Commands.WatchHouseholdThread{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      thread: thread,
      hours: hours
    }

    case HouseholdRouter.dispatch_sited(command) do
      {:ok, [%Events.HouseholdThreadWatched{until: until}]} -> {:ok, until}
      other -> refused(other)
    end
  end

  @doc "The residents watching a thread at `at`: each whose latest watch on it runs past that instant. Past it, nothing remains to unsubscribe."
  def watchers(household_id, thread, %DateTime{} = at) do
    Scope.platform(fn ->
      Repo.all(
        from(w in Store.HouseholdWatch,
          where: w.household_id == ^household_id and w.thread == ^thread and w.until > ^at,
          distinct: true,
          select: w.watcher_id
        )
      )
    end)
  end

  # ---- the house's settings (gaia#69) ----

  @doc "Every household's id, for the minute's look at every house's sheet."
  def all_ids do
    Scope.platform(fn -> Repo.all(from(h in Store.Household, select: h.id)) end)
  end

  @doc "The house's settings in force: its contract's over the defaults (gaia#69)."
  def settings(household_id), do: HouseSettings.shape(state(household_id))

  # The floor and the settings must come from the same household state.
  defp state(household_id) do
    Commanded.aggregate_state(
      Oneiroi.Commanded,
      :"Elixir.Oneiroi.Gaia.Household",
      "household-" <> household_id
    )
  end

  @doc "The Gitea instance the household's repositories are on (gaia#43), or nil for the primary."
  def gitea_instance(household_id) do
    Scope.platform(fn ->
      Repo.one(from(h in Store.Household, where: h.id == ^household_id, select: h.gitea_instance))
    end)
  end

  # ---- house check-ins (gaia#41) ----

  @doc "The household's clock and its check-ins, each with the day and thread it last opened."
  def house_checkins(household_id) do
    Scope.platform(fn ->
      zone = Repo.one(from(h in Store.Household, where: h.id == ^household_id, select: h.zone))

      checkins =
        Repo.all(
          from(c in Store.HouseCheckin,
            where: c.household_id == ^household_id,
            order_by: [c.time, c.key]
          )
        )

      %{zone: zone || "Etc/UTC", checkins: checkins}
    end)
  end

  @doc """
  A witness names the house for citations (gaia#44): a slug, lowercase,
  2 to 40 characters, set once. Unique among houses, checked here across
  all of them (the aggregate sees only its own) and held by the index.
  """
  def name(household_id, slug, %Actor{} = actor) do
    taken =
      Scope.platform(fn ->
        Repo.exists?(from(h in Store.Household, where: h.slug == ^slug and h.id != ^household_id))
      end)

    if taken,
      do:
        {:error, Error.new(:gaia_household_name_taken, :gaia_households_name_taken, slug: slug)},
      else:
        dispatch(%Commands.NameHousehold{
          actor: actor,
          at: Clock.now(),
          id: household_id,
          slug: slug
        })
  end

  @doc """
  Records that the household's witnesses' reads widened from the retired
  `own` to whole (seshat#170), as the platform: `{:ok, :widened}` the
  first time, `{:ok, :already}` once its stream holds the record, which
  is its own marker.
  """
  def widen_witness_reads(household_id) do
    %Commands.WidenHouseholdWitnessReads{
      actor: Actor.platform(),
      at: Clock.now(),
      id: household_id
    }
    |> HouseholdRouter.dispatch_sited()
    |> case do
      {:ok, []} -> {:ok, :already}
      {:ok, [_widened]} -> {:ok, :widened}
      {:error, _} = refused -> refused
    end
  end

  @doc "The house's slug, or nil while it is unnamed."
  def slug(household_id) do
    Scope.platform(fn ->
      Repo.one(from(h in Store.Household, where: h.id == ^household_id, select: h.slug))
    end)
  end

  @doc "The house a slug names, or nil."
  def by_slug(slug) when is_binary(slug) do
    Scope.platform(fn ->
      Repo.one(from(h in Store.Household, where: h.slug == ^slug, select: h.id))
    end)
  end

  @doc "A witness sets the workspace's own clock, a zone name."
  def set_clock(household_id, zone, %Actor{} = actor) do
    case DateTime.now(to_string(zone)) do
      {:ok, _now} ->
        dispatch(%Commands.SetHouseholdClock{
          actor: actor,
          at: Clock.now(),
          id: household_id,
          zone: zone
        })

      {:error, _} ->
        {:error, Error.new(:gaia_checkin_invalid, :gaia_households_clock_zone)}
    end
  end

  @doc """
  A witness sets a house check-in: its key, label and time (HH:MM) on the
  household's clock, and the schedule it is (sunna/checkins#3):
  `template:`, `project:` and `roles:`.
  """
  def set_house_checkin(household_id, key, label, time, %Actor{} = actor, opts \\ []),
    do:
      dispatch(%Commands.SetHouseCheckin{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        key: key,
        label: label,
        time: time,
        template: opts[:template],
        project: opts[:project],
        roles: opts[:roles],
        settings: opts[:settings]
      })

  @doc "Makes each house check-in a schedule, once (sunna/checkins#9), as the platform's job."
  def convert_house_checkins(household_id, schedules) do
    HouseholdRouter.dispatch_sited(%Commands.ConvertHouseCheckins{
      id: household_id,
      schedules: schedules,
      actor: Actor.new(:job, "schedule"),
      at: Clock.now()
    })
  end

  @doc "The house check-ins as the household's aggregate holds them, key to schedule."
  def house_schedules(id) do
    Commanded.aggregate_state(Oneiroi.Commanded, Oneiroi.Gaia.Household, "household-#{id}").checkins
  end

  @doc "A witness removes a house check-in, with a note."
  def remove_house_checkin(household_id, key, note, %Actor{} = actor),
    do:
      dispatch(%Commands.RemoveHouseCheckin{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        key: key,
        note: note
      })

  def schedule_house_checkin(id, key, day, snapshot, outcome) do
    HouseholdRouter.dispatch_sited(%Commands.ScheduleHouseCheckin{
      id: id,
      key: key,
      day: day,
      snapshot: snapshot,
      outcome: outcome,
      actor: Actor.new(:job, "checkins"),
      at: Clock.now()
    })
  end

  def house_claims(id) do
    Commanded.aggregate_state(Oneiroi.Commanded, Oneiroi.Gaia.Household, "household-#{id}").checkin_claims
  end

  @doc "Records a house check-in fired for a day, with the thread it opened; once a day."
  def house_checkin_fired(household_id, key, day, thread, %Actor{} = actor),
    do:
      dispatch(%Commands.RecordHouseCheckinFired{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        key: key,
        day: day,
        thread: thread
      })

  @doc "A member sets her own wake profile, with a note (gaia#37)."
  def set_wake_profile(household_id, profile, note, %Actor{} = actor) do
    dispatch(%Commands.SetHouseholdWakeProfile{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      profile: profile,
      note: note
    })
  end

  @doc """
  `wake_profile/3` for each of `members` (as `members/1` reads them), by
  `{kind, id}`: their stored profiles in one read, the house's default
  read once and only when a resident has none.
  """
  def wake_profiles(household_id, members, default \\ nil) do
    stored =
      Scope.platform(fn ->
        Repo.all(
          from(m in Store.HouseholdBeatMember,
            where: m.household_id == ^household_id,
            select: {{m.member_kind, m.member_id}, m.profile}
          )
        )
      end)
      |> Map.new()

    # The house's default as the caller read it (`settings/1`'s), else read.
    default = fn -> default || settings(household_id).resident_profile end

    {profiles, _default} =
      Enum.map_reduce(members, nil, fn m, held ->
        case {Map.get(stored, {m.kind, m.id}), m.kind} do
          {p, _kind} when is_binary(p) ->
            {{{m.kind, m.id}, HouseSettings.profile(p)}, held}

          {_none, "witness"} ->
            {{{m.kind, m.id}, "self"}, held}

          {_none, _resident} ->
            held = held || default.()
            {{{m.kind, m.id}, held}, held}
        end
      end)

    Map.new(profiles)
  end

  @doc "A member's wake profile (gaia#37, #74): her own, or the default; a stored every_beat reads as on_turn."
  def wake_profile(household_id, kind, id) do
    stored =
      Scope.platform(fn ->
        Repo.one(
          from(m in Store.HouseholdBeatMember,
            where:
              m.household_id == ^household_id and m.member_kind == ^kind and m.member_id == ^id,
            select: m.profile
          )
        )
      end)

    case stored do
      p when is_binary(p) -> HouseSettings.profile(p)
      _none when kind == "witness" -> "self"
      _none -> settings(household_id).resident_profile
    end
  end

  # The router's sited answer (`Oneiroi.Router`): the aggregate's refusal,
  # recorded late, or the command bus's own failure, each built once.
  defp refused({:error, %Error{}} = refused), do: refused
end
