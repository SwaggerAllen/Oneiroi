defmodule Oneiroi.Repo.Migrations.SeshatDocumentFreeText do
  use Ecto.Migration

  # Free text is text, never varchar(255) (see FreeTextUnbounded). The
  # index run copies a document's `status:` from its own frontmatter onto
  # the seshat_document row, and nothing upstream bounds a frontmatter
  # line: a long one raised string_data_right_truncation in the index
  # run and the reader's POST of a fetched external copy answered 500
  # (2026-12-12). `title` was widened by FreeTextUnbounded; `status` was
  # not. The published URL and the source's repo, path, commit and blob
  # are likewise a stranger's words or a remote's, so they are widened
  # with it. Path, kind, origin, hash and embedded_with are keys or the
  # platform's own values and stay as they are. varchar to text is a
  # catalogue change in Postgres, no rewrite.
  @columns [:status, :published_url, :source_repo, :source_commit, :source_path, :source_blob]

  def up do
    alter table(:seshat_document) do
      for column <- @columns, do: modify(column, :text)
    end
  end

  def down do
    alter table(:seshat_document) do
      for column <- @columns, do: modify(column, :string)
    end
  end
end
