defmodule Kiva.DailyRepaymentsTest do
  use Kiva.DataCase, async: true
  import Kiva.CollectionFixtures
  import Kiva.LendingFixtures
  alias Kiva.{Accounts, Audit, Commands, Lending, Notifications, Repo}
  alias Kiva.Lending.{Loan, RepaymentScheduleItem}

  @command "record_repayments_bulk"

  setup do
    base = partner_user_fixture()
    %{base: base, actor: base.user}
  end

  defp params(rows), do: %{"payments" => Enum.map(rows, & &1.receipt)}

  defp preview(actor, rows) do
    {:ok, preview} = Commands.preview(@command, actor, params(rows))
    preview
  end

  defp confirm(actor, preview),
    do:
      Commands.execute(@command, actor, preview.params,
        confirmed: true,
        preview_token: preview.preview_token
      )

  defp item(row), do: Repo.get!(RepaymentScheduleItem, row.item.id)

  test "only the next installment counts, once, by date and currency before pagination", %{
    base: base
  } do
    [late] = collection_loans(base, 1, days: -30, term: 3)
    today = collection_loans(base, 2, term: 2)
    collection_loans(base, 1, amount: 7500, currency: "EUR")
    [future] = collection_loans(base, 1, days: 30)
    collection_loans(loan_fixture(), 1)

    overview = Lending.partner_overview(base.partner.id)
    assert overview.repayments_due_count == 4
    assert overview.collections.today == %{count: 3, totals: %{"USD" => 5000, "EUR" => 7500}}
    assert overview.collections.overdue == %{count: 1, totals: %{"USD" => 2500}}
    assert overview.collections.future == %{count: 1, totals: %{"USD" => 2500}}

    page = fn period ->
      Lending.partner_repayments_due(base.partner.id, %{period: period, q: "Rosa"})
    end

    assert page.(:overdue).collections == overview.collections
    assert hd(page.(:overdue).rows).next_payment.id == late.item.id
    assert hd(page.(:future).rows).next_payment.id == future.item.id
    assert page.(:today).total == 3

    assert %{page: 1, pages: 1, total: 1} =
             Lending.partner_repayments_due(base.partner.id, %{
               period: :today,
               q: hd(today).loan.slug,
               page: 9
             })
  end

  test "search matches the resolved title and preserves the English fallback", %{base: base} do
    base.loan |> Ecto.Changeset.change(status: "repaying") |> Repo.update!()

    search = fn locale, term ->
      Lending.partner_repayments_due(base.partner.id, %{locale: locale, q: term})
    end

    assert [%{title: "Préstamo de tejido", fallback_used: false}] = search.("es", "tejido").rows
    assert search.("es", "weaving").total == 0
    assert [%{title: "Weaving loan", fallback_used: true}] = search.("nl", "weaving").rows
    assert search.("nl", base.borrower.public_id).total == 1
  end

  test "preview checks ownership, due dates and unique loans, then binds confirmation to the actor and exact terms",
       %{base: base, actor: actor} do
    [a, b] = collection_loans(base, 2, term: 2)
    [later] = collection_loans(base, 1, days: 1)
    other = partner_user_fixture().user
    assert {:error, _} = Commands.preview(@command, other, params([a]))
    assert {:error, _} = Commands.preview(@command, %{actor | role: "staff"}, params([a]))
    assert {:error, _} = Commands.preview(@command, actor, params([later]))
    assert {:error, _} = Commands.preview(@command, actor, params([a, a]))
    assert {:error, _} = Commands.preview(@command, actor, %{"payments" => []})
    assert {:error, _} = Commands.preview(@command, actor, %{"payments" => [nil]})

    assert {:error, _} =
             Commands.preview(
               @command,
               actor,
               params([%{a | receipt: Map.put(a.receipt, "installment_id", hd(a.rest).id)}])
             )

    p = preview(actor, [a, b, later])
    assert p.confirmation_required
    assert p.params == params([a, b])
    assert p.failed == [later.item.id]
    assert {:error, :preview_required} = Commands.execute(@command, actor, p.params)

    assert {:error, :preview_required} =
             Commands.execute(@command, actor, p.params, preview_token: p.preview_token)

    assert {:error, :preview_required} = confirm(actor, %{p | params: params([b])})
    assert {:error, :preview_required} = confirm(actor, %{p | preview_token: "invalid"})

    assert {:error, :preview_required} =
             confirm(Accounts.set_managed_partner(other, base.partner.id), p)

    Accounts.set_managed_partner(actor, other.managed_partner_id)
    assert {:error, _} = confirm(actor, p)

    assert {:error, {:ineligible, _, :wrong_partner}} =
             Commands.execute("record_repayment", actor, a.receipt)

    assert item(a) == a.item and item(b) == b.item and item(later) == later.item
    assert Audit.list_events(event_type: "command.#{@command}") == []
  end

  test "a stale row cannot consume a second late installment, and a changed amount stays unpaid",
       %{base: base, actor: actor} do
    [a, b, c, d] = collection_loans(base, 4, days: -40, term: 2)
    rosa = KivaWeb.ConnCase.user_fixture(%{role: "borrower"})
    base.borrower |> Ecto.Changeset.change(user_id: rosa.id) |> Repo.update!()
    p = preview(actor, [a, b, c, d])

    {:ok, _} = Commands.execute("record_repayment", actor, a.receipt)
    changed = b.item |> Ecto.Changeset.change(amount_cents: 1200) |> Repo.update!()

    reassigned =
      Repo.get!(Loan, d.loan.id)
      |> Ecto.Changeset.change(partner_id: loan_fixture().partner.id)
      |> Repo.update!()

    assert {:ok, result} = confirm(actor, p)
    assert result.recorded == [c.item.id]
    assert result.failed == [a.item.id, b.item.id, d.item.id]
    assert item(b) == changed
    assert item(d) == d.item
    assert Repo.get!(Loan, d.loan.id) == reassigned
    assert item(c).paid_on == Date.utc_today()

    for row <- [a, b, c, d],
        next <- row.rest,
        do: assert(Repo.get!(RepaymentScheduleItem, next.id) == next)

    before =
      {Repo.all(Loan), Repo.all(RepaymentScheduleItem), Notifications.list_for_user(rosa.id),
       Audit.list_events()}

    assert length(Notifications.list_for_user(rosa.id)) == 2
    assert length(Audit.list_events(event_type: "command.#{@command}")) == 1
    assert {:error, :no_repayment_due} = confirm(actor, p)

    assert before ==
             {Repo.all(Loan), Repo.all(RepaymentScheduleItem),
              Notifications.list_for_user(rosa.id), Audit.list_events()}
  end

  @tag timeout: 120_000
  test "1,992 receipts can pass one preview and confirmation", %{base: base, actor: actor} do
    rows = collection_loans(base, 1992)

    assert %{total: 1992, pages: 80, rows: last} =
             Lending.partner_repayments_due(base.partner.id, %{period: :today, page: 80})

    assert length(last) == 17
    p = preview(actor, rows)
    assert length(p.params["payments"]) == 1992
    assert {:ok, %{failed: [], recorded: ids}} = confirm(actor, p)
    assert ids == Enum.map(rows, & &1.item.id)
    assert Lending.partner_overview(base.partner.id).collections.today.count == 0

    assert Repo.aggregate(from(i in RepaymentScheduleItem, where: i.status == "paid"), :count) ==
             1992
  end
end
