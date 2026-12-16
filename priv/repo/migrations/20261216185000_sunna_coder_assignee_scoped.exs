defmodule Oneiroi.Repo.Migrations.SunnaCoderAssigneeScoped do
  use Ecto.Migration

  # The previous repair ran with no scope, so the migrator did not see
  # rows protected by forced row-level security. Repeat the idempotent
  # rewrite with the platform scope held only for this transaction.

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

  def up, do: Enum.each(statements(), &execute/1)

  @doc false
  def statements do
    ["SET LOCAL oneiroi.scope = 'platform'" | text_updates() ++ json_updates()]
  end

  defp text_updates do
    for {table, columns} <- @text, column <- columns do
      """
      UPDATE #{table} SET #{column} = 'coder:' || substr(#{column}, 13)
      WHERE #{column} ~ '^claude-code:[0-9a-fA-F-]{36}$'
      """
    end
  end

  defp json_updates do
    for {table, column} <- @json do
      """
      UPDATE #{table}
      SET #{column} = regexp_replace(#{column}::text, '"claude-code:([0-9a-fA-F-]{36})"', '"coder:\\1"', 'g')::jsonb
      WHERE #{column}::text LIKE '%"claude-code:%'
      """
    end
  end

  def down, do: :ok
end
