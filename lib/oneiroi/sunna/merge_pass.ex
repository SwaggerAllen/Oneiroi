defmodule Oneiroi.Sunna.MergePass do
  @moduledoc """
  Merging a task's pull request into staging (systems/sunna/merge_pass.md): the merge review, the auto-merge gate and the merge pass.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Rules,
      Oneiroi.Sunna.Queue
    ],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :merge_pass

  alias Oneiroi.Sunna.MergePass.AutoMerge
  alias Oneiroi.Sunna.MergePass.Pass

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:auto_merge_staging, "SUNNA_AUTO_MERGE_STAGING",
       cast: &__MODULE__.cast_on_off/1,
       default: "on",
       usage:
         "whether the platform merges a task's pull request into staging once its gate holds (sunna#182, brain#169): on or off. Off is the flow before it exactly: a person merges and the merge watch settles the review (sunna#118)"},
      {:auto_merge_check_seconds, "SUNNA_AUTO_MERGE_CHECK_SECONDS",
       cast: :integer,
       default: "120",
       tag: :measured,
       usage:
         "how often the platform checks again a merge's review into staging whose pull request it has not merged yet, CI's end among what it waits on (sunna#182, brain#169): GitHub tells nothing here, so it asks. Rounded up to whole minutes by the tick that carries it. CI's runs take minutes, so two is soon enough and a rate limit away from trouble"}
    ]
  end

  @doc false
  def cast_on_off("on"), do: {:ok, true}
  def cast_on_off("off"), do: {:ok, false}
  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  def cast_on_off(other), do: {:error, "is #{inspect(other)}, expected on or off"}
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `AutoMerge.candidates/0`."
  defexport(auto_merge_candidates(), do: AutoMerge.candidates())

  @doc "See `AutoMerge.gate/3`."
  defexport(auto_merge_gate(household_id, number, act_id),
    do: AutoMerge.gate(household_id, number, act_id)
  )

  @doc "See `Pass.claim/1`."
  defexport(pass_claim(household_id), do: Pass.claim(household_id))

  @doc "See `Pass.eligible/1`."
  defexport(pass_eligible(household_id), do: Pass.eligible(household_id))

  @doc "See `Pass.finish/1`."
  defexport(pass_finish(household_id), do: Pass.finish(household_id))

  @doc "See `Pass.households/0`."
  defexport(pass_households(), do: Pass.households())

  @doc "See `Pass.mark_dirty/1`."
  defexport(pass_mark_dirty(household_id), do: Pass.mark_dirty(household_id))

  @doc "See `Pass.recover/0`."
  defexport(pass_recover(), do: Pass.recover())

  @doc "See `Pass.rerun_spent?/3`."
  defexport(pass_rerun_spent?(household_id, task, head),
    do: Pass.rerun_spent?(household_id, task, head)
  )

  @doc "See `Pass.seen/2`."
  defexport(pass_seen(household_id, fingerprint), do: Pass.seen(household_id, fingerprint))
end
