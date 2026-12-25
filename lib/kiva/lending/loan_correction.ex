defmodule Kiva.Lending.LoanCorrection do
  @moduledoc """
  Private snapshot at handoff. A nil LC identifies a source request.
  The text and assignment survive edits, approval and later review rounds.
  """
  use Ecto.Schema
  import Ecto.Query
  alias Kiva.Repo
  alias Kiva.LoanApplications
  alias Kiva.Accounts.User

  schema "loan_corrections" do
    belongs_to :loan, Kiva.Lending.Loan
    belongs_to :lc, Kiva.Lending.LoanLc
    belongs_to :reviewer, User
    belongs_to :assignee, User
    field :review_round, :integer
    field :reason, :string
    field :original, :map
    field :rejected, :map
    field :closed_at, :utc_datetime
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def partner_for(%{partner_id: nil}), do: nil

  def partner_for(loan) do
    submitter = loan.submitted_by_id || 0

    Repo.one(
      from u in User,
        where: u.role == "partner" and u.managed_partner_id == ^loan.partner_id,
        order_by: [desc: u.id == ^submitter, asc: u.id],
        limit: 1
    )
  end

  def record(loan, reviewer_id, assignee_id, reason, target \\ nil) do
    src = LoanApplications.source_lc(loan)

    Repo.insert!(%__MODULE__{
      loan_id: loan.id,
      review_round: loan.review_round,
      lc_id: target && target.id,
      reviewer_id: reviewer_id,
      assignee_id: assignee_id,
      reason: String.trim(reason),
      original: snapshot(src) || %{},
      rejected: snapshot(target)
    })
  end

  defp snapshot(nil), do: nil
  defp snapshot(row), do: Map.take(row, [:locale_code, :version | LoanApplications.text_fields()])

  def current(lc_id) do
    Repo.one(from c in __MODULE__, where: c.lc_id == ^lc_id and is_nil(c.closed_at))
  end

  def close(loan_id, scope) do
    q = from c in __MODULE__, where: c.loan_id == ^loan_id and is_nil(c.closed_at)

    q =
      case scope do
        :source -> where(q, [c], is_nil(c.lc_id))
        :translations -> where(q, [c], not is_nil(c.lc_id))
        id -> where(q, [c], c.lc_id == ^id)
      end

    Repo.update_all(q, set: [closed_at: DateTime.utc_now(:second)])
  end
end
