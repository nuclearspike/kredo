defmodule KivaWeb.Contribution do
  @moduledoc "Lender language shared by the loan, drawer, basket and assistant."
  use Gettext, backend: KivaWeb.Gettext
  import KivaWeb.ViewHelpers, only: [money: 3]

  def remaining(cents, locale), do: gettext("%{amount} left", amount: money(cents, "USD", locale))

  def problem({:ineligible, _, reason}, locale), do: problem(reason, locale)

  def problem({:amount_exceeds_remaining, cents}, locale),
    do:
      gettext("Only %{amount} is left. Choose a new amount.", amount: money(cents, "USD", locale))

  def problem(:amount_not_in_25_dollar_units, _),
    do: gettext("Choose a positive amount in $25 increments.")

  def problem(reason, _) when reason in [:loan_not_fundraising, :loan_not_found],
    do: gettext("This loan no longer accepts contributions.")

  def problem(:basket_changed, _),
    do: gettext("Your basket changed. Review it before you confirm.")

  def problem({:forbidden, _, _}, _), do: gettext("Please sign in as a lender.")
  def problem(_, _), do: gettext("Review this loan and try again.")

  def thanks(name, amount, locale) do
    gettext("Thank you for lending %{amount} to %{name}!",
      amount: money(amount, "USD", locale),
      name: name
    )
  end

  def progress(before, after_pct, remaining_cents, locale) do
    if before == after_pct do
      remaining(remaining_cents, locale)
    else
      gettext("You moved this loan from %{before}% to %{after}% funded.",
        before: before,
        after: after_pct
      )
    end
  end
end
