defmodule Kiva.Notifications.Notification do
  use Ecto.Schema
  import Ecto.Changeset

  @timestamps_opts [inserted_at: :inserted_at, updated_at: false]
  schema "notifications" do
    field :user_id, :integer
    field :type, :string
    field :title, :string
    field :body, :string
    field :link, :string
    belongs_to :loan, Kiva.Lending.Loan
    field :details, :map, default: %{}
    field :read_at, :utc_datetime
    field :inserted_at, :utc_datetime, read_after_writes: true
  end

  def changeset(n, attrs) do
    n
    |> cast(attrs, [:user_id, :type, :title, :body, :link, :loan_id, :details, :read_at])
    |> validate_required([:user_id, :type])
  end
end
