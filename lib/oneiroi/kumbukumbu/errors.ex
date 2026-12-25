defmodule Oneiroi.Kumbukumbu.Errors do
  @moduledoc """
  The system's error kinds (conventions §8): each kind, its meaning and
  its remedy, as `Oneiroi.Kumbukumbu.errors/0` registers them. Kept apart
  from the export module so the boundary reads as its surface and this
  as its vocabulary.
  """

  @doc "The error kinds more than one subsystem builds, or only the facade does; each subsystem declares its own (apsu#93)."
  @spec all() :: [tuple()]
  def all do
    [
      {:kumbukumbu_no_such_session, "no session with that key is open for the resident",
       remedy: "open one, or read the key off the session list"},
      {:kumbukumbu_kind_invalid, "the session kind is not one memory captures",
       remedy:
         "main, free_time or hands; an adapter's and an import's are opened by their own routes, and a regression session is never captured (spec §6.4)"},
      {:kumbukumbu_domain_invalid,
       "a message's domain is a slug (a letter, then letters, digits or hyphens, at most 32) of a person's life, the person an account or resident by id, on a turn by its ref",
       remedy:
         "name the domain as a slug (recovery, business, family), or none for the common room"},
      {:kumbukumbu_no_such_failure, "no open capture failure has that turn ref",
       remedy: "read the open failures; one already resolved is resolved"},
      {:kumbukumbu_not_the_resident, "bookmarks are the resident's words (spec §6.3)",
       remedy: "a witness proposes a bookmark and the resident writes or accepts it"},
      {:kumbukumbu_citation_control_refused,
       "the citation control could not change that occurrence",
       remedy: "in your own bookmark, name an eligible occurrence or its target and give a note"},
      {:kumbukumbu_no_such_bookmark, "no bookmark has that number", remedy: "read the index"},
      {:kumbukumbu_domain_undeclared,
       "that domain is not declared in the agreement in force: a domain is named only once the dyad has declared it with its policy (kumbukumbu#90, agathos-daimon#57)",
       remedy:
         "name one of the declared domains, or none for the common room; a new domain is declared in the agreement first"},
      {:kumbukumbu_no_such_letter, "no house letter has that number",
       remedy: "list the letters; a reply answers one that was sent"},
      {:kumbukumbu_target_invalid,
       "a tagging targets a row of a taggable kind that exists (kumbukumbu#127): a bookmark, a conversation, a turn, a position, a prediction, a date, a figure, a document, a journal day or row, a habit or a seed",
       remedy:
         "bookmark, position, prediction, date, habit or seed by number, conversation by session key, turn by ref, figure by key, document by path, journal by <day> or <day>/<n>"},
      {:kumbukumbu_embedding_mismatch,
       "the provider answered vectors that do not fit the texts sent: another count, or another width",
       remedy:
         "the embedding model and KUMBUKUMBU_EMBEDDING_WIDTH disagree; the refresh changed nothing and runs again on the next turn"},
      {:kumbukumbu_command_refused,
       "the command was refused before memory read it: an actor, an instant or a decision's note was missing",
       remedy: "a decision carries a note; the details name what was missing"},
      {:kumbukumbu_recall_batch_failed,
       "one batch of a turn's recall ran past KUMBUKUMBU_RECALL_BATCH_MS or lost its connection, so its paragraphs recalled nothing this turn, said so in the turn's record; every other batch and the turn went on (kumbukumbu#251)",
       remedy:
         "the platform's; the next turn reads the batch afresh. Raise KUMBUKUMBU_RECALL_BATCH_MS if batches are slow for want of an index"},
      # A coder's conversation (kumbukumbu#169-#171). Each refusal's
      # short word rides in `details.refusal`.
      {:kumbukumbu_runtime_mismatch,
       "a coder adapter is bound to its runtime at registration, and the request named another (kumbukumbu#169)",
       remedy:
         "send the runtime the adapter's token is bound to, or none; a second runtime is its own adapter, registered for it"},
      {:kumbukumbu_no_such_delegation,
       "no delegation with that id was registered for the resident (kumbukumbu#170)",
       remedy: "end the run under the id its registration gave back"},
      {:kumbukumbu_dispatch_failed,
       "the command did not complete: the event store failed, or a projection did not catch up in time",
       remedy: "the platform's; retry, and read the cause on the log line"}
    ]
  end
end
