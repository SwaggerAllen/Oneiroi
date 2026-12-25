defmodule Oneiroi.Sunna.Questions.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sunna_queue_listen_not_house,
       "a step listens only in her household's queue (sunna#216): a succession workspace's queue has no listening",
       remedy:
         "block it with a reason, or ask a question beside it (queue (action: \"question\")); in your house queue, listen there"},
      {:sunna_queue_listen_no_request,
       "a listen names a question or source of yours by its number (sunna#216): there is none of that number",
       remedy:
         "list yours with research (action: \"list\"), oracle (action: \"list\") or source (action: \"external_list\") and name one"},
      {:sunna_queue_listen_no_fetch,
       "an external source is fetched many times, so a listen on one needs a fetch outstanding as it starts (sunna#216)",
       remedy:
         "ask for a fetch with source (action: \"external_fetch\") first, then listen for it"},
      {:sunna_queue_listen_settled,
       "a listen could never be satisfied (sunna#216): the question is already settled, or its answer is already here",
       remedy:
         "read the answer with letter (action: \"list\") by its number; nothing more will come for it"},
      {:sunna_queue_listen_no_letter,
       "a reply is listened for by a letter of yours (sunna#216): there is no letter of that number in your store",
       remedy: "name the letter you sent by its number, as letter (action: \"list\") shows it"}
    ]
  end
end
