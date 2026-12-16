defmodule Oneiroi.Repo.Migrations.SunnaCoderAssigneeAgain do
  use Ecto.Migration

  # The first rewrite (20261213100000) ran before every writer was safe:
  # the queue aggregates' snapshots from before the rename kept the old
  # spelling in their state, and events built from that state put
  # claude-code:<id> back on rows (69.9 on 2026-12-15, invisible to her
  # line's handoffs). The snapshot versions are bumped and the projector
  # now writes coder:<id> whatever it is given; this rewrites the rows
  # written in between, by the same rule. Not reversed.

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
