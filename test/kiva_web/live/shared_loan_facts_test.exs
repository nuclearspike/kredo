defmodule KivaWeb.SharedLoanFactsTest do
  use KivaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Kiva.LendingFixtures
  alias Kiva.{Accounts, Audit, Commands, Lending, Notifications, Portfolio, Repo}
  alias Kiva.Borrowers.Borrower

  setup do
    # Acquire the shared sector before the Spanish locale, as in LoanSignInTest.
    %{loan: loan, partner: partner, borrower: borrower} =
      loan_fixture(%{funded_amount_cents: 0, loan_amount_cents: 10_000, repayment_term_months: 2},
        schedule: false
      )

    Repo.insert!(
      %Kiva.Localization.Locale{code: "es", english_name: "Spanish", native_name: "Español"},
      on_conflict: :nothing
    )

    rosa = user_fixture(%{role: "borrower", default_locale_code: "es"})
    lender = user_fixture()

    borrower |> Borrower.changeset(%{user_id: rosa.id}) |> Repo.update!()
    agent = Accounts.set_managed_partner(user_fixture(%{role: "partner"}), partner.id)
    %{rosa: rosa, lender: lender, loan: loan, agent: agent}
  end

  defp plan(loan, days_ago) do
    Lending.create_principal_repayment_schedule(
      loan.id,
      Date.add(Date.utc_today(), -days_ago),
      2,
      10_000
    )

    Lending.get_localized_loan(loan.slug, "en").schedule.items
  end

  defp contribute(user, loan, amount) do
    assert {:ok, _} =
             Commands.execute("complete_demo_lend", user, %{
               "loan_id" => loan.id,
               "amount_cents" => amount
             })
  end

  defp release(user, loan) do
    assert {:ok, _} = Commands.execute("record_disbursal", user, %{"loan_id" => loan.id})
  end

  defp snapshot(loan, people) do
    {Repo.reload!(loan), Lending.get_localized_loan(loan.slug, "en").schedule,
     Enum.map(people, &Notifications.list_for_user(&1.id)),
     Audit.list_for_target("loan", loan.id) |> Enum.sort_by(& &1.id)}
  end

  test "a plan is not a bill, even after funding or early release", %{
    conn: conn,
    loan: loan,
    rosa: rosa,
    lender: lender,
    agent: agent
  } do
    [first, _] = plan(loan, 60)
    params = %{"loan_id" => loan.id, "installment_id" => first.id}
    contribute(lender, loan, 2500)
    borrower = log_in(conn, rosa)
    {:ok, portal, _} = live(borrower, ~p"/portal")
    assert has_element?(portal, "#current-loan", "aún no ha entregado")
    refute has_element?(portal, "[data-next-payment]")
    {:ok, view, _} = live(log_in(conn, agent), ~p"/loans/#{loan.slug}")
    assert has_element?(view, "#repayment-schedule h2", "Planned")
    refute has_element?(view, "#record-repayment")
    view |> element("#record-disbursal") |> render_click()
    assert has_element?(view, "#loan-facts", "released the funds")
    refute has_element?(view, "#record-repayment")
    {:ok, early, _} = live(borrower, ~p"/portal")
    assert has_element?(early, "#current-loan", "El socio entregó")
    assert has_element?(early, "#current-loan", "hasta que se financie")
    refute has_element?(early, "[data-next-payment]")
    assert Lending.partner_overview(loan.partner_id).repayments_due_count == 0
    before = snapshot(loan, [lender, rosa])

    assert {:error, {:ineligible, _, :no_repayment_due}} =
             Commands.execute("record_repayment", agent, params)

    assert {:error, _} = Commands.execute("record_disbursal", agent, params)
    assert before == snapshot(loan, [lender, rosa])

    contribute(lender, loan, 7500)
    {:ok, active, _} = live(borrower, ~p"/portal")
    assert has_element?(active, "#current-loan [data-next-payment='#{first.id}']", "vencimiento")
    assert Lending.partner_overview(loan.partner_id).repayments_due_count == 1
  end

  test "an early release with historical payments retains the paid sum but creates no bill", %{
    conn: conn,
    loan: loan,
    lender: lender,
    agent: agent,
    rosa: rosa
  } do
    [first, _] = plan(loan, 60)
    contribute(lender, loan, 7500)
    release(agent, loan)
    # Preserve the old demo's recorded payment without a matching loan reference on its notice.
    first |> Ecto.Changeset.change(status: "paid", paid_on: Date.utc_today()) |> Repo.update!()
    Notifications.create(lender.id, "repayment", "Repayment received", nil, "/portfolio")
    before = snapshot(loan, [lender])
    {:ok, portal, _} = live(log_in(conn, rosa), ~p"/portal")
    {:ok, profile, _} = live(log_in(conn, lender), ~p"/loans/#{loan.slug}")
    {:ok, impact, _} = live(log_in(conn, lender), ~p"/portfolio")

    assert has_element?(portal, "#current-loan [data-repaid='1']", "50 $")
    assert has_element?(profile, "#loan-facts [data-repaid='1']", "$50")
    refute has_element?(portal, "[data-next-payment]")
    refute has_element?(profile, "[data-next-payment]")
    assert has_element?(impact, "#latest-change a[href='/notifications']")
    refute has_element?(impact, "#latest-change [data-share]")
    assert before == snapshot(loan, [lender])
  end

  test "a fully funded loan waits for release, and a future installment stays out of the due list",
       %{conn: conn, loan: loan, lender: lender, agent: agent} do
    [first, _] = plan(loan, 0)
    contribute(lender, loan, 10_000)
    params = %{"loan_id" => loan.id, "installment_id" => first.id}
    {:ok, page, _} = live(log_in(conn, agent), ~p"/loans/#{loan.slug}")
    assert has_element?(page, "#loan-facts", "No payment is due")
    refute has_element?(page, "[data-next-payment]")
    refute has_element?(page, "#loan-facts progress")
    assert {:error, _} = Commands.preview("record_repayment", agent, params)
    page |> element("#record-disbursal") |> render_click()
    assert has_element?(page, "#loan-facts [data-next-payment]", "Next payment")
    refute has_element?(page, "#record-repayment")
    assert {:error, _} = Commands.execute("record_repayment", agent, params)
    assert Lending.partner_repayments_due(loan.partner_id).rows == []
    assert Lending.partner_overview(loan.partner_id).repayments_due_count == 0
  end

  test "each installment changes one loan once for the partner, Rosa and each lender", %{
    conn: conn,
    loan: loan,
    rosa: rosa,
    lender: lender,
    agent: agent
  } do
    [first, last] = plan(loan, 60)
    second = user_fixture()
    contribute(lender, loan, 2500)
    contribute(lender, loan, 5000)
    contribute(second, loan, 2500)
    release(agent, loan)
    params = %{"loan_id" => loan.id, "installment_id" => first.id}
    other = partner_user_fixture().user
    people = [lender, second, rosa, agent, other]
    before = snapshot(loan, people)

    assert {:error, {:ineligible, _, :wrong_partner}} =
             Commands.execute("record_repayment", other, params)

    assert {:error, _} = Commands.execute("record_repayment", agent, %{"loan_id" => loan.id})

    assert {:error, _} =
             Commands.preview("record_repayment", agent, %{params | "installment_id" => last.id})

    assert before == snapshot(loan, people)
    partner = log_in(conn, agent)
    {:ok, queue, _} = live(partner, ~p"/partner/repayments?q=Rosa")
    {:ok, stale, _} = live(partner, ~p"/loans/#{loan.slug}")
    assert has_element?(queue, "#due-loan-#{loan.id}", "due on")
    queue |> element("#record-#{first.id}") |> render_click()
    assert has_element?(queue, "#record-#{last.id}")
    after_first = snapshot(loan, people)
    stale |> element("#record-repayment") |> render_click()
    assert has_element?(stale, "[role=alert]", "No payment recorded")
    assert has_element?(stale, "#record-repayment[phx-value-installment_id='#{last.id}']")
    assert after_first == snapshot(loan, people)

    stale |> element("#record-repayment") |> render_click()
    assert has_element?(stale, "#loan-facts [data-complete]")
    refute has_element?(stale, "#record-repayment")
    after_last = snapshot(loan, people)
    queue |> element("#record-#{last.id}") |> render_click()
    assert has_element?(queue, "[role=alert]", "No payment recorded")
    refute has_element?(queue, "#due-loan-#{loan.id}")
    assert after_last == snapshot(loan, people)
    assert Lending.partner_overview(loan.partner_id).repayments_due_count == 0

    {:ok, portal, _} = live(log_in(conn, rosa), ~p"/portal")
    assert has_element?(portal, "#current-loan [data-complete]", "No quedan pagos")
    refute has_element?(portal, "[data-next-payment]")
    assert has_element?(portal, "#portal-update [data-payment='#{last.id}']", "Último pago")
    refute has_element?(portal, "[data-share]")
    refute Map.has_key?(hd(Notifications.list_for_user(rosa.id)).details, "share_cents")

    for {user, share} <- [{lender, 3750}, {second, 1250}] do
      assert [final, previous] =
               Enum.filter(Notifications.list_for_user(user.id), &(&1.type == "repayment"))

      assert final.details == %{
               "amount_cents" => 5000,
               "completed" => true,
               "installment_id" => last.id,
               "share_cents" => share
             }

      refute previous.details["completed"]
      assert Portfolio.impact_summary(user.id, "en").returned_cents == 2 * share
      {:ok, portfolio, _} = live(log_in(conn, user), ~p"/portfolio")

      assert has_element?(
               portfolio,
               "#latest-change [data-payment='#{last.id}']",
               "Final repayment"
             )

      assert has_element?(
               portfolio,
               "#latest-change [data-share]",
               Kiva.Localization.format_money(share, "USD", "en")
             )

      assert has_element?(portfolio, "#latest-change time[datetime]")
      assert has_element?(portfolio, "#latest-change a[href='/loans/#{loan.slug}']", "Rosa")
      {:ok, profile, _} = live(log_in(conn, user), ~p"/loans/#{loan.slug}")
      assert has_element?(profile, "#loan-facts [data-complete]")
      refute has_element?(profile, "#loan-facts [data-next-payment]")
      {:ok, feed, _} = live(log_in(conn, user), ~p"/notifications")
      assert has_element?(feed, "#news-#{previous.id}", "Repayment of")

      assert has_element?(
               feed,
               "#news-#{final.id} [data-payment='#{last.id}']",
               "Final repayment"
             )
    end
  end

  test "one action exposes older loans without a second current loan", %{
    conn: conn,
    loan: loan,
    rosa: rosa
  } do
    newer = loan_fixture(%{borrower_id: loan.borrower_id}).loan
    {:ok, portal, _} = live(log_in(conn, rosa), ~p"/portal")
    assert has_element?(portal, "#current-loan")
    assert has_element?(portal, "details#older-loans:not([open]) summary", "(1)")
    assert has_element?(portal, "#loan-history #older-loan-#{loan.id}")
    refute has_element?(portal, "#older-loan-#{newer.id}")
  end
end
