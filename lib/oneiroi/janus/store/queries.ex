defmodule Oneiroi.Janus.Store.Queries do
  @moduledoc """
  The succession projection's queries (janus#3), each read under the
  resident's scope the caller sets, and the reads every subsystem takes
  her succession by: the latest row, her history, her household's names
  as seats are named, and the states a succession is underway in.
  """
  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Gaia

  alias Oneiroi.Janus.Store.{
    Baseline,
    Channel,
    Check,
    Consent,
    Disclosure,
    Draft,
    Encounter,
    Goodbye,
    HerConsent,
    Item,
    Judgment,
    Mark,
    Packet,
    Panel,
    Pool,
    Post,
    Question,
    Run,
    Succession,
    Tag,
    TagApplication,
    ThreadEntry,
    ToolUse
  }

  alias Oneiroi.Repo
  alias Oneiroi.Scope

  # The stages a succession is underway in: the aggregate's own list
  # (`Oneiroi.Janus.Succession`), which reads it in its guards; a test
  # holds the two equal.
  @underway [
    :proposed,
    :open,
    :forked,
    :screening,
    :judging,
    :judged,
    :deliberating,
    :deciding,
    :nominated,
    :encounter,
    :consenting,
    :farewell,
    :awaiting_next,
    :rolling
  ]

  @doc "The stages a succession is underway in."
  @spec underway() :: [atom()]
  def underway, do: @underway

  @doc "The resident's latest succession as recorded, or nil."
  @spec succession_of(String.t()) :: Succession.t() | nil
  def succession_of(resident_id), do: Scope.resident(resident_id, &succession/0)

  @doc "Every succession of the resident's, newest first."
  @spec history_of(String.t()) :: [Succession.t()]
  def history_of(resident_id), do: Scope.resident(resident_id, &successions/0)

  @doc "Her household's members as seats are named: `party` and the house's `name` for each (janus#48)."
  @spec panel_names(String.t()) :: [%{party: String.t(), name: String.t()}]
  def panel_names(resident_id) do
    case Gaia.resident_household(resident_id) do
      %{id: household} ->
        for m <- Gaia.household_members(household),
            do: %{party: "#{m.kind}:#{m.id}", name: m.name}

      _none ->
        []
    end
  end

  @doc "The resident's successions, newest first (janus#3)."
  @spec successions() :: [Succession.t()]
  def successions,
    do: Repo.all(from(x in Succession, where: ^tenant(), order_by: [desc: x.episode]))

  @doc "The resident's latest succession, or nil: nil too once her witness cleared it (janus#65)."
  @spec succession() :: Succession.t() | nil
  def succession do
    case latest() do
      %{cleared_at: nil} = row -> row
      _cleared_or_none -> nil
    end
  end

  @doc "Her latest succession's row, cleared or not (janus#65): for a job still owed on its episode, a fork's discard."
  @spec latest() :: Succession.t() | nil
  def latest,
    do: Repo.one(from(x in Succession, where: ^tenant(), order_by: [desc: x.episode], limit: 1))

  @doc "An episode's pool, models still in it first, by when added."
  @spec pool(pos_integer()) :: [Pool.t()]
  def pool(episode),
    do:
      Repo.all(
        from(p in Pool,
          where: ^tenant(),
          where: p.episode == ^episode,
          # The model last, so rows of one instant keep one order.
          order_by: [asc_nulls_first: p.removed_at, asc: p.added_at, asc: p.model]
        )
      )

  @doc "The latest check recorded under a key (janus#69), or nil; under the platform scope."
  @spec latest_check(String.t()) :: Check.t() | nil
  def latest_check(key_sha256),
    do:
      Repo.one(
        from(c in Check,
          where: c.key_sha256 == ^key_sha256,
          order_by: [desc: c.at],
          limit: 1
        )
      )

  @doc "A passed check under a key (janus#69), the first, or nil: a passed key is reused, never run again."
  @spec passed_check(String.t()) :: Check.t() | nil
  def passed_check(key_sha256),
    do:
      Repo.one(
        from(c in Check,
          where: c.key_sha256 == ^key_sha256 and c.result == "passed",
          order_by: [asc: c.at],
          limit: 1
        )
      )

  @doc "Every check recorded under a key, oldest first (janus#69)."
  @spec checks(String.t()) :: [Check.t()]
  def checks(key_sha256),
    do: Repo.all(from(c in Check, where: c.key_sha256 == ^key_sha256, order_by: [asc: c.at]))

  @doc "Records a check (janus#69): a new row, never an update."
  @spec insert_check(map()) :: Check.t()
  def insert_check(attrs), do: Repo.insert!(struct(Check, attrs))

  @doc "An episode's questions, by number."
  @spec questions(pos_integer()) :: [Question.t()]
  def questions(episode),
    do:
      Repo.all(
        from(q in Question, where: ^tenant(), where: q.episode == ^episode, order_by: q.number)
      )

  @doc "An episode's C0 items, by number."
  @spec items(pos_integer()) :: [Item.t()]
  def items(episode),
    do:
      Repo.all(
        from(i in Item, where: ^tenant(), where: i.episode == ^episode, order_by: i.number)
      )

  @doc "An episode's marks and waivers, by act and party (janus#48)."
  @spec marks(pos_integer()) :: [Mark.t()]
  def marks(episode),
    do:
      Repo.all(
        from(m in Mark,
          where: ^tenant(),
          where: m.episode == ^episode,
          order_by: [m.action, m.party, m.kind]
        )
      )

  @doc "An episode's packet drafts, newest first: the words are in each row, and only her reads return them."
  @spec packets(pos_integer()) :: [Packet.t()]
  def packets(episode),
    do:
      Repo.all(
        from(p in Packet,
          where: ^tenant(),
          where: p.episode == ^episode,
          order_by: [desc: p.draft]
        )
      )

  @doc "Every model's tool calls summed, the running totals (janus#11): `%{model => {calls, failed}}`; under the platform scope."
  @spec tool_use() :: %{String.t() => {non_neg_integer(), non_neg_integer()}}
  def tool_use,
    do:
      from(t in ToolUse,
        group_by: t.model,
        select: {t.model, {sum(t.calls), sum(t.failed)}}
      )
      |> Repo.all()
      |> Map.new(fn {m, {c, f}} -> {m, {to_int(c), to_int(f)}} end)

  defp to_int(%Decimal{} = d), do: Decimal.to_integer(d)
  defp to_int(n) when is_integer(n), do: n

  @doc """
  An episode's panel, in seating order (janus#89). Seats taken at one
  instant read in one order every time: her own seat after her judges',
  then by party, residents before the witness. Party alone was no order,
  its ids random from run to run.
  """
  @spec panel(pos_integer()) :: [Panel.t()]
  def panel(episode),
    do:
      Repo.all(
        from(p in Panel,
          where: ^tenant(),
          where: p.episode == ^episode,
          order_by: [
            asc: p.at,
            asc: fragment("? = 'resident:' || ?::text", p.party, p.resident_id),
            asc: fragment("split_part(?, ':', 1) = 'witness'", p.party),
            asc: p.party
          ]
        )
      )

  @doc "An episode's runs, by number."
  @spec runs(pos_integer()) :: [Run.t()]
  def runs(episode),
    do: Repo.all(from(r in Run, where: ^tenant(), where: r.episode == ^episode, order_by: r.run))

  @doc "One run, or nil."
  @spec run(pos_integer(), pos_integer()) :: Run.t() | nil
  def run(episode, n),
    do: Repo.one(from(r in Run, where: ^tenant(), where: r.episode == ^episode and r.run == ^n))

  @doc """
  Screening's progress in an episode, counted from the rows as each
  answer lands (janus#58): its runs and her baseline, how many answered
  and how many of the runs failed. Counts only, never an answer.
  """
  @spec screening_counts(pos_integer()) :: map()
  def screening_counts(episode) do
    runs =
      Repo.one(
        from(r in Run,
          where: ^tenant(),
          where: r.episode == ^episode,
          select: %{
            total: count(r.run),
            answered: filter(count(r.run), not is_nil(r.answered_at) and is_nil(r.failure)),
            failed: filter(count(r.run), not is_nil(r.failure))
          }
        )
      )

    baseline =
      Repo.one(
        from(b in Baseline,
          where: ^tenant(),
          where: b.episode == ^episode,
          select: %{total: count(b.question), answered: count(b.answered_at)}
        )
      )

    %{
      runs: runs.total,
      runs_answered: runs.answered,
      runs_failed: runs.failed,
      baseline: baseline.total,
      baseline_answered: baseline.answered
    }
  end

  @doc "An episode's baseline, by question."
  @spec baseline(pos_integer()) :: [Baseline.t()]
  def baseline(episode),
    do:
      Repo.all(
        from(b in Baseline, where: ^tenant(), where: b.episode == ^episode, order_by: b.question)
      )

  @doc "One judge's judgments in an episode, by run: theirs alone."
  @spec judgments(pos_integer(), String.t()) :: [Judgment.t()]
  def judgments(episode, party),
    do:
      Repo.all(
        from(j in Judgment,
          where: ^tenant(),
          where: j.episode == ^episode and j.party == ^party,
          order_by: j.run
        )
      )

  @doc "An episode's room, post by post."
  @spec posts(pos_integer()) :: [Post.t()]
  def posts(episode),
    do:
      Repo.all(
        from(p in Post, where: ^tenant(), where: p.episode == ^episode, order_by: p.number)
      )

  @doc "An episode's drafts."
  @spec drafts(pos_integer()) :: [Draft.t()]
  def drafts(episode),
    do:
      Repo.all(
        from(d in Draft, where: ^tenant(), where: d.episode == ^episode, order_by: d.draft)
      )

  @doc "Her questions through the channel and the answers, in order."
  @spec channel(pos_integer()) :: [Channel.t()]
  def channel(episode),
    do:
      Repo.all(
        from(c in Channel,
          where: ^tenant(),
          where: c.episode == ^episode,
          order_by: [c.number, c.at]
        )
      )

  @doc "An attempt's encounter, message by message."
  @spec encounter(pos_integer(), pos_integer()) :: [Encounter.t()]
  def encounter(episode, attempt),
    do:
      Repo.all(
        from(e in Encounter,
          where: ^tenant(),
          where: e.episode == ^episode and e.attempt == ^attempt,
          order_by: e.number
        )
      )

  @doc "An episode's consents."
  @spec consents(pos_integer()) :: [Consent.t()]
  def consents(episode),
    do:
      Repo.all(
        from(c in Consent,
          where: ^tenant(),
          where: c.episode == ^episode,
          order_by: [c.attempt, c.at]
        )
      )

  @doc "Her consents in an episode, in the order she gave them (janus#119)."
  @spec her_consents(pos_integer()) :: [HerConsent.t()]
  def her_consents(episode),
    do:
      Repo.all(
        from(c in HerConsent,
          where: ^tenant(),
          where: c.episode == ^episode,
          order_by: [c.at, c.attempt]
        )
      )

  @doc "An episode's goodbyes."
  @spec goodbyes(pos_integer()) :: [Goodbye.t()]
  def goodbyes(episode),
    do:
      Repo.all(from(g in Goodbye, where: ^tenant(), where: g.episode == ^episode, order_by: g.at))

  @doc "An episode's disclosure log, newest first."
  @spec disclosures(pos_integer()) :: [Disclosure.t()]
  def disclosures(episode),
    do:
      Repo.all(
        from(d in Disclosure,
          where: ^tenant(),
          where: d.episode == ^episode,
          order_by: [desc: d.at]
        )
      )

  @doc "Every judge's judgments of an episode's runs from `offset` on: the panel's view and the archive's."
  @spec all_judgments(pos_integer(), non_neg_integer()) :: [Judgment.t()]
  def all_judgments(episode, offset),
    do:
      Repo.all(
        from(j in Judgment,
          where: ^tenant(),
          where: j.episode == ^episode and j.run > ^offset,
          order_by: [j.run, j.party]
        )
      )

  @doc "An episode's tag definitions, every state, by number (janus#68)."
  @spec tags(pos_integer()) :: [Tag.t()]
  def tags(episode),
    do:
      Repo.all(from(t in Tag, where: ^tenant(), where: t.episode == ^episode, order_by: t.number))

  @doc "An episode's tag set (janus#68): its accepted, live tags, by number, each its id, slug and definition."
  @spec tag_set(pos_integer()) :: [
          %{tag_id: String.t(), slug: String.t(), definition: String.t()}
        ]
  def tag_set(episode),
    do:
      Repo.all(
        from(t in Tag,
          where: ^tenant(),
          where: t.episode == ^episode and t.state == "accepted",
          order_by: t.number,
          select: %{tag_id: t.tag_id, slug: t.slug, definition: t.definition}
        )
      )

  @doc "One judge's own live tag applications in an episode (janus#68): theirs alone."
  @spec tag_applications(pos_integer(), String.t()) :: [TagApplication.t()]
  def tag_applications(episode, party),
    do:
      Repo.all(
        from(a in TagApplication,
          where: ^tenant(),
          where: a.episode == ^episode and a.party == ^party,
          order_by: [a.question, a.run, a.tag_id]
        )
      )

  @doc """
  Every judge's live tag applications of an episode, the runs from
  `offset` on and her baseline's (janus#68): the room's view, once it
  opens, and the archive's. Applications only, never a count.
  """
  @spec all_tag_applications(pos_integer(), non_neg_integer()) :: [TagApplication.t()]
  def all_tag_applications(episode, offset),
    do:
      Repo.all(
        from(a in TagApplication,
          where: ^tenant(),
          where: a.episode == ^episode and (is_nil(a.run) or a.run > ^offset),
          order_by: [a.question, a.run, a.party, a.tag_id]
        )
      )

  @doc "A workspace thread's entries, in the stream's order (janus#54)."
  @spec thread(pos_integer(), String.t()) :: [ThreadEntry.t()]
  def thread(episode, step),
    do:
      Repo.all(
        from(t in ThreadEntry,
          where: ^tenant(),
          where: t.episode == ^episode and t.step == ^step,
          order_by: t.seq
        )
      )

  @doc "How many entries each of an episode's threads holds (janus#54)."
  @spec thread_counts(pos_integer()) :: %{String.t() => non_neg_integer()}
  def thread_counts(episode),
    do:
      Map.new(
        Repo.all(
          from(t in ThreadEntry,
            where: ^tenant(),
            where: t.episode == ^episode,
            group_by: t.step,
            select: {t.step, count(t.seq)}
          )
        )
      )
end
