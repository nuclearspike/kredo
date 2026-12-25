defmodule Kiva.Notifications do
  @moduledoc """
  Loan changes belong to their recipients. Persist the event facts once, then
  resolve the loan and render the message in the viewer's current locale.
  """
  import Ecto.Query, warn: false
  alias Kiva.Repo
  alias Kiva.Notifications.Notification

  @page_size 30
  @events ~w(loan_funded disbursal repayment)

  def create(user_id, type, title, body, link \\ nil) do
    insert(user_id, type, title, body, link, nil, %{})
  end

  def partner_request(loan, owner) do
    insert(
      owner.id,
      "changes_requested",
      "Changes requested on your loan",
      loan.changes_requested_reason,
      "/partner?draft=#{loan.id}",
      loan.id,
      %{review_round: loan.review_round}
    )
  end

  @doc "Borrowers get only the application state. Staff notes stay with the assignee."
  def application_update(loan, type) do
    user =
      loan.borrower_id &&
        Repo.one(
          from b in Kiva.Borrowers.Borrower, where: b.id == ^loan.borrower_id, select: b.user_id
        )

    if user do
      insert(user, type, "Loan application", nil, "/portal", loan.id, %{})
    end
  end

  defp insert(user_id, type, title, body, link, loan_id, details) do
    %Notification{}
    |> Notification.changeset(%{
      user_id: user_id,
      type: type,
      title: title,
      body: body,
      link: link,
      loan_id: loan_id,
      details: details
    })
    |> Repo.insert!()
  end

  defp for_user(user_id) do
    from n in Notification, where: n.user_id == ^user_id, order_by: [desc: n.id]
  end

  def list_for_user(user_id, limit \\ @page_size) do
    for_user(user_id) |> limit(^limit) |> Repo.all()
  end

  def page(user_id, before_id \\ nil) do
    query = for_user(user_id)
    query = if before_id, do: where(query, [n], n.id < ^before_id), else: query
    {notes, more} = query |> limit(^(@page_size + 1)) |> Repo.all() |> Enum.split(@page_size)

    %{
      notes:
        notes
        |> Repo.preload(loan: [:translations, borrower: :translations])
        |> Enum.map(&current_task/1),
      before_id: if(more != [], do: List.last(notes).id)
    }
  end

  # Keep the historical message without offering a link to a closed or newer request.
  defp current_task(%{type: "changes_requested", loan: %{} = loan} = note) do
    if loan.status == "changes_requested" and loan.submitted_by_id == note.user_id and
         note.details["review_round"] == loan.review_round do
      note
    else
      %{note | type: "changes_addressed", link: nil}
    end
  end

  defp current_task(note), do: note

  def latest_for_lender(user_id) do
    for_user(user_id)
    |> where([n], n.type in ^@events or n.type in ["loan_outcome", "borrower_update"])
    |> limit(1)
    |> Repo.one()
    |> Repo.preload(loan: [:translations, borrower: :translations])
  end

  def latest_for_borrower(user_id, loan_id) do
    for_user(user_id)
    |> where(
      [n],
      n.loan_id == ^loan_id and
        n.type in ^(@events ++ ~w(application_changes application_submitted loan_approved))
    )
    |> limit(1)
    |> Repo.one()
  end

  def unread_count(user_id) do
    Repo.aggregate(
      from(n in Notification, where: n.user_id == ^user_id and is_nil(n.read_at)),
      :count
    )
  end

  def mark_read(user_id, ids) do
    Repo.update_all(
      from(n in Notification,
        where: n.user_id == ^user_id and n.id in ^ids and is_nil(n.read_at)
      ),
      set: [read_at: DateTime.utc_now(:second)]
    )
  end

  defp contributions(loan_id) do
    Repo.all(
      from l in Kiva.Portfolio.Lend,
        where: l.loan_id == ^loan_id and not is_nil(l.user_id),
        select: {l.user_id, l.amount_cents}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  def notify_loan_lenders(loan_id, type, title, body, link \\ nil) do
    lenders = contributions(loan_id)
    Enum.each(lenders, fn {id, _} -> insert(id, type, title, body, link, loan_id, %{}) end)
    map_size(lenders)
  end

  @doc "One event per recipient. Only lenders receive their own change in cumulative repayments."
  def loan_changed(loan, type, details \\ %{}, paid_before \\ 0) when type in @events do
    title =
      case type do
        "loan_funded" -> "Fully funded! 🎉"
        "disbursal" -> "Disbursed"
        "repayment" -> "Repayment received"
      end

    borrower_id =
      loan.borrower_id &&
        Repo.one(
          from b in Kiva.Borrowers.Borrower, where: b.id == ^loan.borrower_id, select: b.user_id
        )

    if borrower_id do
      insert(borrower_id, type, title, nil, "/portal", loan.id, details)
    end

    for {user_id, amounts} <- contributions(loan.id) do
      facts =
        if type == "repayment" and loan.funded_amount_cents > 0 do
          # Difference of cumulative shares keeps the last cent consistent with the portfolio.
          share =
            Enum.sum(
              for amount <- amounts do
                Kiva.Portfolio.returned_cents(
                  paid_before + details.amount_cents,
                  amount,
                  loan.funded_amount_cents
                ) -
                  Kiva.Portfolio.returned_cents(paid_before, amount, loan.funded_amount_cents)
              end
            )

          Map.put(details, :share_cents, share)
        else
          details
        end

      insert(user_id, type, title, nil, "/loans/#{loan.slug}", loan.id, facts)
    end
  end

  @doc """
  Notify the partner that manages a loan (the user(s) whose `managed_partner_id`
  matches the loan's partner) — used when staff act on a submitted loan.
  """
  def notify_partner(%{partner_id: nil}, _type, _title, _body, _link), do: 0

  def notify_partner(%{partner_id: partner_id}, type, title, body, link) do
    user_ids =
      Repo.all(from u in "users", where: u.managed_partner_id == ^partner_id, select: u.id)

    Enum.each(user_ids, &create(&1, type, title, body, link))
    length(user_ids)
  end
end
