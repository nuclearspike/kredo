defmodule Kiva.CollectionFixtures do
  @moduledoc "Synthetic schedules relative to the same UTC day as the partner workspace."
  alias Kiva.Lending.{Loan, RepaymentSchedule, RepaymentScheduleItem}
  alias Kiva.Repo

  def collection_loans(base, count, opts \\ []) do
    now = DateTime.utc_now(:second)
    due = Date.add(Date.utc_today(), Keyword.get(opts, :days, 0))
    amount = Keyword.get(opts, :amount, 2500)
    term = Keyword.get(opts, :term, 1)
    prefix = Keyword.get(opts, :prefix, "loom") <> "-#{System.unique_integer([:positive])}"

    loans =
      for n <- 1..count do
        %{
          slug: "#{prefix}-#{n}",
          status: "repaying",
          borrower_id: base.borrower.id,
          partner_id: base.partner.id,
          sector_id: base.sector.id,
          country_code: "GT",
          currency_code: Keyword.get(opts, :currency, "USD"),
          loan_amount_cents: term * amount,
          funded_amount_cents: term * amount,
          repayment_term_months: term,
          repayment_frequency: "monthly",
          trust_model: "partner_facilitated",
          disbursal_status: "post_disbursed",
          disbursed_at: now,
          source_locale_code: "en",
          inserted_at: now,
          updated_at: now
        }
      end

    {^count, loans} =
      Repo.insert_all(Loan, loans, returning: [:id, :slug, :currency_code, :borrower_id])

    schedules =
      for loan <- loans do
        %{
          loan_id: loan.id,
          starts_on: Date.add(due, -30),
          term_months: term,
          frequency: "monthly",
          schedule_type: "standard",
          inserted_at: now,
          updated_at: now
        }
      end

    {^count, schedules} =
      Repo.insert_all(RepaymentSchedule, schedules, returning: [:id, :loan_id])

    items =
      for schedule <- schedules, month <- 0..(term - 1) do
        %{
          repayment_schedule_id: schedule.id,
          due_on: Date.add(due, 30 * month),
          amount_cents: amount,
          status: "scheduled",
          inserted_at: now,
          updated_at: now
        }
      end

    {_, items} = Repo.insert_all(RepaymentScheduleItem, items, returning: true)
    by_loan = Map.new(schedules, &{&1.loan_id, &1.id})
    by_schedule = Enum.group_by(items, & &1.repayment_schedule_id)

    for loan <- Enum.sort_by(loans, & &1.id) do
      [item | rest] = Enum.sort_by(by_schedule[by_loan[loan.id]], & &1.id)
      %{loan: loan, item: item, rest: rest, receipt: Kiva.Lending.payment_terms(loan, item)}
    end
  end
end
