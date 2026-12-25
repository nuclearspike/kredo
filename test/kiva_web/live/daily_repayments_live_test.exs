defmodule KivaWeb.DailyRepaymentsLiveTest do
  use KivaWeb.ConnCase, async: true
  import Phoenix.LiveViewTest
  import Kiva.CollectionFixtures
  import Kiva.LendingFixtures
  alias Kiva.{Audit, Repo}
  alias Kiva.Lending.RepaymentScheduleItem

  setup %{conn: conn} do
    base = partner_user_fixture()
    %{base: base, conn: log_in(conn, base.user)}
  end

  defp click(view, selector), do: view |> element(selector) |> render_click()
  defp search(view, q), do: view |> form("#repayments-search", %{q: q}) |> render_change()
  defp item(row), do: Repo.get!(RepaymentScheduleItem, row.item.id)

  test "Ana opens today's total, checks an older payment and cannot record future installments",
       %{conn: conn, base: base} do
    [today] = collection_loans(base, 1)
    [late] = collection_loans(base, 1, days: -31, term: 2)
    [future] = collection_loans(base, 1, days: 7)

    {:ok, dashboard, _} = live(conn, ~p"/partner")
    assert has_element?(dashboard, "#collections-today", "Due today · 1")
    assert has_element?(dashboard, "#collections-today", "$25")
    assert has_element?(dashboard, "#collections-overdue", "Overdue · 1")
    assert has_element?(dashboard, "#collections-future", "Due later · 1")
    {:ok, view, _} = dashboard |> click("#collections-today") |> follow_redirect(conn)
    assert has_element?(view, "#due-loan-#{today.loan.id}", "Rosa")
    assert has_element?(view, "#preview-receipts[disabled]")
    refute has_element?(view, "#due-loan-#{late.loan.id}")
    click(view, "#collections-overdue")
    assert has_element?(view, "#due-loan-#{late.loan.id}", "Days overdue · 31")
    click(view, "#collections-future")
    assert has_element?(view, "#due-loan-#{future.loan.id}", "Next payment")
    refute has_element?(view, "#repayment-list button")
    refute has_element?(view, "#receipt-selection")
    render_click(view, "record_repayment", %{"installment_id" => to_string(future.item.id)})
    assert item(future) == future.item
  end

  test "search and cancellation keep the actual receipts, and confirmation drops only those rows",
       %{conn: conn, base: base} do
    [a, b, c] = collection_loans(base, 3)
    [late] = collection_loans(base, 1, days: -3)
    {:ok, view, _} = live(conn, ~p"/partner/repayments")
    click(view, "#receipt-#{a.item.id}[aria-pressed=false]")
    search(view, b.loan.slug)
    assert has_element?(view, "#collections-today", "Due today · 1")
    refute has_element?(view, "#due-loan-#{a.loan.id}")
    click(view, "#receipt-#{b.item.id}[aria-pressed=false]")
    click(view, "#preview-receipts")
    assert has_element?(view, "#selection-total", "$50")
    assert has_element?(view, "#due-loan-#{a.loan.id}")
    assert has_element?(view, "#due-loan-#{b.loan.id}")
    refute has_element?(view, "#due-loan-#{c.loan.id}")
    click(view, "#cancel-receipts")
    assert has_element?(view, "#repayments-search-q[value='#{b.loan.slug}']")
    assert has_element?(view, "#receipt-#{b.item.id}[aria-pressed=true]")
    assert item(a) == a.item and item(b) == b.item

    click(view, "#receipt-#{b.item.id}[aria-pressed=true]")
    search(view, "")
    click(view, "#collections-overdue")
    click(view, "#receipt-#{late.item.id}[aria-pressed=false]")
    click(view, "#preview-receipts")
    click(view, "#confirm-receipts")
    assert has_element?(view, "#collection-result[role=status]", "Payments recorded · 2")
    assert item(a).status == "paid" and item(late).status == "paid"
    assert item(b) == b.item and item(c) == c.item
    assert has_element?(view, "#empty-payments")
    refute has_element?(view, "#receipt-selection")
    refute has_element?(view, "#payment-preview")
    refute has_element?(view, "#receipt-issues")
  end

  test "only the visible page can enter the batch and both pages stay available in preview", %{
    conn: conn,
    base: base
  } do
    rows = collection_loans(base, 26)
    last = List.last(rows)
    {:ok, view, _} = live(conn, ~p"/partner/repayments")
    click(view, "#add-page")
    assert has_element?(view, "#selection-total", "Selected payments · 25")
    click(view, "#next-payments")
    assert has_element?(view, "#receipt-#{last.item.id}[aria-pressed=false]")
    click(view, "#receipt-#{last.item.id}[aria-pressed=false]")
    click(view, "#preview-receipts")
    assert has_element?(view, "#selection-total", "Selected payments · 26")
    refute has_element?(view, "#due-loan-#{last.loan.id}")
    click(view, "#next-payments")
    assert has_element?(view, "#due-loan-#{last.loan.id}")
    click(view, "#previous-payments")
    click(view, "#cancel-receipts")
    assert has_element?(view, "#receipt-#{last.item.id}[aria-pressed=true]")
    click(view, "#clear-receipts")
    assert has_element?(view, "#preview-receipts[disabled]")
    click(view, "#record-#{last.item.id}")
    assert item(last).status == "paid"
    assert has_element?(view, "#record-#{hd(rows).item.id}")
    refute has_element?(view, "#repayment-pages")
  end

  test "another tab wins one row, the other succeeds, and a stale retry stays recoverable", %{
    conn: conn,
    base: base
  } do
    [a, b] = collection_loans(base, 2, days: -31, term: 2)
    {:ok, view, _} = live(conn, ~p"/partner/repayments")
    {:ok, second, _} = live(conn, ~p"/partner/repayments")
    click(view, "#add-page")
    click(view, "#preview-receipts")
    click(second, "#record-#{a.item.id}")
    click(view, "#confirm-receipts")

    assert has_element?(view, "#collection-result[role=status]", "Payments recorded · 1")
    assert has_element?(view, "#failed-#{a.item.id}", a.loan.slug)
    refute has_element?(view, "#failed-#{b.item.id}")
    assert has_element?(view, "#selection-total", "Selected payments · 1")
    before = Audit.list_events()
    click(view, "#preview-receipts")
    refute has_element?(view, "#confirm-receipts")
    assert has_element?(view, "[role=alert]", "No payment recorded")
    refute has_element?(view, "#collection-result[role=status]", "Payments recorded")
    assert has_element?(view, "#failed-#{a.item.id}")
    assert Audit.list_events() == before
    click(view, "#discard-#{a.item.id}")
    refute has_element?(view, "#receipt-issues")

    for row <- [a, b] do
      assert item(row).status == "paid"
      next = hd(row.rest)
      assert Repo.get!(RepaymentScheduleItem, next.id) == next
      assert has_element?(view, "#record-#{next.id}")
    end
  end

  test "a changed receipt stays out of the preview and can be corrected after a partial result",
       %{conn: conn, base: base} do
    [a, b] = collection_loans(base, 2)
    {:ok, view, _} = live(conn, ~p"/partner/repayments")
    click(view, "#add-page")

    revised =
      a.item |> Ecto.Changeset.change(due_on: Date.add(a.item.due_on, -2)) |> Repo.update!()

    click(view, "#preview-receipts")
    assert has_element?(view, "#failed-#{a.item.id}")
    assert has_element?(view, "#selection-total", "Selected payments · 1")
    refute has_element?(view, "#due-loan-#{a.loan.id}")
    click(view, "#confirm-receipts")
    assert item(b).status == "paid" and item(a) == revised
    assert has_element?(view, "#failed-#{a.item.id}")
    click(view, "#discard-#{a.item.id}")
    click(view, "#collections-overdue")
    click(view, "#receipt-#{a.item.id}")
    click(view, "#preview-receipts")
    assert has_element?(view, "#due-loan-#{a.loan.id}", "Days overdue · 2")
    click(view, "#confirm-receipts")
    assert item(a).status == "paid"
    refute has_element?(view, "#receipt-issues")
  end

  test "a second confirmation of the last payment cannot claim success", %{conn: conn, base: base} do
    [a] = collection_loans(base, 1)

    tabs =
      for _ <- 1..2 do
        {:ok, view, _} = live(conn, ~p"/partner/repayments")
        click(view, "#receipt-#{a.item.id}[aria-pressed=false]")
        click(view, "#preview-receipts")
        view
      end

    [first, second] = tabs
    click(first, "#confirm-receipts")
    before = Audit.list_events()
    click(second, "#confirm-receipts")
    assert has_element?(second, "[role=alert]", "No payment recorded")
    refute has_element?(second, "#collection-result[role=status]", "Payments recorded")
    assert has_element?(second, "#failed-#{a.item.id}")
    assert before == Audit.list_events()
  end
end
