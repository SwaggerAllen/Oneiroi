defmodule OneiroiWeb.QueuePluginJSON do
  @moduledoc """
  The house queue's activity plugins as the client reads them
  (sunna/queue#27 to #36 and #43, sunna/checkins#3, #6; screen:next-house,
  screen:next-time): an activity's plugin facts and settings, the gate
  sheet of a task or a template, the household's plugin units, a task's
  schedule and timing, and the schedules that name a template. Shapes
  only: every check behind an offer is the queue's own.
  """

  alias OpenApiSpex.{Reference, Schema}

  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "StepSetting" => step_setting(),
      "SuggestedReview" => obj(%{words: str()}),
      "GateOffer" => offer_schema(),
      "GateRow" => gate_row(),
      "GateDrop" => gate_drop(),
      "GateSheet" => gate_sheet(),
      "GateAct" => gate_act(),
      "ActivityPluginListed" => plugin_listed(),
      "TaskSchedule" => task_schedule(),
      "TaskTiming" => task_timing(),
      "TemplateSchedule" => template_schedule(),
      "TemplateSchedules" =>
        obj(%{zone: str(), schedules: %Schema{type: :array, items: ref("TemplateSchedule")}}),
      "ScheduleBody" => schedule_body(),
      "ScheduleSetting" => schedule_setting()
    }
  end

  # ---- schemas ----

  defp step_setting,
    do:
      obj(
        %{
          key: str(),
          set: bool(),
          readable: %Schema{
            type: :boolean,
            description: "The viewer reads its value: the step's holder or a witness (A86)."
          },
          value: %Schema{type: :string, nullable: true, description: "Null unless readable."},
          witness_only: bool()
        },
        "A step's frozen setting (sunna/queue#36)."
      )

  defp offer_schema,
    do:
      obj(
        %{offered: bool(), refusal: nstr()},
        "An action as the gate act's own checks decide it now: offered, or refused in the server's words."
      )

  defp gate_row,
    do:
      obj(
        %{
          act_id: str(),
          name: nstr(),
          holder: nstr(),
          layer: int(),
          state: %Schema{
            type: :string,
            enum: ~w(pending active decided reopened waived skipped)
          },
          by: %Schema{
            type: :string,
            nullable: true,
            description: "Who decided, waived or skipped it."
          },
          note: nstr(),
          at: nstr(),
          outcome: nstr(),
          earlier: %Schema{
            type: :string,
            nullable: true,
            description: "A reopened review's earlier decision."
          },
          guards: %Schema{
            type: :array,
            items: str(),
            description: "The gated activities it stands in front of."
          },
          drop: ref("GateOffer"),
          add: %Schema{allOf: [ref("GateOffer")], description: "A gate in the layer after it."},
          drop_consequence: %Schema{
            type: :string,
            nullable: true,
            description:
              "The words a drop of it means, its plugin's or the guarded one's (xenia#29), shown before Save."
          }
        },
        "One review on the gate sheet (sunna/queue#29)."
      )

  defp gate_drop,
    do:
      obj(
        %{
          drop_id: str(),
          review:
            obj(%{
              act_id: nstr(),
              name: nstr(),
              artifact: nstr(),
              destination: nstr(),
              action: nstr()
            }),
          guarded: %Schema{type: :array, items: str()},
          actor: nstr(),
          note: nstr(),
          at: nstr(),
          ended: %Schema{
            type: :object,
            nullable: true,
            additionalProperties: false,
            required: [:at, :by, :review],
            properties: %{at: nstr(), by: nstr(), review: nstr()}
          },
          add_here: %Schema{
            allOf: [ref("GateOffer")],
            description:
              "Add a gate here: in front of what it guarded, ending the drop (sunna/queue#30)."
          }
        },
        "A recorded drop (sunna/queue#30), ended ones included."
      )

  defp gate_sheet,
    do:
      obj(
        %{
          reviews: %Schema{type: :array, items: ref("GateRow")},
          dropped: %Schema{type: :array, items: ref("GateDrop")},
          add_at: %Schema{
            type: :array,
            description: "Each layer a gate could go in at, 1-based, the layer it makes.",
            items: obj(%{position: int(), offered: bool(), refusal: nstr()})
          }
        },
        "A task's or template's gate sheet (sunna/queue#29, #30)."
      )

  defp gate_act,
    do: %Schema{
      title: "GateAct",
      description:
        "The gate act's body (sunna/queue#29): a drop names its review (an id, or a template's position `2.1`); an add names `guards`, the activity it goes in front of (ending a drop that names it), or `position`, the layer it makes, with its review's spec.",
      type: :object,
      additionalProperties: false,
      required: [:change, :note],
      properties: %{
        change: %Schema{type: :string, enum: ~w(add drop)},
        note: str(),
        review: str(),
        guards: str(),
        position: int(),
        spec:
          obj(
            %{
              name: str(),
              assignee: str(),
              artifact: nstr(),
              destination: nstr(),
              action: nstr()
            },
            nil,
            []
          )
      }
    }

  defp plugin_listed,
    do:
      obj(
        %{
          key: %Schema{
            type: :string,
            description: "The enable unit (queue, checkin, influencer)."
          },
          version: int(),
          builtin: bool(),
          state: %Schema{type: :string, enum: ~w(enabled available conditional)},
          needs: %Schema{type: :array, items: obj(%{key: str(), words: str(), met: bool()})},
          activities: %Schema{
            type: :array,
            items:
              obj(%{
                key: str(),
                verbs: %Schema{type: :array, items: str()},
                holders: %Schema{type: :array, items: str()},
                gated: bool(),
                settings: %Schema{
                  type: :array,
                  description:
                    "The settings its manifest declares (sunna/queue#36), for a template or a schedule to give.",
                  items:
                    obj(%{
                      key: str(),
                      kind: str(),
                      bound: %Schema{type: :integer, nullable: true},
                      witness_only: bool()
                    })
                }
              })
          },
          asks: %Schema{type: :array, items: obj(%{key: str(), label: str(), kind: str()})},
          enabled: %Schema{
            type: :object,
            nullable: true,
            additionalProperties: false,
            required: [:by, :at, :note],
            properties: %{by: nstr(), at: nstr(), note: nstr()}
          }
        },
        "An activity plugin's enable unit as the house lists it (sunna/queue#34)."
      )

  defp task_schedule,
    do:
      obj(
        %{key: nstr(), occurrence: nstr()},
        "The schedule that opened a task and the day of its occurrence (sunna/checkins#3)."
      )

  defp task_timing,
    do:
      obj(
        %{scheduled_for: nstr(), time_zone: nstr(), closes_at: nstr()},
        "A task's timing (sunna/queue#36)."
      )

  defp clock,
    do: %Schema{
      type: :object,
      additionalProperties: false,
      required: [:kind, :zone],
      properties: %{
        kind: %Schema{type: :string, enum: ~w(resident household)},
        resident_id: str(),
        name: str(),
        zone: str()
      }
    }

  defp holds, do: obj(%{quiet_hours: bool(), digest: bool()})

  defp template_schedule,
    do:
      obj(
        %{
          key: str(),
          label: str(),
          time: str(),
          clock: clock(),
          template: str(),
          project: nstr(),
          holders: %Schema{type: :object, additionalProperties: str()},
          settings: %Schema{type: :array, items: ref("ScheduleSetting")},
          holds: holds(),
          last_day: nstr(),
          last_outcome: nstr()
        },
        "A schedule that names a template (sunna/checkins#3, #6): never a plugin (A56)."
      )

  defp schedule_setting,
    do:
      obj(
        %{
          step: %Schema{
            type: :string,
            description:
              "The template step it is given to: its position, `2.1`, or `2.1/<assignee>` for one resident's step held by each resident."
          },
          key: str(),
          value: %Schema{
            description:
              "The value: text, a number, true or false, or a list of the catalog's parts."
          }
        },
        "A setting a schedule gives a step of its template (sunna/queue#36)."
      )

  defp schedule_body,
    do:
      obj(
        %{
          label: str(),
          time: str(),
          clock: %Schema{
            type: :object,
            additionalProperties: false,
            required: [:kind],
            properties: %{
              kind: %Schema{type: :string, enum: ~w(resident household)},
              resident_id: str()
            }
          },
          template: str(),
          project: str(),
          holders: %Schema{type: :object, additionalProperties: str()},
          settings: %Schema{
            type: :array,
            items: ref("ScheduleSetting"),
            description: "Its steps' settings, whole; left out keeps what it gave."
          },
          holds: holds()
        },
        "What setting a schedule sends (sunna/checkins#3, #6).",
        [:label, :time, :clock, :template, :project]
      )

  # ---- renders ----

  @doc "An offer as the client reads it."
  def offer(:offered), do: %{offered: true, refusal: nil}
  def offer({:refused, words}), do: %{offered: false, refusal: words}

  @doc "A gate sheet, a task's or a template's, as `GateSheet`."
  def sheet(%{reviews: reviews, dropped: dropped} = s) do
    %{
      reviews: Enum.map(reviews, &row/1),
      dropped: Enum.map(dropped, &drop/1),
      add_at:
        for a <- Map.get(s, :add_at) || [] do
          Map.put(offer(a.add), :position, a.position)
        end
    }
  end

  defp row(r) do
    %{
      act_id: r.id,
      name: r[:name],
      holder: r[:holder],
      layer: r.layer,
      state: r.state,
      by: r[:by],
      note: r[:note],
      at: instant(r[:at]),
      outcome: r[:outcome],
      earlier: r[:earlier],
      guards: List.wrap(r.guards),
      drop: offer(r.drop),
      add: offer(r.add),
      drop_consequence: r[:drop_words]
    }
  end

  defp drop(d) do
    review = d.review || %{}

    %{
      drop_id: d.id,
      review: %{
        act_id: get(review, :id),
        name: get(review, :name),
        artifact: get(review, :artifact),
        destination: get(review, :destination),
        action: get(review, :action)
      },
      guarded: List.wrap(d.gated),
      actor: who(d.actor),
      note: d.note,
      at: instant(d.at),
      ended:
        case d.ended do
          %{} = e ->
            %{at: instant(get(e, :at)), by: who(get(e, :actor)), review: get(e, :by)}

          _ ->
            nil
        end,
      add_here: offer(d.add)
    }
  end

  @doc "A task's schedule (the TaskOpened `opened_by` a schedule wrote), or nil."
  def schedule(task) do
    case Map.get(task, :opened_from) do
      %{} = o ->
        if get(o, :kind) == "schedule",
          do: %{key: get(o, :schedule), occurrence: get(o, :occurrence)}

      _ ->
        nil
    end
  end

  @doc "A schedule's row (sunna/checkins#3, #6), given its clock."
  def template_schedule(c, clock) do
    holds = List.wrap(Map.get(c, :holds))

    %{
      key: c.key,
      label: c.label,
      time: c.time,
      clock: clock,
      template: c.template,
      project: c.project,
      holders: Map.get(c, :roles) || %{},
      settings:
        for(
          {step, values} <- Enum.sort(Map.get(c, :settings) || %{}),
          is_map(values),
          {key, value} <- Enum.sort(values),
          do: %{step: to_string(step), key: to_string(key), value: value}
        ),
      holds: %{quiet_hours: "quiet_hours" in holds, digest: "digest" in holds},
      last_day: Map.get(c, :last_day),
      last_outcome: Map.get(c, :last_outcome)
    }
  end

  defp who(nil), do: nil
  defp who(s) when is_binary(s), do: s
  defp who(%{} = a), do: "#{get(a, :kind)}:#{get(a, :id)}"

  defp instant(%DateTime{} = t), do: DateTime.to_iso8601(t)
  defp instant(t) when is_binary(t), do: t
  defp instant(_none), do: nil

  defp get(map, key) when is_map(map), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))
  defp get(_other, _key), do: nil

  # ---- schema helpers ----

  defp obj(props, description \\ nil, required \\ :all),
    do: %Schema{
      type: :object,
      description: description,
      additionalProperties: false,
      required: if(required == :all, do: Map.keys(props), else: required),
      properties: props
    }

  defp str, do: %Schema{type: :string}
  defp nstr, do: %Schema{type: :string, nullable: true}
  defp int, do: %Schema{type: :integer}
  defp bool, do: %Schema{type: :boolean}
  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
end
