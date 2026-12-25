defmodule Kiva.Repo.Migrations.AddLoanFactsToNotifications do
  use Ecto.Migration

  def change do
    alter table(:notifications) do
      add :loan_id, references(:loans, on_delete: :nilify_all)
      add :details, :map, null: false, default: %{}
    end

    create index(:notifications, [:user_id, :id])
    create index(:notifications, [:loan_id])
  end
end
