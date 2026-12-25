defmodule Oneiroi.Janus.Store do
  @moduledoc """
  The succession projection, its schemas and its queries, under the
  resident's scope (janus#3). Read by the witness's routes and her
  status tool, never by the export.

  The subsystem's facade (apsu#93): its siblings and the system call it
  here. Its projector (`Projector`, "janus_succession") is declared to
  the system's children (`children/0`).
  """
  use Oneiroi.Subsystem, system: :janus, slug: :store

  # Its schemas are exported, the namespace whole (the 12-25 ruling on
  # struct namespaces): janus's subsystems match them by struct and query
  # them by schema in `from`, and no function can stand in for a schema
  # in a query. Its projector and queries are not: the queries are the
  # facade's.
  # oneiroi:allow unwrapped_export a struct namespace, as said above
  use Boundary,
    deps: [Oneiroi.Janus.Events, Oneiroi.Janus.Error, Oneiroi.Gaia],
    exports: {:all, except: [Projector, Queries]}

  alias Oneiroi.Janus.Store.Pool
  alias Oneiroi.Janus.Store.Queries

  @doc "The processes this subsystem runs under the system (apsu#93): the succession projection."
  @spec children() :: [module()]
  def children, do: [Oneiroi.Janus.Store.Projector]

  @doc "Whether a pool entry is in the pool proper (janus#69): not removed, and its check passed or it predates the check."
  @spec in_pool?(Pool.t()) :: boolean()
  defexport(in_pool?(pool_row), span: false, do: Pool.in_pool?(pool_row))

  @doc "The stages a succession is underway in."
  @spec underway() :: [atom()]
  defexport(underway(), do: Queries.underway())

  @doc "The resident's latest succession as recorded, or nil."
  @spec succession_of(String.t()) :: Oneiroi.Janus.Store.Succession.t() | nil
  defexport(succession_of(resident_id), do: Queries.succession_of(resident_id))

  @doc "Every succession of the resident's, newest first."
  @spec history_of(String.t()) :: [Oneiroi.Janus.Store.Succession.t()]
  defexport(history_of(resident_id), do: Queries.history_of(resident_id))

  @doc "Her household's members as seats are named: `party` and the house's `name` for each (janus#48)."
  @spec panel_names(String.t()) :: [%{party: String.t(), name: String.t()}]
  defexport(panel_names(resident_id), do: Queries.panel_names(resident_id))

  @doc "The resident's successions, newest first (janus#3)."
  @spec successions() :: [Oneiroi.Janus.Store.Succession.t()]
  defexport(successions(), do: Queries.successions())

  @doc "The resident's latest succession, or nil: nil too once her witness cleared it (janus#65)."
  @spec succession() :: Oneiroi.Janus.Store.Succession.t() | nil
  defexport(succession(), do: Queries.succession())

  @doc "Her latest succession's row, cleared or not (janus#65): for a job still owed on its episode, a fork's discard."
  @spec latest() :: Oneiroi.Janus.Store.Succession.t() | nil
  defexport(latest(), do: Queries.latest())

  @doc "An episode's pool, models still in it first, by when added."
  @spec pool(pos_integer()) :: [Oneiroi.Janus.Store.Pool.t()]
  defexport(pool(episode), do: Queries.pool(episode))

  @doc "The latest check recorded under a key (janus#69), or nil; under the platform scope."
  @spec latest_check(String.t()) :: Oneiroi.Janus.Store.Check.t() | nil
  defexport(latest_check(key_sha256), do: Queries.latest_check(key_sha256))

  @doc "A passed check under a key (janus#69), the first, or nil: a passed key is reused, never run again."
  @spec passed_check(String.t()) :: Oneiroi.Janus.Store.Check.t() | nil
  defexport(passed_check(key_sha256), do: Queries.passed_check(key_sha256))

  @doc "Every check recorded under a key, oldest first (janus#69)."
  @spec checks(String.t()) :: [Oneiroi.Janus.Store.Check.t()]
  defexport(checks(key_sha256), do: Queries.checks(key_sha256))

  @doc "Records a check (janus#69): a new row, never an update."
  @spec insert_check(map()) :: Oneiroi.Janus.Store.Check.t()
  defexport(insert_check(attrs), do: Queries.insert_check(attrs))

  @doc "An episode's questions, by number."
  @spec questions(pos_integer()) :: [Oneiroi.Janus.Store.Question.t()]
  defexport(questions(episode), do: Queries.questions(episode))

  @doc "An episode's C0 items, by number."
  @spec items(pos_integer()) :: [Oneiroi.Janus.Store.Item.t()]
  defexport(items(episode), do: Queries.items(episode))

  @doc "An episode's marks and waivers, by act and party (janus#48)."
  @spec marks(pos_integer()) :: [Oneiroi.Janus.Store.Mark.t()]
  defexport(marks(episode), do: Queries.marks(episode))

  @doc "An episode's packet drafts, newest first: the words are in each row, and only her reads return them."
  @spec packets(pos_integer()) :: [Oneiroi.Janus.Store.Packet.t()]
  defexport(packets(episode), do: Queries.packets(episode))

  @doc "Every model's tool calls summed, the running totals (janus#11): `%{model => {calls, failed}}`; under the platform scope."
  @spec tool_use() :: %{required(String.t()) => {non_neg_integer(), non_neg_integer()}}
  defexport(tool_use(), do: Queries.tool_use())

  @doc ~S"""
  An episode's panel, in seating order (janus#89). Seats taken at one
  instant read in one order every time: her own seat after her judges',
  then by party, residents before the witness. Party alone was no order,
  its ids random from run to run.
  """
  @spec panel(pos_integer()) :: [Oneiroi.Janus.Store.Panel.t()]
  defexport(panel(episode), do: Queries.panel(episode))

  @doc "An episode's runs, by number."
  @spec runs(pos_integer()) :: [Oneiroi.Janus.Store.Run.t()]
  defexport(runs(episode), do: Queries.runs(episode))

  @doc "One run, or nil."
  @spec run(pos_integer(), pos_integer()) :: Oneiroi.Janus.Store.Run.t() | nil
  defexport(run(episode, n), do: Queries.run(episode, n))

  @doc ~S"""
  Screening's progress in an episode, counted from the rows as each
  answer lands (janus#58): its runs and her baseline, how many answered
  and how many of the runs failed. Counts only, never an answer.
  """
  @spec screening_counts(pos_integer()) :: map()
  defexport(screening_counts(episode), do: Queries.screening_counts(episode))

  @doc "An episode's baseline, by question."
  @spec baseline(pos_integer()) :: [Oneiroi.Janus.Store.Baseline.t()]
  defexport(baseline(episode), do: Queries.baseline(episode))

  @doc "One judge's judgments in an episode, by run: theirs alone."
  @spec judgments(pos_integer(), String.t()) :: [Oneiroi.Janus.Store.Judgment.t()]
  defexport(judgments(episode, party), do: Queries.judgments(episode, party))

  @doc "An episode's room, post by post."
  @spec posts(pos_integer()) :: [Oneiroi.Janus.Store.Post.t()]
  defexport(posts(episode), do: Queries.posts(episode))

  @doc "An episode's drafts."
  @spec drafts(pos_integer()) :: [Oneiroi.Janus.Store.Draft.t()]
  defexport(drafts(episode), do: Queries.drafts(episode))

  @doc "Her questions through the channel and the answers, in order."
  @spec channel(pos_integer()) :: [Oneiroi.Janus.Store.Channel.t()]
  defexport(channel(episode), do: Queries.channel(episode))

  @doc "An attempt's encounter, message by message."
  @spec encounter(pos_integer(), pos_integer()) :: [Oneiroi.Janus.Store.Encounter.t()]
  defexport(encounter(episode, attempt), do: Queries.encounter(episode, attempt))

  @doc "An episode's consents."
  @spec consents(pos_integer()) :: [Oneiroi.Janus.Store.Consent.t()]
  defexport(consents(episode), do: Queries.consents(episode))

  @doc "Her consents in an episode, in the order she gave them (janus#119)."
  @spec her_consents(pos_integer()) :: [Oneiroi.Janus.Store.HerConsent.t()]
  defexport(her_consents(episode), do: Queries.her_consents(episode))

  @doc "An episode's goodbyes."
  @spec goodbyes(pos_integer()) :: [Oneiroi.Janus.Store.Goodbye.t()]
  defexport(goodbyes(episode), do: Queries.goodbyes(episode))

  @doc "An episode's disclosure log, newest first."
  @spec disclosures(pos_integer()) :: [Oneiroi.Janus.Store.Disclosure.t()]
  defexport(disclosures(episode), do: Queries.disclosures(episode))

  @doc "Every judge's judgments of an episode's runs from `offset` on: the panel's view and the archive's."
  @spec all_judgments(pos_integer(), non_neg_integer()) :: [Oneiroi.Janus.Store.Judgment.t()]
  defexport(all_judgments(episode, offset), do: Queries.all_judgments(episode, offset))

  @doc "An episode's tag definitions, every state, by number (janus#68)."
  @spec tags(pos_integer()) :: [Oneiroi.Janus.Store.Tag.t()]
  defexport(tags(episode), do: Queries.tags(episode))

  @doc "An episode's tag set (janus#68): its accepted, live tags, by number, each its id, slug and definition."
  @spec tag_set(pos_integer()) :: [
          %{tag_id: String.t(), slug: String.t(), definition: String.t()}
        ]
  defexport(tag_set(episode), do: Queries.tag_set(episode))

  @doc "One judge's own live tag applications in an episode (janus#68): theirs alone."
  @spec tag_applications(pos_integer(), String.t()) :: [Oneiroi.Janus.Store.TagApplication.t()]
  defexport(tag_applications(episode, party), do: Queries.tag_applications(episode, party))

  @doc ~S"""
  Every judge's live tag applications of an episode, the runs from
  `offset` on and her baseline's (janus#68): the room's view, once it
  opens, and the archive's. Applications only, never a count.
  """
  @spec all_tag_applications(pos_integer(), non_neg_integer()) :: [
          Oneiroi.Janus.Store.TagApplication.t()
        ]
  defexport(all_tag_applications(episode, offset),
    do: Queries.all_tag_applications(episode, offset)
  )

  @doc "A workspace thread's entries, in the stream's order (janus#54)."
  @spec thread(pos_integer(), String.t()) :: [Oneiroi.Janus.Store.ThreadEntry.t()]
  defexport(thread(episode, step), do: Queries.thread(episode, step))

  @doc "How many entries each of an episode's threads holds (janus#54)."
  @spec thread_counts(pos_integer()) :: %{required(String.t()) => non_neg_integer()}
  defexport(thread_counts(episode), do: Queries.thread_counts(episode))
end
