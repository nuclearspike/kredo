defmodule Kiva.ContributionTest do
  use Kiva.DataCase, async: true

  import Kiva.LendingFixtures
  alias Kiva.{Accounts, AI, Audit, Basket, Commands, Lending, Notifications, Portfolio, Teams}
  alias Kiva.Lending.Loan
  alias Kiva.Portfolio.Lend

  defp lender do
    {:ok, user} =
      Accounts.register_user(%{
        email: "last-#{System.unique_integer([:positive])}@kredo.test",
        password: "password",
        role: "lender"
      })

    user
  end

  defp conversation(user) do
    conv = AI.start_conversation(%{user_id: user.id, actor_role: user.role})
    %{conversation_id: conv.id, actor: user, role: user.role, locale: "en", page: "/loans"}
  end

  setup do
    loan =
      loan_fixture(%{loan_amount_cents: 10_000, funded_amount_cents: 0}, schedule: false).loan

    %{loan: loan, first: lender(), second: lender()}
  end

  test "no surface accepts $100 for a $25 gap or guesses at a malformed amount", %{
    loan: loan,
    first: first,
    second: second
  } do
    Portfolio.lend(first, loan.id, 7500)
    before = Repo.get!(Loan, loan.id)
    events = Audit.list_for_target("loan", loan.id)

    for key <- ~w(complete_demo_lend add_loan_to_basket),
        bad <- [10_000, "2500.5", "2500junk", nil, ""] do
      params = %{"loan_id" => loan.id, "amount_cents" => bad}
      assert {:error, _} = Commands.preview(key, second, params)
      assert {:error, _} = Commands.execute(key, second, params)
    end

    assert_raise ArgumentError, fn -> Portfolio.lend(second, loan.id, 10_000) end
    assert Repo.get!(Loan, loan.id) == before
    assert Audit.list_for_target("loan", loan.id) == events
    assert Portfolio.list_user_lendings(second.id) == []
    assert Basket.count(second.id) == 0
    assert Notifications.list_for_user(first.id) == []
  end

  test "the last $25 agrees across the receipt, loan, team, lenders, notices and both audits", %{
    loan: loan,
    first: first,
    second: second
  } do
    team =
      Teams.create_team(second, %{
        "name" => "Last share",
        "source_locale_code" => "en",
        "visibility" => "public"
      })

    Portfolio.lend(first, loan.id, 2500)
    Portfolio.lend(first, loan.id, 5000)
    before = Repo.get!(Loan, loan.id)
    params = %{"loan_id" => loan.id, "amount_cents" => 2500, "team_id" => team.id}

    assert {:ok, %{amount_cents: 2500, before_percent: 75, after_percent: 100, lend_id: id}} =
             Commands.execute("complete_demo_lend", second, params)

    assert {:error, _} = Commands.execute("complete_demo_lend", first, params)
    after_loan = Repo.get!(Loan, loan.id)

    assert after_loan == %{
             before
             | status: "funded",
               funded_amount_cents: 10_000,
               updated_at: after_loan.updated_at
           }

    assert Repo.aggregate(from(l in Lend, where: l.loan_id == ^loan.id), :sum, :amount_cents) ==
             10_000

    assert [%{id: ^id, amount_cents: 2500, lending_team_id: team_id}] =
             Portfolio.list_user_lendings(second.id)

    assert team_id == team.id
    assert Repo.get!(Teams.Team, team.id).total_lent_cents == 2500

    for lender <- [first, second] do
      assert [%{type: "loan_funded", link: link}] = Notifications.list_for_user(lender.id)
      assert link == "/loans/#{loan.slug}"
    end

    events =
      Audit.list_for_target("loan", loan.id) |> Enum.filter(&(&1.actor_user_id == second.id))

    assert Enum.sort(Enum.map(events, & &1.event_type)) == [
             "command.complete_demo_lend",
             "loan.lent"
           ]

    assert Enum.any?(events, &(&1.metadata["amount_cents"] == 2500))
  end

  test "an open loan cannot round to fully funded", %{loan: loan} do
    assert Lending.funded_percent(%{
             loan
             | loan_amount_cents: 500_000,
               funded_amount_cents: 497_500
           }) == 99
  end

  test "a stale basket keeps the original request, credits only valid items and ignores replays",
       %{loan: loan, first: first, second: second} do
    other = loan_fixture().loan
    Basket.add(second.id, loan.id, 10_000)
    Basket.add(second.id, other.id, 2500)
    snapshot = Basket.raw_items(second.id)
    Portfolio.lend(first, loan.id, 7500)

    assert %{
             lent: [%{amount_cents: 2500}],
             skipped: [%{amount_cents: 10_000, reason: {:amount_exceeds_remaining, 2500}}]
           } = Basket.checkout(second, snapshot)

    assert Basket.raw_items(second.id) == Enum.filter(snapshot, &(&1.loan_id == loan.id))
    assert %{lent: []} = Basket.checkout(second, snapshot)
    assert [%{amount_cents: 2500}] = Portfolio.list_user_lendings(second.id)
    assert Repo.get!(Loan, loan.id).funded_amount_cents == 7500
  end

  test "one actor, conversation and action per preview, with stable receipts on retry", %{
    first: first,
    second: second
  } do
    ctx = conversation(first)
    another = conversation(first)
    ask = fn -> AI.Assistant.respond(ctx, "Lend $25 to Rosa").action.preview_id end
    id = ask.()
    assert {:error, _} = AI.confirm_preview(ctx.conversation_id, second, id)
    assert {:error, _} = AI.confirm_preview(another.conversation_id, first, id)
    assert {:error, _} = AI.cancel_preview(ctx.conversation_id, second, id)
    assert {:error, _} = AI.confirm_preview(ctx.conversation_id, first, -1)
    assert Portfolio.list_user_lendings(first.id) == []

    assert {:ok, %{"amount_cents" => 2500} = receipt} =
             AI.confirm_preview(ctx.conversation_id, first, id)

    original = AI.get_action_preview!(id)
    assert original.executed_at && original.confirmed_at
    assert {:ok, ^receipt} = AI.confirm_preview(ctx.conversation_id, first, id)
    assert {:error, _} = AI.cancel_preview(ctx.conversation_id, first, id)
    assert original == AI.get_action_preview!(id)
    assert length(Portfolio.list_user_lendings(first.id)) == 1
    cancelled = ask.()
    assert :ok = AI.cancel_preview(ctx.conversation_id, first, cancelled)
    assert {:error, _} = AI.confirm_preview(ctx.conversation_id, first, cancelled)
    assert {:ok, next} = AI.confirm_preview(ctx.conversation_id, first, ask.())
    refute next["lend_id"] == receipt["lend_id"]
    assert Portfolio.portfolio_summary(first.id).total_cents == 5000
    assert {:ok, ^receipt} = AI.confirm_preview(ctx.conversation_id, first, id)
  end

  test "a rejected chat offer stays closed, even after another matching loan appears", %{
    loan: loan,
    first: first,
    second: second
  } do
    ctx = %{conversation(first) | page: "/loans/#{loan.slug}"}
    other = Repo.reload!(loan_fixture().loan)
    ask = fn amount -> AI.Assistant.respond(ctx, "Lend $#{amount} to Rosa") end
    assert is_nil(ask.("25.98").action)
    proposal = ask.(100)
    assert proposal.slug == loan.slug
    Portfolio.lend(second, loan.id, 7500)
    id = proposal.action.preview_id

    assert {:error, {:ineligible, _, {:amount_exceeds_remaining, 2500}}} =
             AI.confirm_preview(ctx.conversation_id, first, id)

    assert {:error, :preview_unavailable} = AI.confirm_preview(ctx.conversation_id, first, id)
    assert Portfolio.list_user_lendings(first.id) == []

    assert {:ok, %{"amount_cents" => 2500}} =
             AI.confirm_preview(ctx.conversation_id, first, ask.(25).action.preview_id)

    assert is_nil(ask.(25).action)
    assert Repo.get!(Loan, other.id) == other
    assert Repo.get!(Loan, other.id).funded_amount_cents == other.funded_amount_cents
  end

  test "another tab cannot replace a reviewed item or add a loan to an earlier checkout", %{
    loan: loan,
    first: first
  } do
    other = loan_fixture().loan
    Basket.add(first.id, loan.id, 2500)
    reviewed = Basket.raw_items(first.id)
    Basket.add(first.id, loan.id, 5000)
    Basket.add(first.id, other.id, 2500)
    assert %{lent: [], skipped: [%{reason: :basket_changed}]} = Basket.checkout(first, reviewed)
    Basket.remove(first.id, loan.id)
    Basket.add(first.id, loan.id, 2500)
    assert %{lent: [], skipped: [%{reason: :basket_changed}]} = Basket.checkout(first, reviewed)
    assert Basket.count(first.id) == 2
    assert Portfolio.list_user_lendings(first.id) == []
  end
end
