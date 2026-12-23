defmodule Oneiroi.Repo.Migrations.ApsuSpanStatements do
  use Ecto.Migration

  # Which statements a span row's time went to (apsu#81): its slowest and
  # failed statements and its costliest call sites, each with its time,
  # table and the first frame in our own code. Never a parameter or the
  # SQL. A column with a constant default is metadata only in Postgres 11+,
  # so the table is not rewritten.
  def change do
    alter table(:apsu_span) do
      add(:statements, :map, null: false, default: %{})
    end
  end
end
