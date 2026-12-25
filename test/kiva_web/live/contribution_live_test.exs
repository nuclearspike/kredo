defmodule KivaWeb.ContributionLiveTest do
  use KivaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Kiva.LendingFixtures
  alias Kiva.{Accounts, Basket, Portfolio}

  setup %{conn: conn} do
    loan =
      loan_fixture(%{loan_amount_cents: 10_000, funded_amount_cents: 0}, schedule: false).loan

    {:ok, lender} =
      Accounts.register_user(%{
        email: "demo-lender@kredo.test",
        password: "password",
        role: "lender"
      })

    {:ok, other} =
      Accounts.register_user(%{
        email: "demo-other@kredo.test",
        password: "password",
        role: "lender"
      })

    %{conn: log_in(conn, lender), lender: lender, other: other, loan: loan}
  end

  test "the drawer and loan page offer just the last $25, cancel does nothing and confirm is single use",
       %{conn: conn, loan: loan, lender: lender, other: other} do
    Portfolio.lend(other, loan.id, 7500)
    {:ok, list, _} = live(conn, ~p"/loans")
    render_click(list, "open_drawer", %{"slug" => loan.slug})
    assert has_element?(list, "#loan-drawer [phx-value-cents='2500']")
    refute has_element?(list, "#loan-drawer [phx-value-cents='5000']")
    refute has_element?(list, "#loan-drawer .dropdown")
    {:ok, view, _} = live(conn, ~p"/loans/#{loan.slug}")
    assert has_element?(view, "#lend-form option[value='2500']")
    refute has_element?(view, "#lend-form option[value='5000']")
    assert has_element?(view, "#lend-remaining", "$25")

    preview = fn ->
      view |> form("#lend-form") |> render_submit(%{action: "lend", amount_cents: "2500"})
    end

    preview.()
    view |> element("#cancel-lend") |> render_click()
    render_click(view, "confirm_lend")
    assert Portfolio.list_user_lendings(lender.id) == []
    preview.()
    view |> element("#confirm-lend") |> render_click()
    render_click(view, "confirm_lend")
    assert has_element?(view, "#lend-receipt", "Rosa")
    assert has_element?(view, "#lend-receipt", "$25")
    assert has_element?(view, "#lend-receipt", "75%")
    assert has_element?(view, "#lend-receipt", "100%")
    refute has_element?(view, "#lend-form")
    assert [%{amount_cents: 2500}] = Portfolio.list_user_lendings(lender.id)
  end

  test "a stale preview needs a fresh choice and a stale basket add cannot claim success", %{
    conn: conn,
    loan: loan,
    lender: lender,
    other: other
  } do
    {:ok, v, _} = live(conn, ~p"/loans/#{loan.slug}")
    {:ok, tab, _} = live(conn, ~p"/loans/#{loan.slug}")

    v
    |> form("form[phx-submit='lend_action']")
    |> render_submit(%{action: "lend", amount_cents: "10000"})

    Portfolio.lend(other, loan.id, 7500)

    tab
    |> form("form[phx-submit='lend_action']")
    |> render_submit(%{action: "basket", amount_cents: "10000"})

    refute has_element?(tab, "#flash-info", "Added")
    assert has_element?(tab, "#lend-problem", "$25")
    assert Basket.count(lender.id) == 0
    v |> element("button[phx-click='confirm_lend']") |> render_click()
    assert has_element?(v, "#lend-problem", "$25")
    refute has_element?(v, "#confirm-lend")
    refute has_element?(v, "#lend-form option[value='10000']")
    assert Portfolio.list_user_lendings(lender.id) == []
    v |> form("#lend-form") |> render_submit(%{action: "lend", amount_cents: "2500"})
    v |> element("#confirm-lend") |> render_click()
    assert has_element?(v, "#lend-receipt", "$25")
  end

  test "chat retires a confirmed action and permits a deliberate second contribution", %{
    conn: conn,
    lender: lender,
    loan: loan
  } do
    {:ok, v, _} =
      live_isolated(conn, KivaWeb.ChatLive, session: %{"user_id" => lender.id, "locale" => "en"})

    v |> element("#kiva-chat-root button[title]") |> render_click()

    send_message = fn ->
      v |> form("#kiva-chat-root form") |> render_submit(%{"message" => "Lend $25 to Rosa"})
    end

    confirm = "#kiva-chat-root button[phx-click='confirm_command']"
    send_message.()
    v |> element(confirm) |> render_click()
    refute has_element?(v, confirm)
    assert has_element?(v, "#kiva-chat-root a[href='/loans/#{loan.slug}']")
    assert has_element?(v, "#kiva-chat-root [role='status']", "$25")
    send_message.()
    v |> element(confirm) |> render_click()
    assert Portfolio.portfolio_summary(lender.id).total_cents == 5000
  end

  test "partial checkout shows the accepted amount, preserves the stale row and needs explicit correction",
       %{conn: conn, lender: lender, loan: loan, other: other} do
    open = loan_fixture().loan
    Basket.add(lender.id, loan.id, 10_000)
    Basket.add(lender.id, open.id, 5000)
    {:ok, v, _} = live(conn, ~p"/basket")
    Portfolio.lend(other, loan.id, 7500)
    v |> element("button[phx-click='checkout']") |> render_click()
    assert has_element?(v, "#basket-receipt", "$50")
    assert has_element?(v, "#basket-item-#{loan.id}", "Rosa")
    assert has_element?(v, "#basket-item-#{loan.id}", "$100")
    assert has_element?(v, "#basket-problem-#{loan.id}", "$25")
    v |> element("#basket-change-#{loan.id}") |> render_click()
    assert Basket.total_cents(lender.id) == 2500
    assert Portfolio.portfolio_summary(lender.id).total_cents == 5000

    assert {:error, {:live_redirect, %{to: "/portfolio"}}} =
             v |> element("#checkout") |> render_click()

    assert Basket.count(lender.id) == 0
    assert Portfolio.portfolio_summary(lender.id).total_cents == 7500
  end

  test "a smaller gap that still fits produces a receipt from the locked loan", %{
    conn: conn,
    loan: loan,
    other: other
  } do
    {:ok, view, _} = live(conn, ~p"/loans/#{loan.slug}")
    view |> form("#lend-form") |> render_submit(%{action: "lend", amount_cents: "2500"})
    Portfolio.lend(other, loan.id, 5000)
    view |> element("#confirm-lend") |> render_click()
    assert has_element?(view, "#lend-receipt", "50%")
    assert has_element?(view, "#lend-receipt", "75%")
    assert has_element?(view, "#lend-remaining", "$25")
    refute has_element?(view, "#lend-amount option[value='5000']")
  end

  test "an expired drawer choice never adds a smaller amount", %{
    conn: conn,
    loan: loan,
    lender: lender,
    other: other
  } do
    {:ok, view, _} = live(conn, ~p"/loans")
    render_click(view, "open_drawer", %{"slug" => loan.slug})
    view |> element("#drawer-amount-5000") |> render_click()
    Portfolio.lend(other, loan.id, 7500)
    view |> element("#drawer-add") |> render_click()
    assert has_element?(view, "#drawer-problem", "$25")
    refute has_element?(view, "#drawer-amount-5000")
    assert Basket.count(lender.id) == 0
    view |> element("#drawer-add") |> render_click()
    assert Basket.total_cents(lender.id) == 2500
  end
end
