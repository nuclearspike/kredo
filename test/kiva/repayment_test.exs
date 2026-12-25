defmodule Kiva.RepaymentTest do
  @moduledoc "Item 1 — closing the lending loop."
  use Kiva.DataCase, async: true

  import Kiva.LendingFixtures
  alias Kiva.{Lending, Portfolio, Commands, Accounts}
  alias Kiva.Lending.Loan

  setup do
    loan = loan_fixture(%{funded_amount_cents: 97_500}).loan

    {:ok, lender} =
      Accounts.register_user(%{email: "rl@kredo.test", password: "password", role: "lender"})

    Portfolio.lend(lender, loan.id, 2500)
    Lending.record_disbursal(loan.id)
    %{loan: loan, lender: lender}
  end

  test "record_repayment advances the schedule and credits lenders", %{loan: loan, lender: lender} do
    {:ok, item} = Lending.record_repayment(loan.id)
    assert item.status == "paid"

    profile = Lending.get_localized_loan(loan.slug, "en")
    assert profile.repayment.paid_count == 1
    assert profile.repayment.total_count == 8

    summary = Portfolio.portfolio_summary(lender.id)
    assert summary.returned_cents > 0
    assert is_nil(summary.available_to_relend_cents)
  end

  test "each payment notice matches the change in cumulative rounded shares" do
    %{loan: loan} = loan_fixture(%{funded_amount_cents: 95_000})

    {:ok, user} =
      Accounts.register_user(%{email: "cents@kredo.test", password: "password", role: "lender"})

    for _ <- 1..2, do: Portfolio.lend(user, loan.id, 2500)
    Lending.record_disbursal(loan.id)

    for {change, total} <- [{626, 626}, {624, 1250}] do
      assert {:ok, _} = Lending.record_repayment(loan.id)
      assert Kiva.Notifications.latest_for_lender(user.id).details["share_cents"] == change
      assert Portfolio.portfolio_summary(user.id).returned_cents == total
      assert Portfolio.impact_summary(user.id, "en").returned_cents == total
      assert Portfolio.filtered_totals(user.id).returned_cents == total
      assert [%{returned_cents: ^total}] = Portfolio.impact_groups(user.id, "en", "country")
    end
  end

  test "a lender's return never exceeds what they lent", %{loan: loan, lender: lender} do
    for _ <- 1..8, do: Lending.record_repayment(loan.id)
    summary = Portfolio.portfolio_summary(lender.id)
    assert summary.returned_cents <= summary.total_cents
  end

  test "fully repaying completes the loan", %{loan: loan} do
    for _ <- 1..8, do: Lending.record_repayment(loan.id)
    assert {:error, :fully_repaid} = Lending.record_repayment(loan.id)
    assert Repo.get!(Loan, loan.id).status == "completed"
  end

  test "record_repayment runs through the command registry (partner/staff only)", %{loan: loan} do
    {:ok, partner} =
      Accounts.register_user(%{email: "rp@kredo.test", password: "password", role: "partner"})

    partner = Accounts.set_managed_partner(partner, loan.partner_id)
    item = Lending.get_localized_loan(loan.slug, "en").next_payment
    params = %{"loan_id" => to_string(loan.id), "installment_id" => to_string(item.id)}
    assert {:ok, %{target_type: "loan"}} = Commands.execute("record_repayment", partner, params)

    {:ok, lender} =
      Accounts.register_user(%{email: "rl2@kredo.test", password: "password", role: "lender"})

    assert {:error, {:forbidden, "record_repayment", "lender"}} =
             Commands.execute("record_repayment", lender, %{"loan_id" => to_string(loan.id)})
  end
end
