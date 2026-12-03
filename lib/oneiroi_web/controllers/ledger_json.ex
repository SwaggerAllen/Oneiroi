defmodule OneiroiWeb.LedgerJSON do
  @moduledoc """
  What the ledger route answers with (apsu#45, apsu#49): the key's
  status, the budget lines and the spend, as `OneiroiWeb.LedgerController`
  builds them. `schemas/0` says what each is, so the OpenAPI document
  carries it, a test holds the answer to it and the client's types are
  generated from it.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas the ledger route answers with, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "Ledger" => ledger_schema(),
      "KeyStatus" => key_status_schema(),
      "BudgetLine" => budget_line_schema(),
      "SpendRow" => spend_row_schema()
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/#{name}"}

  defp rows, do: %Schema{type: :array, items: ref("SpendRow")}

  defp ledger_schema do
    %Schema{
      title: "Ledger",
      description:
        "The resident's ledger: the key's status, every budget line with this period's spend, and spend by purpose, model and actor since the start of the month.",
      type: :object,
      additionalProperties: false,
      required: [:key, :purposes, :budgets, :spend],
      properties: %{
        key: ref("KeyStatus"),
        purposes: %Schema{type: :array, items: %Schema{type: :string}},
        budgets: %Schema{type: :array, items: ref("BudgetLine")},
        spend: %Schema{
          type: :object,
          additionalProperties: false,
          required: [:since, :by_purpose, :by_model, :by_actor],
          properties: %{
            since: %Schema{type: :string, format: :"date-time"},
            by_purpose: rows(),
            by_model: rows(),
            by_actor: rows()
          }
        }
      }
    }
  end

  defp key_status_schema do
    %Schema{
      title: "KeyStatus",
      description: "Whether the account's provider key is stored, and when; never the key.",
      type: :object,
      additionalProperties: false,
      required: [:present, :stored_at],
      properties: %{
        present: %Schema{type: :boolean},
        stored_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    }
  end

  defp budget_line_schema do
    %Schema{
      title: "BudgetLine",
      description:
        "One purpose's budget line: its cap in dollars (null for no limit), its period, and this period's spend.",
      type: :object,
      additionalProperties: false,
      required: [:purpose, :cap, :period, :period_key, :spent, :exceeded, :set_at],
      properties: %{
        purpose: %Schema{type: :string},
        cap: %Schema{type: :string, nullable: true, description: "dollars, as a decimal string"},
        period: %Schema{type: :string, enum: ["day", "week", "month"]},
        period_key: %Schema{
          type: :string,
          description: "the period now: 2026-12-02, 2026-W49, 2026-12"
        },
        spent: %Schema{type: :string, description: "dollars, as a decimal string"},
        exceeded: %Schema{type: :boolean},
        set_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    }
  end

  defp spend_row_schema do
    %Schema{
      title: "SpendRow",
      description:
        "Spend under one key (a purpose, a model, or an actor as `kind:id`): how many calls and what they cost in dollars.",
      type: :object,
      additionalProperties: false,
      required: [:key, :calls, :cost],
      properties: %{
        key: %Schema{
          type: :string,
          nullable: true,
          description: "null on a model row for calls recorded with no model"
        },
        calls: %Schema{type: :integer},
        cost: %Schema{type: :string, description: "dollars, as a decimal string"}
      }
    }
  end
end
