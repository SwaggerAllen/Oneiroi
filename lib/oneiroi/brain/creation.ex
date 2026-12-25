defmodule Oneiroi.Brain.Creation do
  @moduledoc """
  The creation flow's model calls (`systems/brain/creation.md`): before
  first contact, a draft of one identity file ("Write it with me"), a
  draft of every gift's file from one prompt, suggested trials, and a
  read of a draft against its gift's guidance, all under the `drafting`
  purpose and returned, never written. This module is the subsystem's
  facade.
  """
  use Boundary,
    deps: [
      Oneiroi,
      Oneiroi.Brain.Error,
      Oneiroi.AgathosDaimon,
      Oneiroi.Nisaba
    ],
    exports: []

  use Oneiroi.Subsystem, system: :brain, slug: :creation

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def config,
    do: [
      {:draft_model, "BRAIN_DRAFT_MODEL",
       default: "z-ai/glm-5.3",
       usage:
         "the model that drafts in the creation flow: the prompt path, Write it with me and suggested trials (agathos-daimon#42); big enough to write a person, cheap enough to start one"}
    ]

  @doc false
  def errors,
    do: [
      {:brain_file_unknown, "the file is not one of the resident's identity files",
       remedy: "draft one of the identity files the resident system names"},
      {:brain_creation_closed, "the resident has woken, so the gifts are no longer drafted whole",
       remedy:
         "after first contact a change is a proposal: draft one file with Write it with me and propose it"},
      {:brain_read_unreadable, "the read came back in a form the notes could not be read from",
       remedy: "ask for the read again; the call was billed under drafting"},
      {:brain_trials_unreadable,
       "the suggested trials came back in a form the trials could not be read from",
       remedy: "ask again; the call was billed under drafting"}
    ]

  alias Oneiroi.Brain.Creation.Drafting
  alias Oneiroi.Brain.Creation.Gifts

  @doc "Drafts an identity file from the witness's prompt under the drafting purpose; returned, not written."
  @spec draft(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, Drafting.draft()} | {:error, term()}
  defexport(draft(resident_id, file, prompt, actor),
    do: Drafting.draft(resident_id, file, prompt, actor)
  )

  @doc "The generator (agathos-daimon#39): a draft of every gift's file from the witness's prompt."
  @spec generate(String.t(), String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(generate(resident_id, prompt, actor), do: Gifts.generate(resident_id, prompt, actor))

  @doc "Suggested trials (agathos-daimon#42), drafted from her files so far and the witness's note."
  @spec suggest_trials(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(suggest_trials(resident_id, note, actor),
    do: Gifts.suggest_trials(resident_id, note, actor)
  )

  @doc "Get a read (agathos-daimon#40): notes on one gift's draft against its guidance."
  @spec read(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(read(resident_id, file, content, actor),
    do: Gifts.read(resident_id, file, content, actor)
  )
end
