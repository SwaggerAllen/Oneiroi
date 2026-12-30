defmodule Oneiroi.Sunna.Plugin do
  @moduledoc """
  An activity plugin's callbacks (sunna/queue#43): the code a manifest
  names by its `impl`, every one optional. The queue and the work line
  call them through the atom the manifest gives, never by name, so the
  pure rules and the scheduler name no plugin (sunna/work#9).

  Each takes the step's context, `ctx`, built by the work line
  (`Oneiroi.Sunna.Work.plugin_ctx/4`):

      %{
        household_id: String.t(),
        task: %{number, title, timing, owner},
        act: %{id, plugin, holder, settings},
        run: %{id, number} | nil,
        resident_id: String.t() | nil,
        state: %{file_name => %{citation, pin, frontmatter, body}},
        slots: %{name => result}
      }

  `resident_id` is the bound resident whose repository holds the
  plugin's state (sunna/queue#39); `state` is read as the holder, at one
  commit. Nothing in it says how the task was opened (sunna/queue#43).
  """

  @typedoc "A step's context, as `Oneiroi.Sunna.Work.plugin_ctx/4` builds it."
  @type ctx :: %{
          household_id: String.t(),
          task: map(),
          act: map(),
          run: map() | nil,
          resident_id: String.t() | nil,
          state: map(),
          slots: map()
        }

  @doc "The activation preconditions in a household (sunna/queue#34), each met or not."
  @callback preconditions(household_id :: String.t()) :: [
              %{key: String.t(), words: String.t(), met: boolean()}
            ]

  @doc """
  The plugin's opening (sunna/work#10 (3)), after setup and before the
  sources are read: what it records (its manifest's opening fields, which
  the platform writes into the task's state file), or a finish by its
  close rule so no turn starts, or a failure, which cuts the run before
  it reaches her. Run again on a retry, it finds what it already drew.
  """
  @callback opening(ctx()) :: {:ok, map()} | {:finish, String.t()} | {:error, String.t()}

  @doc "Whether the step has nothing to do as its layer opens (sunna/queue#35): yes, with the words the skip records."
  @callback nothing_to_do(ctx()) :: {:yes, String.t()} | :no

  @doc "The settlement before any drop of the task (sunna/queue#37); safe to run again."
  @callback settle(ctx()) :: :ok | {:error, String.t()}

  @doc "One of the platform's short reads the manifest names (sunna/queue#38), for the step's holder."
  @callback reads(name :: String.t(), ctx()) :: {:ok, String.t()} | {:error, term()}

  @doc """
  The step's finish words when its run ends and the platform closes it
  (sunna/queue#40), what the plugin records as it ends; the run's own
  words when it gives none.
  """
  @callback finish_note(ctx()) :: {:ok, String.t()} | {:error, String.t()}

  @optional_callbacks preconditions: 1,
                      opening: 1,
                      nothing_to_do: 1,
                      settle: 1,
                      reads: 2,
                      finish_note: 1
end
