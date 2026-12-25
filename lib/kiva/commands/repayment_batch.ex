defmodule Kiva.Commands.RepaymentBatch do
  @moduledoc """
  Bind confirmation to the partner and the exact receipts that passed preview.
  A receipt is a snapshot of one installment, never a request for the next one.
  """
  alias Kiva.Lending

  @salt "partner repayment preview"

  def check(%{"payments" => [_ | _] = payments}) do
    if Enum.all?(payments, &valid?/1) and unique?(payments, "loan_id") and
         unique?(payments, "installment_id"), do: :ok, else: {:error, :invalid_receipts}
  end

  def check(_), do: {:error, :invalid_receipts}

  defp valid?(%{
         "loan_id" => loan,
         "installment_id" => item,
         "amount_cents" => amount,
         "due_on" => date,
         "currency_code" => currency,
         "borrower_id" => _
       }) do
    is_integer(loan) and loan in 1..9_223_372_036_854_775_807 and
      is_integer(item) and item > 0 and is_integer(amount) and amount > 0 and
      is_binary(date) and is_binary(currency)
  end

  defp valid?(_), do: false

  defp unique?(payments, field),
    do: length(Enum.uniq_by(payments, & &1[field])) == length(payments)

  def preview(actor, %{params: %{"payments" => payments}} = preview) do
    current =
      Lending.current_payments(actor.managed_partner_id, Enum.map(payments, & &1["loan_id"]))

    {valid, stale} = Enum.split_with(payments, &(current[&1["loan_id"]] == &1))

    if valid == [] do
      {:error, :no_repayment_due}
    else
      token = Phoenix.Token.sign(KivaWeb.Endpoint, @salt, fingerprint(actor, valid))

      {:ok,
       Map.merge(preview, %{
         params: %{"payments" => valid},
         preview_token: token,
         failed: Enum.map(stale, & &1["installment_id"])
       })}
    end
  end

  def confirm(actor, params, opts) do
    expected = fingerprint(actor, params["payments"])

    with true <- opts[:confirmed] == true,
         token when is_binary(token) <- opts[:preview_token],
         {:ok, ^expected} <- Phoenix.Token.verify(KivaWeb.Endpoint, @salt, token, max_age: 900) do
      :ok
    else
      _ -> {:error, :preview_required}
    end
  end

  defp fingerprint(actor, payments) do
    :crypto.hash(
      :sha256,
      :erlang.term_to_binary({actor.id, actor.managed_partner_id, payments}, [:deterministic])
    )
  end
end
