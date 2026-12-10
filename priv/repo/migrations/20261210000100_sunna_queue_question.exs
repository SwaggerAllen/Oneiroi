defmodule Oneiroi.Repo.Migrations.SunnaQueueQuestion do
  use Ecto.Migration
  import Oneiroi.Migration

  # A question as its own object on its asking step (sunna#197), cited
  # `<asks>/q<n>`, no longer an activity row. The queue's own, read under
  # the platform scope as its other rows are.
  #
  # Every question activity already projected moves here (sunna#197's
  # migration): numbered per asking step in the order it was asked, its
  # activity id kept as its alias, its asker the history's actor, its
  # answerer, decision and route as its row held them, the task's owner
  # when the first answerer was someone else; a done one answered, its
  # note the answer and its latest finish's actor and instant who and
  # when; a skipped one withdrawn, the skip's note and actor verbatim; any
  # other open; its lean not recorded. Then its activity row goes. The
  # history rows stay as written, and no event is touched: the projector
  # folds what comes after from here, and an aggregate reads the same
  # from its stream (`QueueTask.Questions`).
  def up do
    projection :sunna_queue_question, scope: :platform do
      add(:household_id, :binary_id, primary_key: true)
      add(:citation, :text, primary_key: true)
      add(:task, :integer, null: false)
      add(:asks, :text, null: false)
      add(:n, :integer, null: false)
      add(:alias, :text)
      add(:asker, :text)
      add(:answerer, :text, null: false)
      add(:owner, :text)
      add(:decision, :text)
      add(:lean, :text)
      add(:lean_recorded, :boolean, null: false, default: true)
      add(:subject, :text)
      add(:discussion, :text)
      add(:status, :string, null: false, default: "open")
      add(:answer, :text)
      add(:answered_by, :text)
      add(:answered_at, :utc_datetime_usec)
      add(:note, :text)
      add(:closed_by, :text)
      add(:closed_at, :utc_datetime_usec)
      add(:routed_from, :text)
      add(:routed_note, :text)
      add(:routed_at, :utc_datetime_usec)
      add(:supersedes, :text)
      add(:superseded_by, :text)
      add(:asked_at, :utc_datetime_usec)
      add(:removed, :boolean, null: false, default: false)
    end

    create(index(:sunna_queue_question, [:household_id, :task]))
    create(index(:sunna_queue_question, [:household_id, :answerer, :status]))

    create(
      unique_index(:sunna_queue_question, [:household_id, :alias], where: "alias IS NOT NULL")
    )

    # Under the platform scope, as every cross-tenant write is.
    execute("SET LOCAL oneiroi.scope = 'platform'")
    execute(moves())
    execute("DELETE FROM sunna_queue_activity WHERE type = 'question'")
  end

  def down do
    drop(table(:sunna_queue_question))
  end

  @doc "The moving of every question activity row into its question, as SQL (sunna#197)."
  def moves do
    """
    INSERT INTO sunna_queue_question
      (household_id, citation, task, asks, n, alias, asker, answerer, owner, decision,
       lean, lean_recorded, status, answer, answered_by, answered_at, note, closed_by,
       closed_at, routed_from, routed_note, routed_at, asked_at, removed)
    SELECT q.household_id, q.asks || '/q' || q.n, q.task, q.asks, q.n, q.act_id, q.asker,
           q.assignee, q.owner, q.decision, NULL, false, q.status_now,
           CASE WHEN q.status = 'done' THEN q.note END,
           CASE WHEN q.status = 'done' THEN q.done_by END,
           CASE WHEN q.status = 'done' THEN q.done_at END,
           CASE WHEN q.status = 'skipped' THEN q.note END,
           CASE WHEN q.status = 'skipped' THEN q.skipped_by END,
           CASE WHEN q.status = 'skipped' THEN q.skipped_at END,
           q.routed_from, q.routed_note, q.routed_at, q.asked_at, false
    FROM (
      SELECT a.*,
             CASE a.status WHEN 'done' THEN 'answered' WHEN 'skipped' THEN 'withdrawn'
                           ELSE 'open' END AS status_now,
             CASE WHEN t.owner IS DISTINCT FROM COALESCE(a.routed_from, a.assignee)
                  THEN t.owner END AS owner,
             asked.asker, asked.at AS asked_at,
             done.by AS done_by, done.at AS done_at,
             skipped.by AS skipped_by, skipped.at AS skipped_at,
             row_number() OVER (
               PARTITION BY a.household_id, a.task, a.asks
               ORDER BY asked.at NULLS LAST, split_part(a.act_id, '.', 2)::integer
             ) AS n
      FROM sunna_queue_activity a
      JOIN sunna_queue_task t ON t.household_id = a.household_id AND t.number = a.task
      LEFT JOIN LATERAL (
        SELECT h.actor_kind || ':' || h.actor_id AS asker, h.at
        FROM sunna_queue_history h
        WHERE h.household_id = a.household_id AND h.act_id = a.act_id AND h.what = 'asked'
        ORDER BY h.at, h.id LIMIT 1
      ) asked ON true
      LEFT JOIN LATERAL (
        SELECT h.actor_kind || ':' || h.actor_id AS by, h.at
        FROM sunna_queue_history h
        WHERE h.household_id = a.household_id AND h.act_id = a.act_id AND h.what = 'done'
        ORDER BY h.at DESC, h.id DESC LIMIT 1
      ) done ON true
      LEFT JOIN LATERAL (
        SELECT h.actor_kind || ':' || h.actor_id AS by, h.at
        FROM sunna_queue_history h
        WHERE h.household_id = a.household_id AND h.act_id = a.act_id AND h.what = 'skipped'
        ORDER BY h.at DESC, h.id DESC LIMIT 1
      ) skipped ON true
      WHERE a.type = 'question' AND a.asks IS NOT NULL
    ) q
    ON CONFLICT DO NOTHING
    """
  end
end
