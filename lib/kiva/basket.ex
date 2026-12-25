defmodule Kiva.Basket do
  @moduledoc """
  A lender's lending basket — assemble lendings across loans, then check out.
  One entry per (user, loan); adding the same loan updates the amount.
  """
  import Ecto.Query, warn: false
  alias Kiva.Repo
  alias Kiva.Localization.Resolver
  alias Kiva.Basket.Item

  def add(user_id, loan_id, amount_cents) do
    %Item{}
    |> Item.changeset(%{user_id: user_id, loan_id: loan_id, amount_cents: amount_cents})
    |> Repo.insert!(
      on_conflict: {:replace, [:amount_cents, :updated_at]},
      conflict_target: [:user_id, :loan_id]
    )
  end

  def remove(user_id, loan_id) do
    Repo.delete_all(from b in Item, where: b.user_id == ^user_id and b.loan_id == ^loan_id)
  end

  def clear(user_id), do: Repo.delete_all(from b in Item, where: b.user_id == ^user_id)

  def count(user_id), do: Repo.aggregate(from(b in Item, where: b.user_id == ^user_id), :count)

  def total_cents(user_id) do
    Repo.aggregate(from(b in Item, where: b.user_id == ^user_id), :sum, :amount_cents) || 0
  end

  @doc "Raw basket items (used by checkout)."
  def raw_items(user_id), do: Repo.all(from b in Item, where: b.user_id == ^user_id)

  @doc "Only authorize rows and amounts the lender reviewed. Keep failed items intact."
  def checkout(%Kiva.Accounts.User{} = user), do: checkout(user, raw_items(user.id))

  def checkout(%Kiva.Accounts.User{} = user, snapshot) do
    results =
      Enum.map(snapshot, fn item ->
        result =
          with_item(user, item, fn saved ->
            with {:ok, receipt} <-
                   Kiva.Commands.execute("complete_demo_lend", user, %{
                     "loan_id" => saved.loan_id,
                     "amount_cents" => saved.amount_cents
                   }) do
              Repo.delete!(saved)
              {:ok, Map.put(receipt, :loan_id, saved.loan_id)}
            end
          end)

        case result do
          {:ok, receipt} -> {:lent, receipt}
          {:error, {:ineligible, _, reason}} -> {:skipped, Map.put(item, :reason, reason)}
          {:error, reason} -> {:skipped, Map.put(item, :reason, reason)}
        end
      end)

    %{
      lent: for({:lent, receipt} <- results, do: receipt),
      skipped: for({:skipped, item} <- results, do: item)
    }
  end

  # Take locks in the same order as a basket upsert. A deleted and re-added
  # item has a new id, even when its loan and amount are identical.
  def with_item(user, item, fun) do
    Kiva.Lending.with_locked_loan(item.loan_id, fn _ ->
      saved =
        Repo.one(
          from b in Item,
            where:
              b.id == ^item.id and b.user_id == ^user.id and b.loan_id == ^item.loan_id and
                b.amount_cents == ^item.amount_cents,
            lock: "FOR UPDATE"
        )

      if saved, do: fun.(saved), else: {:error, :basket_changed}
    end)
  end

  @doc "Localized basket items for display."
  def items(user_id, locale) do
    Repo.all(
      from b in Item,
        where: b.user_id == ^user_id,
        order_by: [desc: b.inserted_at],
        preload: [loan: [:translations, borrower: :translations]]
    )
    |> Enum.map(fn b ->
      loan = b.loan

      title =
        case Resolver.resolve_public(loan.translations, locale).row do
          nil -> loan.slug
          row -> row.title
        end

      borrower =
        loan.borrower &&
          case Resolver.resolve_public(loan.borrower.translations, locale).row do
            nil -> loan.borrower.public_id
            row -> row.display_name
          end

      problem =
        case Kiva.Lending.Loan.check_amount(loan, b.amount_cents) do
          :ok -> nil
          {:error, reason} -> reason
        end

      %{
        id: b.id,
        problem: problem,
        remaining_cents: Kiva.Lending.Loan.remaining_cents(loan),
        loan_id: loan.id,
        slug: loan.slug,
        title: title,
        borrower: borrower,
        amount_cents: b.amount_cents
      }
    end)
  end
end
