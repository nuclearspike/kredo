defmodule KivaWeb.PortalLive do
  @moduledoc "Borrower native-language portal: loans, funding, repayment, encouragement."
  use KivaWeb, :live_view

  alias Kiva.{Borrowers, Lending, Messaging}

  def mount(_params, _session, socket) do
    borrower = Borrowers.get_by_user(socket.assigns.current_user.id)

    loans =
      if borrower,
        do: Lending.list_loans_for_borrower(borrower.id, socket.assigns.locale),
        else: []

    current = List.first(loans)

    latest =
      current &&
        Kiva.Notifications.latest_for_borrower(socket.assigns.current_user.id, current.loan.id)

    if connected?(socket) && latest && is_nil(latest.read_at) do
      Kiva.Commands.execute("read_notifications", socket.assigns.current_user, %{
        "ids" => [latest.id]
      })
    end

    messages =
      if borrower, do: Messaging.list_for_borrower(borrower.id, socket.assigns.locale), else: []

    {:ok,
     socket
     |> assign(
       page_title: gettext("My portal"),
       borrower: borrower,
       current: current,
       latest: latest,
       older_count: max(length(loans) - 1, 0),
       messages: messages
     )
     |> stream(:older_loans, Enum.drop(loans, 1), dom_id: &"older-loan-#{&1.loan.id}")}
  end

  defp portal_loan(assigns) do
    ~H"""
    <article id={@id} class="card bg-base-100 border border-base-200 mt-4">
      <div class="card-body gap-3 p-5 sm:p-6">
        <div class="flex items-center gap-2 flex-wrap">
          <h2 class="wrap-anywhere font-display font-semibold text-xl text-secondary">
            {if @item.loan.status in ["changes_requested", "submitted_to_staff", "staff_review"],
              do: gettext("Loan application"),
              else: @item.title}
          </h2>
          <span class={["badge border-0", loan_status_color(@item.loan.status)]}>
            {loan_status_label(@item.loan.status)}
          </span>
          <span
            :if={
              @item.fallback_used and
                @item.loan.status not in ["changes_requested", "submitted_to_staff", "staff_review"]
            }
            class="badge badge-warning badge-sm"
          >
            {String.upcase(@item.resolved_locale || "en")}
          </span>
        </div>
        <p :if={@item.loan.status == "changes_requested"} data-application="changes_requested">
          {gettext("Your partner will correct the application. You do not need to do anything.")}
        </p>
        <p
          :if={@item.loan.status in ["submitted_to_staff", "staff_review"]}
          data-application="submitted"
        >
          {gettext("Staff will check your application and its translations. No payment is due.")}
        </p>
        <.loan_facts
          :if={@item.loan.status not in ["changes_requested", "submitted_to_staff", "staff_review"]}
          item={@item}
          locale={@locale}
        />
        <.funding_bar :if={Lending.Loan.fundraising?(@item.loan)} item={@item} locale={@locale} />
        <.repayment_progress item={@item} locale={@locale} />
        <p :if={@latest} id="portal-update" class="border-t border-base-200 pt-3 text-sm">
          <span class="font-medium">
            {gettext("Latest change")} · {fmt_date(@latest.inserted_at, @locale)}
          </span>
          <span class="block">
            <%= case @latest.type do %>
              <% "repayment" -> %>
                <.payment_change note={@latest} locale={@locale} currency={@item.loan.currency_code} />
              <% "disbursal" -> %>
                {disbursal_label("direct_disbursed")}
              <% type when type in ["loan_funded","application_changes","application_submitted","loan_approved"] -> %>
                {notif_title(@latest)}
            <% end %>
          </span>
        </p>
      </div>
    </article>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      locale={@locale}
      live_chat={true}
      page="portal"
    >
      <h1 class="font-display text-3xl sm:text-4xl font-semibold text-secondary">
        {gettext("My portal")}
      </h1>

      <div :if={is_nil(@borrower)} class="alert alert-info mt-4">
        {gettext("Your account is not linked to a borrower profile yet.")}
      </div>

      <.portal_loan
        :if={@current}
        id="current-loan"
        item={@current}
        latest={@latest}
        locale={@locale}
      />

      <details :if={@older_count > 0} id="older-loans" class="mt-4">
        <summary class="cursor-pointer py-3 font-semibold text-primary hover:underline">
          {gettext("Older loans (%{count})", count: @older_count)}
        </summary>
        <div id="loan-history" phx-update="stream">
          <.portal_loan
            :for={{id, item} <- @streams.older_loans}
            id={id}
            item={item}
            latest={nil}
            locale={@locale}
          />
        </div>
      </details>

      <div :if={@borrower} class="mt-8">
        <h2 class="text-xl font-semibold">{gettext("Messages of encouragement")}</h2>
        <p :if={@messages == []} class="text-base-content/50">{gettext("No messages yet.")}</p>
        <div class="space-y-2 mt-2">
          <div :for={m <- @messages} class="card bg-base-100 border border-base-200">
            <div class="card-body p-3">
              <p class="whitespace-pre-line">“{m.body}”</p>
              <span
                :if={m.status in ["machine", "needs_review"]}
                class="badge badge-info badge-xs w-fit"
              >
                {gettext("machine · review pending")}
              </span>
            </div>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
