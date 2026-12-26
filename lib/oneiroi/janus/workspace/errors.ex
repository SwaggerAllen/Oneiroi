defmodule Oneiroi.Janus.Workspace.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:janus_step_invalid, "a step she finishes is pool, questions or c0",
       remedy:
         "name pool when your picks are done, questions when your questions are, c0 when your choices for C0 are"},
      {:janus_empty_text, "the message has no words (janus#130)",
       remedy: "write what you want to say"},
      {:janus_text_too_long, "the message is longer than 4,000 characters (janus#130)",
       remedy: "say it in fewer words, or in two messages"},
      {:janus_thread_closed,
       "this step's thread takes no messages: her succession has no open workspace for it, or it has ended and every thread of it is history (janus#140)",
       remedy: "read it as it stands"},
      {:janus_step_no_thread,
       "that step has no thread: talk there would break the step's rule (janus#139)",
       remedy:
         "the refusal's `why` says which rule: judging is blind until the reveal, the encounter hers and the nominee's alone; speak in another step's thread"},
      {:janus_not_a_member, "a judge is a member of her household, and not her",
       remedy: "invite someone in the house"}
    ]
  end
end
