defmodule Kiva.Repo.Migrations.AddApplicationReviewRevisions do
  use Ecto.Migration

  def change do
    alter table(:loans) do
      add :review_round, :integer, null: false, default: 0
      add :submitted_by_id, references(:users, on_delete: :nilify_all)
    end

    create table(:loan_corrections) do
      add :loan_id, references(:loans, on_delete: :delete_all), null: false
      add :lc_id, references(:loans_lc, on_delete: :delete_all)
      add :reviewer_id, references(:users, on_delete: :nilify_all)
      add :assignee_id, references(:users, on_delete: :nilify_all)
      add :review_round, :integer, null: false
      add :reason, :text, null: false
      add :original, :map, null: false
      add :rejected, :map
      add :closed_at, :utc_datetime
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:loan_corrections, [:loan_id, :id])
    create unique_index(:loan_corrections, [:lc_id], where: "closed_at IS NULL")

    create index(:loans_lc, [:updated_at, :id],
             name: :loan_translation_queue,
             where: "translation_status IN ('machine', 'needs_review', 'rejected')"
           )
  end
end
