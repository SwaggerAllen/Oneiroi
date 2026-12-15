defmodule Oneiroi.Repo.Migrations.SunnaCoderAssignee do
  use Ecto.Migration

  # A resident's coding agent is her coder, `coder:<id>` (sunna#217). The
  # events read the old spelling `claude-code:<id>` as it through an
  # upcaster (`Oneiroi.Sunna.CoderAlias`); the rows the projections wrote
  # before it are rewritten here once, so a read comparing an assignee to
  # `coder:<id>` finds them. Exactly the old spelling with an id, and
  # nothing else, is touched. Not reversed: both spellings name her coder.

  @text [
    sunna_queue_project: [:owner],
    sunna_queue_task: [:owner],
    sunna_queue_activity: [:assignee, :waived_by, :waived_from],
    sunna_queue_question: [:asker, :answerer, :owner, :answered_by, :closed_by]
  ]

  @json [
    sunna_queue_template: :layers,
    sunna_queue_fact: :data,
    sunna_queue_notice: :about
  ]

  def up do
    for {table, columns} <- @text, column <- columns do
      execute("""
      UPDATE #{table} SET #{column} = 'coder:' || substr(#{column}, 13)
      WHERE #{column} ~ '^claude-code:[0-9a-fA-F-]{36}$'
      """)
    end

    for {table, column} <- @json do
      execute("""
      UPDATE #{table}
      SET #{column} = regexp_replace(#{column}::text, '"claude-code:([0-9a-fA-F-]{36})"', '"coder:\\1"', 'g')::jsonb
      WHERE #{column}::text LIKE '%"claude-code:%'
      """)
    end
  end

  def down, do: :ok
end
