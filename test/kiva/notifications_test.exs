defmodule Kiva.NotificationsTest do
  use Kiva.DataCase, async: true

  import Kiva.LendingFixtures
  alias Kiva.{Notifications, Portfolio, Lending, Accounts}

  setup do
    loan = loan_fixture().loan

    {:ok, lender} =
      Accounts.register_user(%{email: "nt@kredo.test", password: "password", role: "lender"})

    %{loan: loan, lender: lender}
  end

  test "a repayment notifies the loan's lenders", %{loan: loan, lender: lender} do
    Portfolio.lend(lender, loan.id, 60_000)
    Lending.record_disbursal(loan.id)
    assert {:ok, _} = Lending.record_repayment(loan.id)
    assert Notifications.unread_count(lender.id) >= 1
    assert [%{type: "repayment"} | _] = Notifications.list_for_user(lender.id)
  end

  test "fully funding notifies lenders", %{loan: loan, lender: lender} do
    Portfolio.lend(lender, loan.id, 60_000)
    assert Enum.any?(Notifications.list_for_user(lender.id), &(&1.type == "loan_funded"))
  end

  test "read receipts only affect the recipient's selected notices", %{lender: lender} do
    note = Notifications.create(lender.id, "news", "First", "First")
    Notifications.create(lender.id, "news", "Second", "Second")

    {:ok, other} =
      Accounts.register_user(%{email: "other@kredo.test", password: "password", role: "lender"})

    unrelated = Notifications.create(other.id, "news", "Unrelated", "Unrelated")

    assert {:ok, %{count: 1}} =
             Kiva.Commands.execute("read_notifications", lender, %{
               "ids" => [note.id, unrelated.id]
             })

    assert Notifications.unread_count(lender.id) == 1
    assert Repo.reload!(unrelated) == unrelated
  end
end
