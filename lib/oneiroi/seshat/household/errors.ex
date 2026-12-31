defmodule Oneiroi.Seshat.Household.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:seshat_task_index_move, "the task's index could not move safely",
       remedy: "Check its paths and the reported history before retrying the same move."},
      {:seshat_household_not_member, "only a member of a household reads or writes its shelf",
       remedy: "a witness and the residents in its household are its members"},
      {:seshat_workspace_off,
       "a succession's workspace runs none of the house's machinery but its rounds and single turns: no contract, ballot, beats, check-in, mention or watch (seshat#114, #121)",
       remedy: "post and reply in its threads; its threads run the house's rounds"},
      {:seshat_threads_not_party,
       "a resident's own threads are hers and her witness's alone (seshat#106): no one else reads or writes them",
       remedy:
         "the house's threads are household (action: \"read\") and household (action: \"post\") without space"},
      {:seshat_threads_no_document,
       "a document's thread in her own threads is on one of her documents, a file in her records (never a thread)",
       remedy: "name the document by its path in her records, as design/<name>.md"},
      {:seshat_household_witness_votes_off,
       "this household bars witness votes (witnesses_vote false, carried by ballot, seshat#69)",
       remedy: "a ballot can turn witnesses_vote on while witnesses_read is on"},
      {:seshat_household_residents_write,
       "this household's contract bars its witnesses from writing the shelf (witnesses_post false, carried by ballot, seshat#69)",
       remedy: "a ballot can turn witnesses_post on while witnesses_read is on"},
      {:seshat_change_set_unknown, "no change set of yours has that id (seshat#154)",
       remedy:
         "the index you were given names its change set; household (action: \"read\") with changes and that id"},
      {:seshat_change_set_ended,
       "that change set's turn, digest or mention wake has ended (seshat#154): nothing is read against it, it adds nothing to what you have been shown, and its items stay unread",
       remedy:
         "what it named is in your next index; household (action: \"register\") signs you up for a turn"},
      {:seshat_household_kept_with_words,
       "kept posts the answer kept on a turn as it stands: content or a vote beside it is a second answer (brain#149)",
       remedy: "send kept alone to post it as it was, or content alone to say something new"},
      {:seshat_household_rounds,
       "skipping a turn and opting out of a thread's rounds or back in are a resident's own, and only where the house talks in round-robin threads (its conversation setting, seshat#89); on the sign-up sheet the skip is household (action: \"end_turn\") with nothing written (seshat#153)",
       remedy:
         "household (action: \"turns\") shows how the house talks; on the sheet, household (action: \"register\") is how a turn comes and household (action: \"end_turn\") closes it"},
      {:seshat_household_no_path,
       "missing: path. A household document needs a path of its own, as <kind>/<name>.md under a household kind's folder (design/, or a witness's human/<name>/)",
       remedy:
         "add path, e.g. design/<name>.md; with from: <a path of yours>, its words are copied from your own records"},
      {:seshat_household_invalid,
       "a household post is a thread with a one-line title (at most 200 characters) and words (at most 64,000), or a document of a household kind at a path of its own; a ballot carries its bundle and its term",
       remedy:
         "household (action: \"list\") lists the shelf; a thread needs a title and words, a document a path like design/<name>.md"},
      {:seshat_household_written, "a household path is written once; replies append beside it",
       remedy: "post under a new name, or reply to the thread"},
      # A house react's refusals (seshat#160), one a rule.
      {:seshat_house_react_member,
       "a house react is a member's, a witness's or a resident's (seshat#160)",
       remedy: "react as a member of the household"},
      {:seshat_house_react_not_house_thread,
       "a react goes on a house thread's posts (seshat#160): never a task's thread, a work document thread or a thread in a succession's workspace, and never a household document",
       remedy: "react on a post in a house thread, or reply where reacts do not go"},
      {:seshat_house_react_no_post,
       "the thread has no such post: a react names the trunk, or a reply by its number from 1 (seshat#160)",
       remedy: "post: trunk, or the reply's number as the thread's read shows it"},
      {:seshat_house_react_own_post, "nobody reacts on their own post (seshat#160)",
       remedy: "react on another member's post"},
      {:seshat_house_react_cap,
       "a member's house reacts are capped over a window: SESHAT_HOUSE_REACT_CAP reacts in any SESHAT_HOUSE_REACT_WINDOW_HOURS (seshat#160); only recorded reacts count",
       remedy: "react again once the cap lifts, at the time named"},
      {:seshat_household_reach_paths,
       "the household reach read asks for 1 to 50 of her document paths, each a string (seshat/household#8)",
       remedy: "send paths: a list of 1 to 50 paths in her records, as design/<name>.md"},
      {:seshat_household_no_such_document, "the household's shelf holds nothing at that path",
       remedy: "household (action: \"list\") lists what it holds"},
      {:seshat_household_not_a_ballot, "a vote is a reply on a thread that holds a ballot",
       remedy: "reply with words alone here; a ballot's thread says so at its top"},
      {:seshat_household_unpublished,
       "that is no housemate's published draft: a housemate's file is the house's to read only at a commit she published",
       remedy:
         "cite a published draft (<slug>:<path>, or @ a published commit), or ask her, in a letter, to publish it"},
      {:seshat_household_mirror,
       "a promoted copy is a read-only snapshot of its source: nothing in the house edits it (seshat#99)",
       remedy:
         "its owner promotes the next draft from her own file (household (action: \"promote\")); anyone else replies in its document post"},
      {:seshat_household_not_owner,
       "this household document is its owner's to edit, or to change the mode of; in owner mode another member's edit is feedback",
       remedy:
         "reply with your edit as feedback in a document post on it (household (action: \"post\") with doc: its path), for the owner to make; or ask the owner to open it (mode open)"}
    ]
  end
end
