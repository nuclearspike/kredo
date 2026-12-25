defmodule KivaWeb.LoanReturn do
  @moduledoc """
  A choice belongs to one sign-in link, not to the whole browser session.
  Build local routes from public loan slugs and browse fields only. An amount
  is a suggestion for the form, never a command or a confirmation.
  """
  use KivaWeb, :verified_routes

  @statuses ~w(fundraising repaying completed delinquent defaulted all)
  @amounts [2500, 5000, 7500, 10000, 15000, 25000, 50000]
  @amount_strings Enum.map(@amounts, &Integer.to_string/1)

  def amounts, do: @amounts

  def status(status) when status in @statuses, do: status
  def status(_), do: "fundraising"

  def filters(params) do
    filters = %{status: status(params["status"])}

    filters =
      case params["q"] do
        q when is_binary(q) and q != "" and byte_size(q) <= 1024 ->
          if String.valid?(q) and not String.contains?(q, <<0>>),
            do: Map.put(filters, :q, q),
            else: filters

        _ ->
          filters
      end

    Map.put(filters, :sector_id, sector_id(params["sector_id"]))
  end

  def sector_id(sector) when is_binary(sector) and byte_size(sector) <= 18 do
    case Integer.parse(sector) do
      {id, ""} when id > 0 -> id
      _ -> nil
    end
  end

  def sector_id(_), do: nil

  def options(params), do: options(filters(params), params["amount_cents"])

  def options(filters, amount) do
    query =
      Map.reject(filters, fn {key, value} ->
        is_nil(value) or (key == :status and value == "fundraising")
      end)

    if amount in @amount_strings and amount != "2500",
      do: Map.put(query, :amount_cents, amount),
      else: query
  end

  def slug(%{"loan" => slug}) when is_binary(slug) and byte_size(slug) in 1..255 do
    if String.valid?(slug) and not String.contains?(slug, ["/", "\\", <<0>>]) and
         slug not in [".", ".."],
       do: slug
  end

  def slug(_), do: nil

  def login_path(nil, _opts), do: ~p"/login"
  def login_path(slug, opts), do: ~p"/login?#{Map.put(opts, :loan, slug)}"

  def loan_path(slug, opts), do: ~p"/loans/#{slug}?#{opts}"
  def results_path(opts), do: ~p"/loans?#{Map.delete(opts, :amount_cents)}"
end
