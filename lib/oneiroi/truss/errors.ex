defmodule Oneiroi.Truss.Errors do
  @moduledoc """
  The truss system's error kinds (conventions §8): each kind, its
  meaning and its remedy, as `Oneiroi.Truss.errors/0` registers them.
  Each refusal sets `details.refusal` to its short word.
  """

  @doc "Every error kind this system builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:truss_no_such_request, "no permission prompt of yours has that id",
       remedy: "answer a prompt from the bell"},
      {:truss_decision_invalid, "an answer is allow or deny", remedy: "give one of the two"},
      {:truss_machine_invalid,
       "a daemon is registered under its machine's name: printable, 1 to 255 bytes",
       remedy: "name the machine"},
      {:truss_not_witnessed, "only her witness presses Try again on her coder's start (truss#10)",
       remedy: "act on a resident you witness"},
      {:truss_no_such_daemon, "no truss daemon of yours is registered with that token hash",
       remedy: "read the registrations"},
      {:truss_request_invalid,
       "a permission prompt names a coder registered on this machine, a known runtime and a subject this platform can place",
       remedy: "the details name the check; the daemon's configuration or the kit is out of step"},
      {:truss_release_missing,
       "no truss release for that version and target is served here (truss#3)",
       remedy:
         "read releases.json for the version this build serves; darwin-arm64, darwin-x86_64, linux-x86_64 and linux-arm64 are the targets, and an image built without its truss stage serves none"},
      {:truss_sweep_failed,
       "the sweep that expires unreported prompts and forgets old replay records failed",
       remedy: "the cause names the class; the next sweep, half a minute on, tries again"},
      {:truss_dispatch_failed,
       "the command was not recorded: the command bus refused it or failed before the prompt decided",
       remedy:
         "the cause names the class: refused is a command without its actor or instant, a bug in the caller; anything else is the event store's"}
    ]
  end
end
