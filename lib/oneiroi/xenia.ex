defmodule Oneiroi.Xenia do
  @moduledoc """
  Inbound (spec §6.6): correspondence, for any platform and any
  resident. A third party's message arrives through an inbound adapter
  (a hands agent with the `reader` role, never the resident) or the
  witness's paste, and reaches the resident at once (F23 as amended
  2026-11-02), unless either party has blocked its sender, when it is
  counted and its words are never kept. The resident drafts replies; the
  witness approves or declines each with a note; an adapter or the
  witness sends an approved one and marks it sent, which is the receipt.
  The reader, mail, feeds and the digest of §6.6 are not built yet.
  """
  use Oneiroi.System, slug: :xenia

  # The correspondence port (xenia#25): a cited message or drafted reply
  # read for the library's follow.
  @behaviour Oneiroi.Seshat.Citations.Correspondence

  use Boundary,
    top_level?: true,
    deps: [
      Oneiroi,
      # Influencer (xenia#26 to #31): the bound resident's local day.
      Oneiroi.AgathosDaimon,
      # Influencer's review closes and its delivery finishes on the
      # queue, by the platform (xenia#28, #27), and a revision wakes her.
      Oneiroi.Sunna,
      # Routes (xenia#19): a route lands in a kind of her library, and
      # its definition is written into her repository.
      Oneiroi.Seshat,
      Oneiroi.SimaQian,
      Commanded,
      Commanded.Commands.Router,
      Commanded.Event.Handler,
      Commanded.Middleware,
      Commanded.Projections.Ecto,
      Commanded.Serialization.JsonDecoder,
      Ecto,
      Ecto.Changeset,
      Ecto.Multi,
      Ecto.Query,
      Ecto.Schema,
      Jason,
      # Presence's reads of Substack's public endpoints (xenia#26).
      Req,
      # Influencer's revision wake, off the request (xenia#28).
      Oban
    ],
    exports: []

  alias Oneiroi.Xenia.Inbox
  alias Oneiroi.Xenia.Influencer
  alias Oneiroi.Xenia.Presence
  alias Oneiroi.Xenia.Routing

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  # Presence's reads of Substack's public endpoints (xenia#26); its
  # writes never leave the witness's machine.
  @impl Oneiroi.Component
  def feature_flags, do: [:xenia_substack_off]

  @impl Oneiroi.Component
  def externals do
    [
      {:substack,
       adapter: Oneiroi.Xenia.Substack.Http,
       fake: Oneiroi.Xenia.Substack.Fake,
       kill_switch: :xenia_substack_off,
       classification: :operational}
    ]
  end

  @impl Oneiroi.Component
  def config,
    do: [
      {:substack_client, "XENIA_SUBSTACK_CLIENT",
       cast: &__MODULE__.cast_substack_client/1,
       default: "http",
       usage:
         "which Substack port presence reads through (xenia#26): http in every real build, fake in test (conventions §9)"},
      {:presence_accounts_max, "XENIA_PRESENCE_ACCOUNTS_MAX",
       cast: :integer,
       default: "50",
       tag: :bound,
       usage:
         "the most accounts a day's presence pass samples from the cursor (xenia#26); the count is drawn at random up to this, the witness's cap"},
      {:presence_cut_max, "XENIA_PRESENCE_CUT_MAX",
       cast: :integer,
       default: "50",
       tag: :bound,
       usage:
         "the most items each read cut takes, and the most interactions a pass may stage (xenia#26): each is drawn at random up to 10% of what it cuts from or this, whichever is lower"},
      {:presence_lookback_days, "XENIA_PRESENCE_LOOKBACK_DAYS",
       cast: :integer,
       default: "7",
       tag: :bound,
       usage:
         "how far back an account's first sample reaches, in days (xenia#26); after it, each sample collects everything since the last"},
      {:presence_release_minutes, "XENIA_PRESENCE_RELEASE_MINUTES",
       cast: :integer,
       default: "360",
       tag: :bound,
       usage:
         "the window an approved interaction is released within, at a random instant at least five minutes after approval (xenia#26): staggered so the day's interactions read as a reader's, not a scheduler's"},
      {:presence_uncertain_minutes, "XENIA_PRESENCE_UNCERTAIN_MINUTES",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage:
         "how long a presence send may stay claimed and unsettled before it becomes uncertain (xenia#27): never retried on its own, it goes to the witness to check Substack and settle; several of the reader's polls, long past a send that worked"}
    ]

  @doc false
  def cast_substack_client("http"), do: {:ok, :"Elixir.Oneiroi.Xenia.Substack.Http"}
  def cast_substack_client("fake"), do: {:ok, :"Elixir.Oneiroi.Xenia.Substack.Fake"}
  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  def cast_substack_client(other), do: {:error, "is #{inspect(other)}, expected http or fake"}

  @impl Oneiroi.Component
  defdelegate errors, to: Oneiroi.Xenia.Errors, as: :all

  # Influencer's revision wakes (xenia#28): a revise wakes the pass's
  # resident off the witness's request.
  @impl Oneiroi.Component
  def oban_queues, do: [{:xenia_influencer, []}]

  @impl Oneiroi.Component
  def children,
    do: [
      Oneiroi.Xenia.Projectors.Correspondence,
      Oneiroi.Xenia.Projectors.Routes,
      Oneiroi.Xenia.Projectors.Presence
    ]

  @doc "Receives a delivery of messages; each answers `{:ok, number}` or `{:ok, :duplicate}` or its refusal."
  @spec receive_messages(String.t(), [map()], Oneiroi.Actor.t()) ::
          {:ok, [term()]} | {:error, term()}
  defexport(receive_messages(resident_id, list, actor),
    do: Inbox.receive_messages(resident_id, list, actor)
  )

  @doc "Either party blocks an identity on a platform, with a note: its messages are counted, never kept."
  @spec block(String.t(), String.t(), String.t(), String.t() | nil, String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(block(resident_id, platform, identity, name, note, actor),
    do: Inbox.block(resident_id, platform, identity, name, note, actor)
  )

  @doc "The party who set a block lifts it, with a note."
  @spec unblock(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(unblock(resident_id, platform, identity, note, actor),
    do: Inbox.unblock(resident_id, platform, identity, note, actor)
  )

  @doc "The resident marks messages read."
  @spec mark(String.t(), [pos_integer()], Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(mark(resident_id, numbers, actor), do: Inbox.mark(resident_id, numbers, actor))

  @doc "The resident drafts a reply, to a message by number or to a named platform, account and recipient; returns its number."
  @spec draft_reply(String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(draft_reply(resident_id, attrs, actor),
    do: Inbox.draft_reply(resident_id, attrs, actor)
  )

  @doc "The witness approves (`true`) or declines a drafted reply, with a note."
  @spec decide_reply(String.t(), pos_integer(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(decide_reply(resident_id, number, approve?, note, actor),
    do: Inbox.decide_reply(resident_id, number, approve?, note, actor)
  )

  @doc "An adapter or the witness marks an approved reply sent, with where it now is: the receipt."
  @spec mark_sent(String.t(), pos_integer(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(mark_sent(resident_id, number, url, actor),
    do: Inbox.mark_sent(resident_id, number, url, actor)
  )

  @doc "Messages, newest first; `state` narrows to received or blocked."
  @spec messages(String.t(), String.t() | nil) :: [map()]
  defexport(messages(resident_id, state), do: Inbox.messages(resident_id, state))

  @doc "One message by number, or nil."
  @spec message(String.t(), pos_integer()) :: map() | nil
  defexport(message(resident_id, number), do: Inbox.message(resident_id, number))

  @doc "A cited message by number, received or blocked, or nil (the correspondence port, xenia#25)."
  @impl Oneiroi.Seshat.Citations.Correspondence
  @spec cited_message(String.t(), pos_integer()) :: map() | nil
  defexport(cited_message(resident_id, number), do: Inbox.message(resident_id, number))

  @doc "A cited drafted reply by number, or nil (the correspondence port, xenia#25)."
  @impl Oneiroi.Seshat.Citations.Correspondence
  @spec cited_reply_draft(String.t(), pos_integer()) :: map() | nil
  defexport(cited_reply_draft(resident_id, number),
    do: resident_id |> Inbox.replies(nil) |> Enum.find(&(&1.number == number))
  )

  @doc "The blocked identities, each with who blocked it and why."
  @spec blocks(String.t()) :: [map()]
  defexport(blocks(resident_id), do: Inbox.blocks(resident_id))

  @doc "Replies, newest first; `state` narrows to drafted, approved, declined or sent."
  @spec replies(String.t(), String.t() | nil) :: [map()]
  defexport(replies(resident_id, state), do: Inbox.replies(resident_id, state))

  @doc "The reader's two allowlists (xenia#16): the sites it may reach to read correspondence and to research, as the witness set them or the defaults."
  @spec reader_sites(String.t()) :: %{
          scrape: [String.t()],
          research: [String.t()],
          set_at: DateTime.t() | nil
        }
  defexport(reader_sites(resident_id), do: Inbox.reader_sites(resident_id))

  @doc "Sets the reader's two allowlists (xenia#16); the witness's alone."
  @spec set_reader_sites(String.t(), [String.t()], [String.t()], Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_reader_sites(resident_id, scrape, research, actor),
    do: Inbox.set_reader_sites(resident_id, scrape, research, actor)
  )

  @doc "What waits on the witness here: the replies to approve."
  @spec needs_you(String.t()) :: %{replies: non_neg_integer()}
  defexport(needs_you(resident_id), do: Inbox.needs_you(resident_id))

  @doc "Every route of the house for the resident, the built-ins then hers, each with whether it can fire and why not (xenia#19)."
  @spec routes(String.t()) :: [map()]
  defexport(routes(resident_id), do: Routing.routes(resident_id))

  @doc "The kinds a route of hers may land in (xenia#19)."
  @spec route_landing_kinds(String.t()) :: [String.t()]
  defexport(route_landing_kinds(resident_id), do: Routing.landing_kinds(resident_id))

  @doc "Her routes' runs, newest first (xenia#19)."
  @spec route_runs(String.t()) :: [map()]
  defexport(route_runs(resident_id), do: Routing.runs(resident_id))

  @doc "Defines or rewrites a route of hers against the safe subset, either party (xenia#19)."
  @spec define_route(String.t(), map(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(define_route(resident_id, attrs, note, actor),
    do: Routing.define(resident_id, attrs, note, actor)
  )

  @doc "Asks a run of a route of hers, either party (xenia#19)."
  @spec ask_route(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(ask_route(resident_id, key, note, actor),
    do: Routing.ask(resident_id, key, note, actor)
  )

  @doc "A run's reading lands in its route's kind (xenia#19), the reader's or the witness's."
  @spec land_route(String.t(), pos_integer(), String.t() | nil, String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(land_route(resident_id, number, title, text, actor),
    do: Routing.land(resident_id, number, title, text, actor)
  )

  @doc "A run the reader could not do, and why (xenia#19)."
  @spec fail_route(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(fail_route(resident_id, number, reason, actor),
    do: Routing.fail(resident_id, number, reason, actor)
  )

  @doc "What the reader is given: every route with its runner, state and what waits, and the profiles (xenia#19)."
  @spec reader(String.t()) :: map()
  defexport(reader(resident_id), do: Routing.reader(resident_id))

  @doc "The profiles her routes read through, with the routes bound to each; never a credential (xenia#19)."
  @spec profiles(String.t()) :: [map()]
  defexport(profiles(resident_id), do: Routing.profiles(resident_id))

  @doc "The witness makes or names a profile (xenia#19)."
  @spec set_profile(String.t(), map(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_profile(resident_id, attrs, note, actor),
    do: Routing.set_profile(resident_id, attrs, note, actor)
  )

  @doc "The witness revokes a profile; its routes stay, unable to fire (xenia#19)."
  @spec revoke_profile(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(revoke_profile(resident_id, key, note, actor),
    do: Routing.revoke_profile(resident_id, key, note, actor)
  )

  @doc "The witness restores a revoked profile (xenia#19)."
  @spec restore_profile(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(restore_profile(resident_id, key, note, actor),
    do: Routing.restore_profile(resident_id, key, note, actor)
  )

  # ---- presence: the influencer plugin (xenia#26 to #31) ----

  @doc "Presence's switch and handle, and the follow list's last fetch."
  @spec presence(String.t()) :: map()
  defexport(presence(resident_id), do: Presence.settings(resident_id))

  @doc "The witness turns presence on or off and names the Substack handle it reads from."
  @spec set_presence(String.t(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_presence(resident_id, enabled, handle, actor),
    do: Presence.set(resident_id, enabled, handle, actor)
  )

  @doc "Fetches the follow list again, verified against the profile's own count."
  @spec refresh_follows(String.t(), Oneiroi.Actor.t()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  defexport(refresh_follows(resident_id, actor), do: Presence.refresh_follows(resident_id, actor))

  @doc "The follow list with its mask and last samples."
  @spec presence_accounts(String.t()) :: [Oneiroi.Xenia.Store.PresenceAccount.t()]
  defexport(presence_accounts(resident_id), do: Presence.accounts(resident_id))

  @doc "The witness masks an account, with its reason."
  @spec exclude_account(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(exclude_account(resident_id, key, reason, actor),
    do: Presence.exclude(resident_id, key, reason, actor)
  )

  @doc "The witness lifts a mask, with a note."
  @spec include_account(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(include_account(resident_id, key, note, actor),
    do: Presence.include(resident_id, key, note, actor)
  )

  @doc "The witness attests a precondition of enabling influencer: `subscription` or `mask` (xenia#26)."
  @spec attest_presence(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(attest_presence(resident_id, what, note, actor),
    do: Presence.attest(resident_id, what, note, actor)
  )

  @doc "Influencer's preconditions for one resident, each named with whether it is met (xenia#26)."
  @spec influencer_preconditions(String.t()) :: [map()]
  defexport(influencer_preconditions(resident_id),
    do: Influencer.preconditions_for(resident_id)
  )

  @doc "The resident reads an item of a named pass whole (brain/bookmarks#3)."
  @spec presence_read(String.t(), term(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(presence_read(resident_id, pass, item, actor),
    do: Presence.read(resident_id, pass, item, actor)
  )

  @doc "The resident stages an interaction for an item read in a named pass; returns its number."
  @spec stage_interaction(String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(stage_interaction(resident_id, attrs, actor),
    do: Presence.stage(resident_id, attrs, actor)
  )

  @doc "The witness approves, asks a revision of, or passes over an interaction (xenia#28)."
  @spec decide_interaction(
          String.t(),
          pos_integer(),
          String.t(),
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(decide_interaction(resident_id, number, decision, comment, actor),
    do: Influencer.decide(resident_id, number, decision, comment, actor)
  )

  @doc "\"Close the day; the rest don't go\": his, for one pass (xenia#28)."
  @spec close_presence_day(String.t(), pos_integer(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(close_presence_day(resident_id, pass, actor),
    do: Influencer.close_day(resident_id, pass, actor)
  )

  @doc "Interactions by state, newest first, each with the item it answers."
  @spec presence_interactions(String.t(), [String.t()] | nil) :: [map()]
  defexport(presence_interactions(resident_id, states),
    do: Presence.interactions(resident_id, states)
  )

  @doc "The latest passes with their reads."
  @spec presence_passes(String.t(), pos_integer()) :: [map()]
  defexport(presence_passes(resident_id, limit), do: Presence.passes(resident_id, limit))

  @doc "What the reader may claim now, for the reader (xenia#27, #28); one task's when named."
  @spec presence_due(String.t(), pos_integer() | nil) :: [map()]
  defexport(presence_due(resident_id, task \\ nil), do: Influencer.due(resident_id, task))

  @doc "The reader claims an interaction before posting it, with its attempt token (xenia#27)."
  @spec claim_interaction(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(claim_interaction(resident_id, number, token, actor),
    do: ok(Influencer.claim(resident_id, number, token, actor))
  )

  @doc "A claim settled sent (the reader, with its token), or one nobody settled (the witness)."
  @spec interaction_sent(
          String.t(),
          pos_integer(),
          String.t() | nil,
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(interaction_sent(resident_id, number, url, token, actor),
    do:
      Influencer.settled(resident_id, Presence.mark_sent(resident_id, number, url, token, actor))
  )

  @doc "A claim settled failed, saying whether anything reached Substack (`no` or `unknown`)."
  @spec interaction_failed(
          String.t(),
          pos_integer(),
          String.t(),
          String.t() | nil,
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(interaction_failed(resident_id, number, reason, posted, token, actor),
    do:
      Influencer.settled(
        resident_id,
        Presence.fail(resident_id, number, reason, posted, token, actor)
      )
  )

  @doc "His retry of a failure that reached nothing (xenia#27)."
  @spec retry_interaction(String.t(), pos_integer(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(retry_interaction(resident_id, number, note, actor),
    do: Influencer.settled(resident_id, Presence.retry(resident_id, number, note, actor))
  )

  defp ok({:ok, _events}), do: :ok
  defp ok(other), do: other
end
