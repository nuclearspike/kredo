defmodule KivaWeb.LoanSignInTest do
  use KivaWeb.ConnCase, async: true
  import Phoenix.LiveViewTest
  import Kiva.LendingFixtures

  alias Kiva.{Basket, Portfolio, Repo}
  alias Kiva.Lending.Loan

  setup do
    loan =
      loan_fixture(%{loan_amount_cents: 10_000, funded_amount_cents: 0}, schedule: false).loan

    %{loan: loan, lender: user_fixture()}
  end

  defp attribute(html, selector, name) do
    [value] =
      html |> LazyHTML.from_document() |> LazyHTML.query(selector) |> LazyHTML.attribute(name)

    value
  end

  defp href(view, selector), do: attribute(render(view), selector, "href")

  defp submit(conn, path, user, password \\ "password") do
    post(conn, path, user: %{email: user.email, password: password})
  end

  defp assert_unchanged(loan, lender) do
    assert Repo.get!(Loan, loan.id) == loan
    assert Portfolio.list_user_lendings(lender.id) == []
    assert Basket.count(lender.id) == 0
  end

  test "the chosen loan survives a bad password, a retry and the return to filtered results",
       %{conn: conn, loan: loan, lender: lender} do
    {:ok, list, _} = live(conn, ~p"/loans?locale=es")
    list |> element("[phx-value-id='#{loan.sector_id}']") |> render_click()
    list |> element("[phx-value-status='all']") |> render_click()
    list |> form("#loan-search", q: "tejido") |> render_submit()
    list |> element("[phx-value-slug='#{loan.slug}']") |> render_click()
    list |> element("#drawer-amount-5000") |> render_click()

    assert has_element?(list, "#drawer-amount-5000[aria-pressed='true']")
    link = href(list, "#drawer-sign-in")
    {:ok, detail, _} = live(conn, href(list, "#drawer-full-loan"))
    assert href(detail, "#loan-sign-in") == link
    assert href(list, "#header-sign-in") == link
    conn = conn |> init_test_session(locale: "es") |> get(link)
    form = html_response(conn, 200)
    assert attribute(form, "#demo-sign-in", "action") == link
    assert attribute(form, "#login-form", "action") == link

    assert form |> LazyHTML.from_document() |> LazyHTML.query("#chosen-loan") |> LazyHTML.text() =~
             "Rosa"

    assert form |> LazyHTML.from_document() |> LazyHTML.query("#chosen-loan") |> LazyHTML.text() =~
             "Préstamo de tejido"

    failed = submit(recycle(conn), link, lender, "incorrect")
    refute get_session(failed, :user_id)
    retry = html_response(failed, 401)
    assert attribute(retry, "#login-email", "value") == lender.email
    assert attribute(retry, "#login-password", "value") == ""
    action = attribute(retry, "#login-form", "action")
    assert action == link
    assert_unchanged(loan, lender)

    success = submit(recycle(failed), action, lender)
    assert get_session(success, :user_id) == lender.id
    assert get_session(success, :locale) == "es"
    target = redirected_to(success)
    assert URI.parse(target).path == ~p"/loans/#{loan.slug}"
    {:ok, page, _} = live(recycle(success), target)
    assert has_element?(page, "#lend-amount option[value='5000'][selected]")
    refute has_element?(page, "#lend-preview")
    refute has_element?(page, "#lend-receipt")
    {:ok, results, _} = live(recycle(success), href(page, "#back-to-loans"))
    assert has_element?(results, "#loan-search-q[value='tejido']")
    assert has_element?(results, "[phx-value-status='all'].btn-secondary")
    assert has_element?(results, "[phx-value-id='#{loan.sector_id}'].btn-primary")
    assert has_element?(results, "[phx-value-slug='#{loan.slug}']")
    assert_unchanged(loan, lender)
  end

  test "full-page sign-in keeps each tab's loan, even with the same name or a fresh session",
       %{conn: conn, loan: loan, lender: lender} do
    other = loan_fixture(%{}, schedule: false).loan
    {:ok, page, _} = live(conn, ~p"/loans/#{loan.slug}")
    selected = href(page, "#loan-sign-in")
    assert href(page, "#header-sign-in") == selected
    first = get(conn, selected)
    second = get(recycle(first), ~p"/login?loan=#{other.slug}")

    assert attribute(html_response(second, 200), "#back-to-loan", "href") ==
             ~p"/loans/#{other.slug}"

    action = attribute(html_response(first, 200), "#login-form", "action")
    assert redirected_to(submit(recycle(second), action, lender)) == ~p"/loans/#{loan.slug}"
    # The selected GET link survives the loss of the first session.
    fresh = get(build_conn(), selected)

    assert attribute(html_response(fresh, 200), "#back-to-loan", "href") ==
             ~p"/loans/#{loan.slug}"

    assert redirected_to(submit(recycle(fresh), ~p"/login", lender)) == ~p"/loans"
    assert_unchanged(loan, lender)
  end

  test "a change of language keeps the chosen loan and discards unrelated parameters", %{
    conn: conn,
    loan: loan
  } do
    login = ~p"/login?#{[loan: loan.slug, q: "tejido", amount_cents: 5000]}"

    conn =
      conn
      |> put_req_header("referer", "http://localhost#{login}&locale=en&return_to=/admin")
      |> get(~p"/locale/es")

    assert redirected_to(conn) == login
    assert get_session(conn, :locale) == "es"
  end

  test "a stale sign-in form cannot authenticate and returns to a fresh GET for this loan",
       %{conn: conn, loan: loan, lender: lender} do
    link = ~p"/login?loan=#{loan.slug}"
    expired = conn |> put_private(:plug_skip_csrf_protection, false) |> submit(link, lender)
    refute get_session(expired, :user_id)
    assert redirected_to(expired, 303) == link
    retry = get(recycle(expired), link)
    assert attribute(html_response(retry, 200), "#login-form", "action") == link
    assert_unchanged(loan, lender)
  end

  test "another role keeps its own dashboard and language, even with a selected loan",
       %{conn: conn, loan: loan} do
    Repo.insert!(
      %Kiva.Localization.Locale{code: "es", english_name: "Spanish", native_name: "Español"},
      on_conflict: :nothing
    )

    user = user_fixture(%{role: "borrower", default_locale_code: "es"})
    logged = submit(conn, ~p"/login?loan=#{loan.slug}", user)
    assert redirected_to(logged) == ~p"/portal"
    assert get_session(logged, :locale) == "es"
    assert get_session(logged, :user_id) == user.id
  end

  test "a closed public loan remains visible without any lending controls",
       %{conn: conn, loan: loan, lender: lender} do
    login = get(conn, ~p"/login?loan=#{loan.slug}")

    closed =
      loan
      |> Ecto.Changeset.change(status: "funded", funded_amount_cents: 10_000)
      |> Repo.update!()

    logged =
      submit(
        recycle(login),
        attribute(html_response(login, 200), "#demo-sign-in", "action"),
        lender
      )

    assert redirected_to(logged) == ~p"/loans/#{loan.slug}"
    {:ok, page, _} = live(recycle(logged), redirected_to(logged))
    assert has_element?(page, "#loan-closed", "Funded")
    assert has_element?(page, "#back-to-loans[href='/loans']")
    refute has_element?(page, "#lend-form")
    refute has_element?(page, "#loan-sign-in")
    assert_unchanged(closed, lender)
  end

  test "a smaller gap requires a fresh amount and never starts a preview",
       %{conn: conn, loan: loan, lender: lender} do
    login = get(conn, ~p"/login?loan=#{loan.slug}&amount_cents=5000")
    changed = loan |> Ecto.Changeset.change(funded_amount_cents: 7_500) |> Repo.update!()

    logged =
      submit(
        recycle(login),
        attribute(html_response(login, 200), "#login-form", "action"),
        lender
      )

    {:ok, page, _} = live(recycle(logged), redirected_to(logged))
    assert has_element?(page, "#lend-problem", "$25")
    assert has_element?(page, "#lend-amount[required] option[value='']")
    refute has_element?(page, "#lend-amount option[value='5000']")
    refute has_element?(page, "#lend-preview")
    assert_unchanged(changed, lender)
  end

  test "a removed listing, a malformed choice and arbitrary destinations reveal no private loan",
       %{conn: conn, loan: loan, lender: lender} do
    login = get(conn, ~p"/login?loan=#{loan.slug}&q=weaving")
    private = loan |> Ecto.Changeset.change(status: "draft") |> Repo.update!()

    logged =
      submit(
        recycle(login),
        attribute(html_response(login, 200), "#login-form", "action"),
        lender
      )

    assert redirected_to(logged) == ~p"/loans?q=weaving"
    assert Phoenix.Flash.get(logged.assigns.flash, :error) == "Loan not found."

    form =
      get(conn, ~p"/login?loan=#{loan.slug}") |> html_response(200) |> LazyHTML.from_document()

    assert LazyHTML.query(form, "#chosen-loan") |> LazyHTML.text() == ""
    assert {:error, {:live_redirect, %{to: "/loans"}}} = live(conn, ~p"/loans/#{loan.slug}")
    {:ok, list, _} = live(conn, ~p"/loans?status=draft")
    render_click(list, "open_drawer", %{"slug" => loan.slug})
    refute has_element?(list, "#drawer-sign-in")

    for target <- ["//elsewhere.example", "https://elsewhere.example", "../admin", ["x"]] do
      logged =
        post(conn, ~p"/login", %{
          "user" => %{"email" => lender.email, "password" => "password"},
          "loan" => target,
          "return_to" => "//elsewhere.example",
          "status" => "draft",
          "q" => %{}
        })

      assert redirected_to(logged) == ~p"/loans"
    end

    assert_unchanged(private, lender)
  end

  test "home features only available loans and mobile navigation exposes the main links",
       %{conn: conn, loan: loan, lender: lender} do
    for attrs <- [%{status: "funded"}, %{status: "repaying"}, %{funded_amount_cents: 100_000}] do
      loan_fixture(attrs, schedule: false)
    end

    home = get(conn, ~p"/") |> html_response(200) |> LazyHTML.from_document()

    assert LazyHTML.query(home, "#featured-loans a.card") |> LazyHTML.attribute("href") == [
             ~p"/loans/#{loan.slug}"
           ]

    assert LazyHTML.query(home, "#demo-disclosure") |> LazyHTML.text() =~ "no real money"
    {:ok, view, _} = live(log_in(conn, lender), ~p"/loans")

    for path <- ~w(/loans /teams /portfolio /faq) do
      assert has_element?(view, "#mobile-navigation a[href='#{path}']")
    end

    for label <- ["Basket", "Notifications", "Account for Test User", "Language"] do
      assert has_element?(view, "header [aria-label='#{label}']")
    end
  end
end
