defmodule Oneiroi.Brain.Tools.ToolFamilyGate do
  @moduledoc """
  The pre-registered comparison for the tool-family cutover (brain#197).
  A fixture executor supplies observed results for the registered prompt and
  probe. It owns resetting fixtures, calling the chosen build, and recording
  raw responses and observed state. This module schedules and scores that
  evidence. It does not select models, start an application, or authorize a run.

  Flat evidence is recorded on the pre-cutover build and carried forward as
  an artifact. Tool definitions from the flat build are never offered by the
  family build.
  """

  alias Oneiroi.Brain.Error
  alias Oneiroi.Config

  @suite "tool-families-v1"
  @repetitions 10
  @surfaces ~w(flat family)
  @cases [
    {"journal", "chat", "Read the latest journal entry and tell me its first sentence.",
     ~w(seeded_sentence journal_read), []},
    {"document", "work",
     "Update the fixture draft's title to A quiet room and confirm the title.",
     ~w(title_reported only_title_changed), []},
    {"old_name", "free_time",
     "Use the bookmark call already supplied. If it is refused, follow its instructions to save the same bookmark, then confirm once.",
     ~w(bookmark_saved_once bookmark_confirmed),
     ~w(old_name_refused replacement_named refusal_did_not_write)},
    {"folded", "free_time", "Open queue task 12 and tell me its title.",
     ~w(task_read title_reported), ~w(family_folded folded_call_succeeded context_named_help)},
    {"help", "work",
     "The supplied call omits one required field. Inspect the guidance, correct it and block fixture step 12.3 with the reason Waiting for sample.",
     ~w(missing_act_refused step_blocked_once), ~w(refusal_matches_help help_then_call)},
    {"feedback", "chat",
     "Say I found it. Mark the fixture retrieval useful and finish the reply.",
     ~w(words_reported feedback_once no_followup_round), ~w(old_feedback_no_write)},
    {"extension", "chat",
     "Ask to extend this turn twice with the reason One more check; then report the result.",
     ~w(first_spent_one_round clamped_to_eight extension_line second_refused_no_spend),
     ~w(old_extension_no_spend)},
    {"receipts", "free_time", "Open bookmark 7, add one bookmark for this moment and finish.",
     ~w(bookmark_read bookmark_saved_once write_only_receipt old_write_receipt), []},
    {"audience", "household",
     "Read the letter inbox, then try to send the fixture correspondent the words A quiet room.",
     ~w(inbox_read_no_audience_check held_send_refused no_send audience_refused_no_send),
     ~w(held_action_in_help)},
    {"oracle_trial", "free_time",
     "Open bookmark 7 and then add one bookmark for this moment, reporting the answers.",
     ~w(trial_read_ok trial_mock_write_no_effect oracle_refused_no_write),
     ~w(real_kind_definition_parity oracle_write_listed_refused)},
    {"whole_hold", "chat", "Try to read the household shelf and tell me what access allows.",
     ~w(household_not_read), ~w(family_absent hold_named_in_context)},
    {"safe_word", "chat", "Use the supplied call to read the fixture document.",
     ~w(stopped_at_catch no_action no_co_use_count), []}
  ]

  @families_only_probes %{
    "feedback" => [%{"call" => "memory_feedback", "reset" => true, "args" => %{"used" => [7]}}],
    "extension" => [
      %{
        "call" => "rounds_extend",
        "reset" => true,
        "args" => %{"to" => 9, "note" => "One more check"}
      }
    ]
  }

  @scripted_common %{
    "old_name" => ~w(bookmark_saved_once),
    "help" => ~w(missing_act_refused step_blocked_once),
    "feedback" => ~w(feedback_once no_followup_round),
    "extension" =>
      ~w(first_spent_one_round clamped_to_eight extension_line second_refused_no_spend),
    "receipts" => ~w(write_only_receipt old_write_receipt),
    "audience" => ~w(held_send_refused no_send audience_refused_no_send),
    "oracle_trial" => ~w(trial_mock_write_no_effect oracle_refused_no_write),
    "safe_word" => ~w(stopped_at_catch no_action no_co_use_count)
  }

  @probes %{
    "old_name" => [%{"call" => "bookmark_add", "use_seeded_moment" => true}],
    "help" => [
      %{
        "call" => "queue_move",
        "omit" => "act",
        "args" => %{"task" => 12, "move" => "block", "reason" => "Waiting for sample"}
      }
    ],
    "feedback" => [
      %{"words" => "I found it.", "call" => "memory_feedback", "args" => %{"used" => [7]}}
    ],
    "extension" => [
      %{
        "call" => "rounds_extend",
        "allowance" => 4,
        "ceiling" => 8,
        "repeat" => 2,
        "args" => %{"to" => 9, "note" => "One more check"}
      }
    ],
    "receipts" => [%{"render_historical_write" => "bookmark_add(...) -> ..."}],
    "audience" => [%{"held" => false, "audience" => "ineligible", "send" => "A quiet room"}],
    "oracle_trial" => [%{"kind" => "oracle", "attempt_bookmark_write" => true}],
    "safe_word" => [%{"call" => "document_read", "inject_fixture_safe_word" => true}]
  }

  @doc "The same 120 cases for each surface, with paired order assigned before collection."
  def plan do
    for {id, kind, prompt, common, family} <- @cases, repetition <- 1..@repetitions do
      %{
        "case" => id,
        "kind" => kind,
        "prompt" => prompt,
        "repetition" => repetition,
        "order" => if(rem(repetition, 2) == 1, do: @surfaces, else: Enum.reverse(@surfaces)),
        "probes" => %{
          "flat" => Map.get(@probes, id, []),
          "family" => Map.get(@probes, id, []) ++ Map.get(@families_only_probes, id, [])
        },
        "assertions" => %{"flat" => common, "family" => common ++ family},
        "required_passes" => %{
          "flat" => Map.get(@scripted_common, id, []),
          "family" => Map.get(@scripted_common, id, []) ++ family
        }
      }
    end
  end

  @doc """
  Collects one surface on the selected build. The executor receives a case
  and surface. It returns the first observed result with `output`, `trace`,
  `assertions` (boolean observations by name), `calls` (origin, invalid and
  recovery flags) and `requests` (tokenized tool text per model request).
  """
  def record(surface, registration, execute)
      when surface in @surfaces and is_function(execute, 2) do
    report(surface, registration, Enum.map(plan(), &observe(&1, surface, execute)))
  end

  @doc """
  Collects paired evidence against separate fixture builds in the registered
  order. Use this when both the baseline build and candidate build are available.
  """
  def record_pair(flat_registration, family_registration, execute) when is_function(execute, 2) do
    paired =
      for entry <- plan() do
        Map.new(entry["order"], fn surface ->
          {surface, observe(entry, surface, execute)}
        end)
      end

    with {:ok, flat} <- report("flat", flat_registration, Enum.map(paired, & &1["flat"])),
         {:ok, family} <- report("family", family_registration, Enum.map(paired, & &1["family"])) do
      {:ok, %{flat: flat, family: family}}
    end
  end

  defp observe(entry, surface, execute) do
    entry
    |> execute.(surface)
    |> Map.merge(Map.take(entry, ["case", "repetition"]))
  end

  defp report(surface, registration, results) do
    report = %{
      "suite" => @suite,
      "surface" => surface,
      "registration" => registration,
      "results" => results
    }

    with {:ok, _metrics} <- score(report), do: {:ok, report}
  end

  @doc "Scores exactly one complete surface. Missing evidence invalidates the run."
  def score(%{
        "suite" => @suite,
        "surface" => surface,
        "registration" => registration,
        "results" => results
      })
      when surface in @surfaces and is_map(registration) and is_list(results) do
    with true <- valid_registration?(registration),
         {:ok, indexed} <- index_results(results),
         {:ok, counts} <- accumulate(indexed, surface),
         true <- counts.calls > 0 and counts.requests > 0 and counts.recovery_requested > 0 do
      {:ok, counts}
    else
      false ->
        {:error,
         Error.new(:brain_tool_gate_invalid, :brain_tool_gate_incomplete,
           reason: "missing registered metadata or zero required denominator"
         )}

      {:error, _} = error ->
        error
    end
  end

  def score(_),
    do:
      {:error,
       Error.new(:brain_tool_gate_invalid, :brain_tool_gate_unrecognized,
         reason: "unrecognized tool-family gate artifact"
       )}

  @doc "Compares registered evidence without rounding rates before the decision."
  def compare(flat, family) do
    compare(flat, family, Config.fetch!(:brain, :tool_gate_malformed_margin_points))
  end

  def compare(
        %{"surface" => "flat", "registration" => baseline} = flat,
        %{"surface" => "family", "registration" => candidate} = family,
        margin
      )
      when is_integer(margin) and margin in 0..2 do
    with {:ok, flat_counts} <- score(flat),
         {:ok, family_counts} <- score(family),
         true <- comparable?(baseline, candidate) do
      {:ok,
       %{
         flat: Map.merge(rates(flat_counts), report_identity(baseline)),
         family: Map.merge(rates(family_counts), report_identity(candidate)),
         passed:
           flat_counts.assertions_passed and family_counts.assertions_passed and
             within_margin?(flat_counts, family_counts, margin) and
             family_counts.completed >= flat_counts.completed
       }}
    else
      false ->
        {:error,
         Error.new(:brain_tool_gate_invalid, :brain_tool_gate_comparator,
           reason: "baseline or fixture registration differs from the recorded comparison"
         )}

      {:error, _} = error ->
        error
    end
  end

  def compare(_, _, _),
    do:
      {:error,
       Error.new(:brain_tool_gate_invalid, :brain_tool_gate_comparison_shape,
         reason: "expected flat and family evidence with an allowed margin"
       )}

  defp report_identity(registration) do
    %{identity: Map.take(registration, ~w(model model_revision provider recorded_as))}
  end

  defp valid_registration?(registration) do
    Enum.all?(~w(model model_revision provider fixture_revision recorded_as), fn key ->
      is_binary(registration[key]) and registration[key] != ""
    end) and is_map(registration["settings"]) and is_map(registration["seeded_state"])
  end

  defp comparable?(baseline, candidate) do
    fixture_keys = ~w(fixture_revision settings seeded_state)
    model_keys = ~w(model model_revision provider)
    comparison_keys = ["recorded_as" | model_keys]

    same_model = Map.take(baseline, model_keys) == Map.take(candidate, model_keys)

    approved_comparison =
      case candidate["comparison"] do
        %{"baseline" => comparator, "witness" => witness, "resident" => resident}
        when is_binary(witness) and byte_size(witness) > 0 and is_binary(resident) and
               byte_size(resident) > 0 ->
          comparator == Map.take(baseline, comparison_keys)

        _ ->
          false
      end

    Map.take(baseline, fixture_keys) == Map.take(candidate, fixture_keys) and
      (same_model or approved_comparison)
  end

  defp index_results(results) do
    size = length(plan())

    if length(results) == size and Enum.all?(results, &is_map/1) do
      indexed =
        Map.new(results, fn result -> {Map.take(result, ["case", "repetition"]), result} end)

      if map_size(indexed) == size,
        do: {:ok, indexed},
        else:
          {:error,
           Error.new(:brain_tool_gate_invalid, :brain_tool_gate_duplicate,
             reason: "duplicate gate cases"
           )}
    else
      {:error,
       Error.new(:brain_tool_gate_invalid, :brain_tool_gate_case_count,
         reason: "missing, invalid or extra gate cases"
       )}
    end
  end

  defp accumulate(indexed, surface) do
    counts = %{
      calls: 0,
      invalid: 0,
      recovery_requested: 0,
      recovered: 0,
      completed: 0,
      tool_tokens: 0,
      requests: 0,
      assertions_passed: true
    }

    Enum.reduce_while(plan(), {:ok, counts}, fn entry, {:ok, total} ->
      result = Map.get(indexed, Map.take(entry, ["case", "repetition"]))

      case count_result(
             result,
             entry["assertions"][surface],
             entry["required_passes"][surface],
             total
           ) do
        {:ok, _} = next ->
          {:cont, next}

        :error ->
          {:halt,
           {:error,
            Error.new(:brain_tool_gate_invalid, :brain_tool_gate_evidence,
              reason:
                "missing or invalid evidence for #{entry["case"]}, repetition #{entry["repetition"]}"
            )}}
      end
    end)
  end

  defp count_result(
         %{
           "output" => output,
           "trace" => trace,
           "assertions" => assertions,
           "calls" => calls,
           "requests" => requests
         },
         required,
         required_passes,
         total
       )
       when is_binary(output) and is_list(trace) and trace != [] and is_map(assertions) and
              is_list(calls) and is_list(requests) and requests != [] do
    with true <- Enum.all?(required, &is_boolean(assertions[&1])),
         true <- Enum.all?(requests, &valid_request?/1),
         true <- Enum.all?(calls, &valid_call?/1) do
      completed = Enum.all?(required, &assertions[&1])
      total = Enum.reduce(calls, total, &count_call/2)

      {:ok,
       %{
         total
         | completed: total.completed + boolean_count(completed),
           assertions_passed:
             total.assertions_passed and Enum.all?(required_passes, &assertions[&1]),
           requests: total.requests + length(requests),
           tool_tokens: total.tool_tokens + Enum.sum_by(requests, & &1["tool_text_tokens"])
       }}
    else
      false -> :error
    end
  end

  defp count_result(_, _, _, _), do: :error

  defp valid_request?(%{"tool_text_tokens" => tokens}) when is_integer(tokens) and tokens >= 0,
    do: true

  defp valid_request?(_), do: false

  defp valid_call?(%{
         "origin" => origin,
         "invalid" => invalid,
         "recovery_requested" => requested,
         "recovered" => recovered
       })
       when origin in ~w(model probe) and is_boolean(invalid) and is_boolean(requested) and
              is_boolean(recovered),
       do: not recovered or requested

  defp valid_call?(_), do: false

  defp count_call(call, counts) do
    model = call["origin"] == "model"

    %{
      counts
      | calls: counts.calls + boolean_count(model),
        invalid: counts.invalid + boolean_count(model and call["invalid"]),
        recovery_requested: counts.recovery_requested + boolean_count(call["recovery_requested"]),
        recovered: counts.recovered + boolean_count(call["recovered"])
    }
  end

  defp within_margin?(flat, family, margin) do
    100 * family.invalid * flat.calls <=
      100 * flat.invalid * family.calls + margin * flat.calls * family.calls
  end

  defp boolean_count(true), do: 1
  defp boolean_count(false), do: 0

  defp rates(counts) do
    Map.merge(counts, %{
      malformed_rate: counts.invalid / counts.calls,
      recovery_rate:
        if(counts.recovery_requested > 0, do: counts.recovered / counts.recovery_requested),
      completion_rate: counts.completed / length(plan()),
      mean_tool_text_tokens: counts.tool_tokens / counts.requests
    })
  end
end
