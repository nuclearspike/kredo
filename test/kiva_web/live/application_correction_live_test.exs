defmodule KivaWeb.ApplicationCorrectionLiveTest do
  use KivaWeb.ConnCase, async: true
  import Phoenix.LiveViewTest
  import Kiva.LendingFixtures
  alias Kiva.{Commands, LoanApplications, Repo}

  test "staff return Rosa's draft, the partner corrects it and the portal keeps notes private", %{
    conn: conn
  } do
    %{staff: staff, draft: draft, user: partner, borrower: rosa} = submitted_loan_fixture()
    borrower = user_fixture(%{role: "borrower"})
    rosa |> Ecto.Changeset.change(user_id: borrower.id) |> Repo.update!()
    id = draft.id
    {:ok, admin, _} = live(log_in(conn, staff), ~p"/admin")
    assert has_element?(admin, "#application-#{id}", "Rosa")
    assert has_element?(admin, "#application-#{id}", "Submit me")

    admin
    |> form("#request-#{id}", request: %{reason: "Private note about the loom"})
    |> render_submit()

    refute has_element?(admin, "#application-#{id}")

    {:ok, portal, _} = live(log_in(conn, borrower), ~p"/portal")
    assert has_element?(portal, "[data-application='changes_requested']")
    refute has_element?(portal, "main", "Private note")
    [note | _] = Kiva.Notifications.list_for_user(borrower.id)
    assert note.type == "application_changes"
    assert note.link == "/portal"
    assert note.body == nil and note.details == %{}
    assert note.read_at
    other = partner_user_fixture()
    {:ok, denied, _} = live(log_in(conn, other.user), ~p"/partner?draft=#{id}")
    refute has_element?(denied, "#loan-draft")
    refute has_element?(denied, "main", "Private note")

    assert {:error, _} =
             Commands.execute("save_loan_draft", other.user, %{
               "loan_draft_id" => id,
               "title" => "Wrong"
             })

    {:ok, requests, _} = live(log_in(conn, partner), ~p"/notifications")
    assert has_element?(requests, "#tasks a[href='/partner?draft=#{id}']")
    {:ok, view, _} = live(log_in(conn, partner), ~p"/partner")
    view |> element("#correct-#{id}") |> render_click()
    assert has_element?(view, "#partner-request", "Private note")
    assert has_element?(view, "#draft_title[value='Submit me']")
    view |> form("#loan-draft", draft: %{amount: "403", title: "New loom"}) |> render_submit()
    assert has_element?(view, "#draft-errors a[href='#draft_amount']")
    assert has_element?(view, "#draft_title[value='New loom']")
    assert Repo.reload!(draft).loan_amount_cents == 50_000
    view |> form("#loan-draft", draft: %{amount: "400", title: "New loom"}) |> render_submit()
    refute has_element?(view, "#loan-draft")
    assert has_element?(view, "#active-#{id}", "New loom")
    assert has_element?(view, "#active-#{id}", "Staff must approve")
    {:ok, history, _} = live(log_in(conn, partner), ~p"/notifications")
    refute has_element?(history, "#tasks li")
    assert has_element?(history, "#news", "Revision sent for review")
    refute has_element?(history, "a[href='/partner?draft=#{id}']")
    {:ok, admin, _} = live(log_in(conn, staff), ~p"/admin")
    admin |> element("#translations-#{id}") |> render_click()
    assert has_element?(admin, "#translation-reviews", "New loom")
    assert has_element?(admin, "#application-#{id} details", "Private note")
    {:ok, portal, _} = live(log_in(conn, borrower), ~p"/portal")
    assert has_element?(portal, "[data-application='submitted']")
    refute has_element?(portal, "main", "Private note")
  end

  test "staff can reject, correct, compare and approve a translation on the same application", %{
    conn: conn
  } do
    %{staff: staff, draft: draft} = submitted_loan_fixture()
    row = Repo.get_by!(Kiva.Lending.LoanLc, loan_id: draft.id, locale_code: "es")
    {:ok, view, _} = live(log_in(conn, staff), ~p"/admin")
    card = "#translation-loan-#{row.id}"
    assert has_element?(view, "#{card} [lang='en']", "Submit me")
    assert has_element?(view, "#{card} [lang='es']", row.title)
    view |> form("#reject-#{row.id}", request: %{reason: "Use telar"}) |> render_submit()
    assert has_element?(view, "#my-corrections[aria-pressed='true']")
    assert has_element?(view, "#{card}", "Use telar")
    refute has_element?(view, "#{card} button[phx-click='approve_tx']")
    view |> form("#revision-#{row.id}", revision: %{title: "Telar"}) |> render_submit()
    assert has_element?(view, "#{card} [lang='es']", "Telar")
    assert has_element?(view, "#{card} details", row.title)
    view |> element("#{card} button[phx-click='approve_tx']") |> render_click()
    refute has_element?(view, card)
    assert Repo.reload!(row).translation_status == "approved"
  end

  test "submit keeps the entered fields and lists only the absent ones", %{conn: conn} do
    %{user: user, borrower: rosa} = partner_user_fixture()
    {:ok, view, _} = live(log_in(conn, user), ~p"/partner")
    view |> element("button[phx-value-borrower-id='#{rosa.id}']") |> render_click()
    view |> form("#loan-draft", draft: %{amount: "250", title: "New loom"}) |> render_submit()

    for key <- ~w(term borrower_story loan_use) do
      assert has_element?(view, "#draft-errors a[href='#draft_#{key}']")
      assert has_element?(view, "#draft_#{key}[aria-invalid=true]")
    end

    refute has_element?(view, "#draft-errors a[href='#draft_title']")
    assert has_element?(view, "#risk-source", "Demo placeholder")

    view
    |> form("#loan-draft", draft: %{term: "8", borrower_story: "Rosa weaves", loan_use: "Thread"})
    |> render_submit()

    [draft] = LoanApplications.list_partner_drafts(user.managed_partner_id)
    assert draft.status == "submitted_to_staff"
    assert draft.loan_amount_cents == 25_000
    assert LoanApplications.source_lc(draft).title == "New loom"
    assert LoanApplications.placeholder?(LoanApplications.source_lc(draft).risk_summary_public)
  end
end
