defmodule Oneiroi.Repo.Migrations.SeshatHouseModel do
  use Ecto.Migration
  import Oneiroi.Migration

  # The house's read model (seshat#162): a house's or a succession
  # workspace's files as rows, so a read never reaches Gitea. Folded by
  # `Projectors.HouseModel` from the space's file events (each commit's,
  # and its one-time import's, seshat#163), eventual from the log's
  # current end. The household's and every member's, no one resident's, so
  # platform-scoped as the household's tables are. Every row is keyed by
  # its space: `household` or `workspace`, and the id its repository is
  # keyed by. The text is the repository's bytes, a copy and never the
  # record.
  def change do
    # One per space: its head as the model has it, and whether it was
    # imported (a space not yet imported is read the old way).
    projection :seshat_house_space, scope: :platform do
      add(:space_kind, :text, null: false)
      add(:space_id, :binary_id, null: false)
      add(:head_sha, :text)
      add(:head_seq, :integer, null: false, default: 0)
      add(:imported_at, :utc_datetime_usec)
    end

    create(unique_index(:seshat_house_space, [:space_kind, :space_id]))

    # One per commit or import the events record: `seq` dense per space,
    # the space's aggregate's.
    projection :seshat_house_commit, scope: :platform do
      add(:space_kind, :text, null: false)
      add(:space_id, :binary_id, null: false)
      add(:seq, :integer, null: false)
      add(:sha, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
      add(:paths, {:array, :text}, null: false, default: [])
    end

    create(unique_index(:seshat_house_commit, [:space_kind, :space_id, :seq]))
    create(unique_index(:seshat_house_commit, [:space_kind, :space_id, :sha]))

    # One per `threads/<id>`: its trunk's front matter and its replies'
    # aggregates. `posted_at` and `last_reply_at` are the front matter's
    # text as written; `sort_at` is the later of the two as an instant,
    # the shelf's order (seshat#97).
    projection :seshat_house_thread, scope: :platform do
      add(:space_kind, :text, null: false)
      add(:space_id, :binary_id, null: false)
      add(:path, :text, null: false)
      add(:title, :text)
      add(:by, :text)
      add(:by_id, :text)
      add(:posted_at, :text)
      add(:thread_kind, :text, null: false, default: "house")
      add(:task, :integer)
      add(:doc, :text)
      add(:replies, :integer, null: false, default: 0)
      add(:last_reply_at, :text)
      add(:last_reply_number, :integer)
      add(:posters, {:array, :text}, null: false, default: [])
      add(:sort_at, :utc_datetime_usec)
      add(:seq, :integer, null: false)
    end

    create(unique_index(:seshat_house_thread, [:space_kind, :space_id, :path]))

    create(
      index(:seshat_house_thread, [:space_kind, :space_id, :thread_kind, "sort_at DESC NULLS LAST"])
    )

    create(index(:seshat_house_thread, [:space_kind, :space_id, :doc]))

    # One per trunk (number 0) and reply: its front matter as parsed, for
    # queries, and its whole text as the repository holds it.
    projection :seshat_house_post, scope: :platform do
      add(:space_kind, :text, null: false)
      add(:space_id, :binary_id, null: false)
      add(:thread, :text, null: false)
      add(:number, :integer, null: false)
      add(:path, :text, null: false)
      add(:blob_sha, :text, null: false)
      add(:meta, :map, null: false, default: %{})
      add(:text, :text, null: false, default: "")
      add(:by, :text)
      add(:by_id, :text)
      add(:by_kind, :text)
      add(:at, :utc_datetime_usec)
      add(:vote, :text)
      add(:in_reply_to, :text)
      add(:doc_commit, :text)
      add(:seq, :integer, null: false)
    end

    create(unique_index(:seshat_house_post, [:space_kind, :space_id, :path]))
    create(index(:seshat_house_post, [:space_kind, :space_id, :thread, :number]))
    create(index(:seshat_house_post, [:space_kind, :space_id, :by_id, :at]))
    create(index(:seshat_house_post, [:space_kind, :space_id, :blob_sha]))

    # Every other file at the head: documents, the root renders, the
    # descriptors, `reacts.md`, the task index documents.
    projection :seshat_house_file, scope: :platform do
      add(:space_kind, :text, null: false)
      add(:space_id, :binary_id, null: false)
      add(:path, :text, null: false)
      add(:kind, :text, null: false)
      add(:blob_sha, :text, null: false)
      add(:meta, :map, null: false, default: %{})
      add(:text, :text, null: false, default: "")
      add(:title, :text)
      add(:by_id, :text)
      add(:posted_at, :utc_datetime_usec)
      add(:edited_at, :utc_datetime_usec)
      add(:edited_by_id, :text)
      add(:last_commit, :text)
      add(:seq, :integer, null: false)
    end

    create(unique_index(:seshat_house_file, [:space_kind, :space_id, :path]))
    create(index(:seshat_house_file, [:space_kind, :space_id, :kind]))
    create(index(:seshat_house_file, [:space_kind, :space_id, :blob_sha]))

    # A thread's `reacts.md` as it stood after each commit that wrote it
    # (seshat#161, #164): a read at a known commit takes the greatest
    # `seq` at or before it; `text` is the file as it stood.
    projection :seshat_house_reacts_rev, scope: :platform do
      add(:space_kind, :text, null: false)
      add(:space_id, :binary_id, null: false)
      add(:thread, :text, null: false)
      add(:seq, :integer, null: false)
      add(:text, :text, null: false)
    end

    create(unique_index(:seshat_house_reacts_rev, [:space_kind, :space_id, :thread, :seq]))
  end
end
