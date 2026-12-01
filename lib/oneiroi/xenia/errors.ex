defmodule Oneiroi.Xenia.Errors do
  @moduledoc """
  The system's error kinds (conventions §8): each kind, its meaning and
  its remedy, as `Oneiroi.Xenia.errors/0` registers them. Kept apart
  from the export module so the boundary reads as its surface and this
  as its vocabulary.
  """

  @doc "Every error kind this system builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:xenia_sites_invalid,
       "an allowlist is at most 50 entries, each an origin (https://host, a port at most) or *",
       remedy: "give origins without paths, or * for any site"},
      {:xenia_not_allowed,
       "the inbound adapter or the witness delivers; either party blocks; the resident marks and drafts; the witness approves replies",
       remedy: "do this as the party it belongs to"},
      {:xenia_message_invalid,
       "a message names its platform (a lowercase slug), the account, its id there, its sender and when it was sent, and carries words of at most 64 KiB",
       remedy: "send every field; one line each, the words whole"},
      {:xenia_batch_too_large, "a delivery carries at most 40 messages",
       remedy: "send the rest in another delivery"},
      {:xenia_no_such_message, "no message the resident can answer has that number",
       remedy: "read the correspondence; a blocked sender's message has nothing to answer"},
      {:xenia_already_decided, "the reply was already approved or declined",
       remedy: "read where it stands; a decision is not made twice"},
      {:xenia_block_invalid,
       "a block is a platform (a lowercase slug) and an identity on it, one line",
       remedy: "name the platform and the address or account"},
      {:xenia_no_such_block, "nobody is blocked with that identity on that platform",
       remedy: "read the blocks"},
      {:xenia_not_yours, "a block is lifted only by the party who set it",
       remedy: "ask them; their boundary is theirs to lift"},
      {:xenia_reply_invalid,
       "a reply is words of at most 20,000 characters to a message that reached the resident, or to a named platform, account and recipient",
       remedy: "say what to send, and where"},
      {:xenia_no_such_reply, "no reply has that number", remedy: "read the replies"},
      {:xenia_not_supersedable,
       "only a draft still waiting for the witness can be replaced by a newer one",
       remedy: "read the replies; an approved, declined or sent reply stands as it is"},
      {:xenia_reply_not_approved, "only an approved reply is sent",
       remedy: "the witness approves it first"},
      {:xenia_route_invalid,
       "a route of hers is a source, asked on request, with a key of 2 to 40 lowercase letters, digits or -, a prompt of at most 4,000 characters, bound to a profile that stands, landing in a kind she writes whose approval stays in the house",
       remedy:
         "a sink, a schedule, a new profile and a kind that leaves the house are the witness's to enable; name what exists"},
      {:xenia_route_unable, "the route cannot fire: its profile is revoked or gone",
       remedy: "the witness restores the profile, or the route is bound to one that stands"},
      {:xenia_no_such_route, "no route of hers, or no open run, has that name or number",
       remedy: "read the routes; a built-in is asked through its own tool"},
      {:xenia_profile_invalid,
       "a profile is a key of 2 to 40 lowercase letters, digits or -, and exactly one origin (https://host)",
       remedy: "name one origin; a profile never spans two"},
      {:xenia_presence_invalid,
       "presence takes a Substack handle (lowercase letters, digits, _ or -); an interaction is a like, a restack or a comment with its words; a decision is approve, revise (with the comment that says how) or pass",
       remedy: "name the handle, the kind, or the decision as asked"},
      {:xenia_presence_unverified,
       "the follow list did not match the count the profile claims, so it was not recorded",
       remedy: "fetch it again later; the last list that verified stands meanwhile"},
      {:xenia_substack_failed, "Substack did not answer the read",
       remedy: "it is retried on the next pass; nothing was recorded from it"},
      {:xenia_no_such_account, "no account on the follow list has that key",
       remedy: "read the follow list"},
      {:xenia_presence_drawn, "today's pass was drawn already", remedy: "read it"},
      {:xenia_presence_not_drawn, "that item is in no pass of hers, or no pass has been drawn",
       remedy: "read today's pass for what it holds"},
      {:xenia_presence_unread,
       "every interaction is earned by a read: that item was not read whole this pass",
       remedy: "read it with presence_read first"},
      {:xenia_presence_account_today,
       "one interaction per account per day: that account has one already",
       remedy:
         "choose the one piece that earned it, revising the staged one if it is still waiting"},
      {:xenia_presence_cap, "this pass has staged as many interactions as it may",
       remedy: "the cap may go unmet but not over; revise one still waiting instead"},
      {:xenia_no_such_interaction, "no interaction has that number", remedy: "read the queue"},
      {:xenia_presence_not_approved, "only an approved interaction is sent",
       remedy: "the witness approves it first"},
      {:xenia_dispatch_failed,
       "the command was not recorded: the command bus refused it or failed before the inbox decided",
       remedy:
         "refused is a command without its actor, instant or note, or with a field past its bound (its `_too_long` names the field), a bug in the caller or an over-long value; anything else is the event store's"}
    ]
  end
end
