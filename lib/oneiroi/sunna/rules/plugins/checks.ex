defmodule Oneiroi.Sunna.Rules.Plugins.Checks do
  @moduledoc """
  An activity plugin's own checks, before it ships (sunna/queue#38,
  #39): every variable its guidance names is declared, from the closed
  list of sources, with a budget, and a timing variable has the words
  for its absence; every state file it declares has starting contents,
  its fields name nothing a ledger or the queue guards, and the opening's
  own fields are among them; no setting is named for what a ledger or
  the queue guards, or for a holder (sunna/queue#36). Pure: the guidance's text is the caller's.
  A plugin with any problem does not ship; the registry's test holds
  every shipped manifest to none.
  """

  alias Oneiroi.Sunna.Rules.Plugins.Manifest

  # The task's timing (sunna/queue#36), each read with the words the
  # manifest gives for its absence.
  @timing ~w(scheduled_for time_zone closes_at)a
  @task ~w(number title)a
  @step ~w(act holder run)a
  # What a ledger or the queue guards (sunna/queue#39): no state field
  # may be named for one, since nothing is decided on a file's word.
  @guarded ~w(decision decisions approval approvals approved approve gate gates send sends sent
              claim claims claimed cursor)

  # A setting is held to the same words, and to the holder the queue
  # guards too (sunna/queue#36).
  @guarded_settings @guarded ++ ~w(holder holders assignee assignees)

  @doc "The words that name what a ledger or the queue guards (sunna/queue#39)."
  @spec guarded() :: [String.t()]
  def guarded, do: @guarded

  @doc "The timing variables (sunna/queue#36, #38)."
  @spec timing() :: [atom()]
  def timing, do: @timing

  @doc """
  Every problem with `manifest` and the text of its guidance (nil when it
  has none): `[%{check, name, words}]`, empty when it may ship.
  """
  @spec problems(Manifest.t(), String.t() | nil) :: [map()]
  def problems(%Manifest{} = m, text) do
    declared = Map.new(m.variables, &{to_string(&1.name), &1})

    undeclared(text, declared) ++
      Enum.flat_map(m.variables, &variable(&1, m)) ++
      Enum.flat_map(m.state_files, &state_file/1) ++ Enum.flat_map(m.settings, &setting/1)
  end

  # A setting carries no decision, approval, gate or holder (sunna/queue#36):
  # one named for what a ledger or the queue guards fails, as a state
  # field does (#39).
  defp setting(s) do
    name = to_string(Map.get(s, :name))

    if String.downcase(name) in @guarded_settings,
      do: [
        problem(
          :setting_guarded,
          name,
          "setting #{name} names what a ledger or the queue guards; a setting carries no decision, approval, gate or holder"
        )
      ],
      else: []
  end

  @doc "The `{{name}}` placeholders a text names, each once, in order."
  @spec placeholders(String.t() | nil) :: [String.t()]
  def placeholders(nil), do: []

  def placeholders(text),
    do: ~r/\{\{(\w+)\}\}/ |> Regex.scan(text) |> Enum.map(&List.last/1) |> Enum.uniq()

  defp undeclared(text, declared) do
    for name <- placeholders(text),
        not Map.has_key?(declared, name),
        do:
          problem(
            :undeclared_variable,
            name,
            "the guidance uses {{#{name}}}, which the manifest does not declare"
          )
  end

  defp variable(v, m) do
    name = to_string(v.name)

    source(v.source, name, m) ++
      budget(Map.get(v, :budget), name) ++ absence(v.source, Map.get(v, :absent), name)
  end

  defp source({:task, f}, _n, _m) when f in @task, do: []
  defp source({:step, f}, _n, _m) when f in @step, do: []
  defp source({:timing, f}, _n, _m) when f in @timing, do: []
  defp source({:opening, f}, _n, _m) when is_binary(f), do: []
  defp source(:turn_bound, _n, _m), do: []
  defp source({:setting, s}, _n, _m) when is_binary(s), do: []
  defp source({:read, r}, _n, _m) when is_binary(r), do: []
  defp source({:slot, s}, _n, _m) when is_binary(s), do: []

  defp source(:listing, n, %Manifest{run_folder: false}),
    do: [
      problem(
        :listing_without_folder,
        n,
        "{{#{n}}} reads a run folder's listing, and the manifest declares no run folder"
      )
    ]

  defp source(:listing, _n, _m), do: []
  defp source({:state, file}, n, m), do: state_source(m, file, nil, n)
  defp source({:state, file, field}, n, m), do: state_source(m, file, field, n)

  defp source(other, n, _m),
    do: [
      problem(
        :unknown_source,
        n,
        "{{#{n}}} is read from #{inspect(other)}, which is no source of the closed list"
      )
    ]

  defp state_source(m, file, field, n) do
    case Enum.find(m.state_files, &(&1.name == file)) do
      nil ->
        [
          problem(
            :undeclared_state_file,
            n,
            "{{#{n}}} reads #{file}, which the manifest does not declare"
          )
        ]

      f ->
        if is_nil(field) or field in Map.get(f, :fields, []),
          do: [],
          else: [
            problem(
              :undeclared_state_field,
              n,
              "{{#{n}}} reads #{file}'s #{field}, which it does not declare"
            )
          ]
    end
  end

  defp budget(b, _n) when is_integer(b) and b > 0, do: []
  defp budget(_b, n), do: [problem(:no_budget, n, "{{#{n}}} declares no budget in characters")]

  defp absence({:timing, _f}, words, n) when not is_binary(words) or words == "",
    do: [
      problem(
        :timing_without_absence,
        n,
        "{{#{n}}} is the task's timing, and the manifest gives no words for its absence"
      )
    ]

  defp absence(_source, _words, _n), do: []

  defp state_file(f) do
    fields = Map.get(f, :fields, [])

    contents =
      if is_binary(Map.get(f, :initial)),
        do: [],
        else: [
          problem(
            :no_starting_contents,
            f.name,
            "state file #{f.name} declares no starting contents"
          )
        ]

    scope =
      if Map.get(f, :scope) in [:root, :task],
        do: [],
        else: [
          problem(
            :state_file_scope,
            f.name,
            "state file #{f.name} is at the plugin's root or in the task's folder"
          )
        ]

    guarded =
      for field <- fields,
          String.downcase(field) in @guarded,
          do:
            problem(
              :state_field_guarded,
              field,
              "state field #{field} of #{f.name} names what a ledger or the queue guards"
            )

    opening =
      for field <- Map.get(f, :opening_fields, []),
          field not in fields,
          do:
            problem(
              :opening_field_undeclared,
              field,
              "the opening's field #{field} is not a declared field of #{f.name}"
            )

    contents ++ scope ++ guarded ++ opening
  end

  defp problem(check, name, words), do: %{check: check, name: to_string(name), words: words}
end
