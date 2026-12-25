defmodule KivaWeb.NotificationsLiveTest do
  use KivaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Kiva.LendingFixtures
  alias Kiva.{Portfolio, Lending, Accounts, Notifications}

  test "lender sees their notification feed and viewing marks read", %{conn: conn} do
    loan = loan_fixture(%{funded_amount_cents: 97_500}).loan

    {:ok, lender} =
      Accounts.register_user(%{email: "nl@kredo.test", password: "password", role: "lender"})

    Portfolio.lend(lender, loan.id, 2500)
    Lending.record_disbursal(loan.id)
    Lending.record_repayment(loan.id)

    conn = log_in(conn, lender)
    {:ok, _view, html} = live(conn, ~p"/notifications")
    assert html =~ "Repayment received"
    assert Notifications.unread_count(lender.id) == 0
  end

  test "only a connected page marks its own 30 notices read, and a new notice cannot shift the cursor",
       %{conn: conn} do
    lender = user_fixture()
    conn = log_in(conn, lender)
    old = Notifications.create(lender.id, "repayment", "Legacy", "old text", "/portfolio")
    for _ <- 1..29, do: Notifications.create(lender.id, "loan_funded", nil, nil)
    task = Notifications.create(lender.id, "changes_requested", nil, "Please revise")
    get(conn, ~p"/notifications")
    assert Notifications.unread_count(lender.id) == 31
    {:ok, view, _} = live(conn, ~p"/notifications")
    assert has_element?(view, "#tasks #tasks-#{task.id}")
    refute has_element?(view, "#news-#{old.id}")
    assert has_element?(view, "#unread-count", "1")
    assert Kiva.Repo.reload!(old) == old
    incoming = Notifications.create(lender.id, "loan_funded", nil, nil)
    view |> element("#older-notifications") |> render_click()
    assert has_element?(view, "#news-#{old.id} a[href='/portfolio']")
    assert Kiva.Repo.reload!(old).read_at
    assert Kiva.Repo.reload!(incoming) == incoming
    refute has_element?(view, "#older-notifications")
    assert Notifications.unread_count(lender.id) == 1
  end

  test "a partner can also reach their notification feed", %{conn: conn} do
    base = submitted_loan_fixture()
    Kiva.Lending.request_changes(base.draft.id, "fix the story")
    conn = log_in(conn, base.user)
    {:ok, _view, html} = live(conn, ~p"/notifications")
    assert html =~ "Changes requested"
  end
end
