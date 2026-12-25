defmodule KivaWeb.Partner.RepaymentsLive do
  @moduledoc "Reconcile actual receipts against the partner's next installments."
  use KivaWeb, :live_view

  alias Kiva.{Commands, Lending}
  import KivaWeb.CollectionComponents

  @batch "record_repayments_bulk"

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: gettext("Repayments due"),
       partner_id: socket.assigns.current_user.managed_partner_id,
       selected: %{},
       failed: MapSet.new(),
       preview: nil,
       notice: nil
     )
     |> stream_configure(:payments, dom_id: &"due-loan-#{&1.loan.id}")
     |> stream_configure(:issues, dom_id: &"failed-#{&1.next_payment.id}")}
  end

  def handle_params(params, _uri, socket) do
    period =
      case params["period"] do
        "today" -> :today
        "overdue" -> :overdue
        "future" -> :future
        _ -> :auto
      end

    {:noreply,
     socket
     |> assign(
       preview: nil,
       period: period,
       notice: nil,
       q: if(is_binary(params["q"]), do: params["q"], else: ""),
       page: number(params["page"]) || 1
     )
     |> load()}
  end

  # A new query never changes a preview or its confirmation.
  def handle_event("search", %{"q" => q}, %{assigns: %{preview: nil}} = socket) do
    {:noreply,
     push_patch(socket, to: collection_path(socket.assigns.period, q, 1), replace: true)}
  end

  def handle_event("cancel", _, socket) do
    {:noreply, socket |> assign(notice: nil, preview: nil) |> load()}
  end

  def handle_event(
        "confirm",
        %{"revision" => revision},
        %{assigns: %{preview: %{revision: revision} = preview}} = socket
      ) do
    socket = assign(socket, notice: nil)

    case Commands.execute(@batch, socket.assigns.current_user, preview.params,
           confirmed: true,
           preview_token: preview.preview_token
         ) do
      {:ok, result} ->
        socket =
          notice(
            socket,
            :ok,
            gettext("Payments recorded · %{count}", count: length(result.recorded))
          )

        {:noreply, finish(socket, result.recorded)}

      {:error, :no_repayment_due} ->
        {:noreply, finish(rejected(socket), [])}

      {:error, _} ->
        {:noreply, review_again(socket)}
    end
  end

  def handle_event("review_page", %{"page" => page}, %{assigns: %{preview: p}} = socket)
      when not is_nil(p) do
    {:noreply, review(socket, number(page) || 1)}
  end

  # Ignore duplicate confirmation events and edits from a superseded page.
  def handle_event(_, _, %{assigns: %{preview: p}} = socket) when not is_nil(p),
    do: {:noreply, socket}

  def handle_event(_, _, %{assigns: %{partner_id: nil}} = socket), do: {:noreply, socket}

  def handle_event("preview", _, socket) do
    socket = assign(socket, notice: nil)
    payments = socket.assigns.selected |> ordered() |> Enum.map(&terms/1)

    case Commands.preview(@batch, socket.assigns.current_user, %{"payments" => payments}) do
      {:ok, preview} ->
        preview = Map.put(preview, :revision, to_string(System.unique_integer([:positive])))

        {:noreply,
         socket |> assign(preview: preview, failed: MapSet.new(preview.failed)) |> review(1)}

      {:error, :no_repayment_due} ->
        {:noreply, finish(rejected(socket), [])}

      {:error, _} ->
        {:noreply, review_again(socket)}
    end
  end

  def handle_event("clear", _, socket) do
    {:noreply, socket |> assign(notice: nil, selected: %{}, failed: MapSet.new()) |> show_page()}
  end

  def handle_event("remove", %{"item" => id}, socket) do
    id = number(id)

    {:noreply,
     socket
     |> assign(
       notice: nil,
       selected: Map.delete(socket.assigns.selected, id),
       failed: MapSet.delete(socket.assigns.failed, id)
     )
     |> show_page()}
  end

  def handle_event("add", %{"item" => id}, socket) do
    case socket.assigns.visible[number(id)] do
      nil -> {:noreply, rejected(socket)}
      row -> {:noreply, add_receipts(socket, [row])}
    end
  end

  def handle_event("add_page", %{"items" => items}, %{assigns: %{page_items: items}} = socket) do
    {:noreply, add_receipts(socket, Map.values(socket.assigns.visible))}
  end

  def handle_event("record_repayment", %{"installment_id" => id}, socket) do
    socket = assign(socket, notice: nil)

    result =
      with true <- map_size(socket.assigns.selected) == 0,
           %{loan: loan, next_payment: item} = row <- socket.assigns.visible[number(id)] do
        Commands.execute("record_repayment", socket.assigns.current_user, %{
          "loan_id" => loan.id,
          "installment_id" => item.id,
          "expected" => terms(row)
        })
      else
        _ -> {:error, :installment_changed}
      end

    socket =
      case result do
        {:ok, _} -> notice(socket, :ok, gettext("Payment recorded."))
        {:error, _} -> rejected(socket)
      end

    {:noreply, load(socket)}
  end

  def handle_event(_, _, socket), do: {:noreply, socket}

  defp collection_path(period, q, page),
    do: ~p"/partner/repayments?#{%{period: period, q: q, page: page}}"

  defp number(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} when n > 0 -> n
      _ -> nil
    end
  end

  defp number(_), do: nil

  defp terms(row), do: Lending.payment_terms(row.loan, row.next_payment)

  defp ordered(rows),
    do:
      Enum.sort_by(
        Map.values(rows),
        &{Date.to_gregorian_days(&1.next_payment.due_on), &1.loan.id}
      )

  defp notice(socket, kind, message), do: assign(socket, notice: %{kind: kind, message: message})

  defp rejected(socket),
    do: notice(socket, :error, gettext("No payment recorded. Check the current schedule."))

  defp review_again(socket) do
    socket
    |> assign(preview: nil)
    |> notice(:error, gettext("Review the selected payments again."))
    |> load()
  end

  # Retain the original terms of every unsuccessful receipt, even if another tab
  # has advanced that loan and it no longer occurs anywhere in this list.
  defp finish(socket, recorded) do
    remaining = Map.drop(socket.assigns.selected, recorded)

    socket
    |> assign(preview: nil, selected: remaining, failed: MapSet.new(Map.keys(remaining)))
    |> load()
  end

  defp add_receipts(socket, rows) do
    selected = socket.assigns.selected

    if Enum.all?(rows, &Lending.due?(&1.next_payment)) do
      # A page action may only add the displayed receipts. Never replace an older selection.
      additions =
        rows
        |> Enum.reject(&MapSet.member?(socket.assigns.selected_loans, &1.loan.id))
        |> Map.new(&{&1.next_payment.id, &1})

      socket |> assign(notice: nil, selected: Map.merge(selected, additions)) |> show_page()
    else
      rejected(socket)
    end
  end

  defp load(%{assigns: %{partner_id: nil}} = socket), do: socket

  defp load(socket) do
    a = socket.assigns

    result =
      Lending.partner_repayments_due(a.partner_id, %{
        period: a.period,
        q: a.q,
        page: a.page,
        locale: a.locale
      })

    # Only keep receipt facts, never thousands of loan profiles or schedules.
    visible =
      Map.new(result.rows, fn row ->
        loan = Map.take(row.loan, [:id, :slug, :borrower_id, :currency_code])
        {row.next_payment.id, %{row | loan: loan}}
      end)

    socket
    |> assign(
      result: Map.delete(result, :rows),
      visible: visible,
      page: result.page,
      search: to_form(%{"q" => a.q}),
      page_items: visible |> Map.keys() |> Enum.sort() |> Enum.join(",")
    )
    |> show_page()
  end

  defp show_page(socket) do
    a = socket.assigns
    selected_loans = MapSet.new(Map.values(a.selected), & &1.loan.id)

    can_add_page =
      map_size(a.visible) > 1 and
        Enum.any?(a.visible, fn {_, row} -> not MapSet.member?(selected_loans, row.loan.id) end)

    socket
    |> assign(selected_loans: selected_loans, can_add_page: can_add_page)
    |> display(ordered(a.visible), a.selected)
  end

  defp review(socket, page) do
    a = socket.assigns
    valid = Map.drop(a.selected, MapSet.to_list(a.failed))
    per = a.result.per_page
    pages = div(map_size(valid) + per - 1, per)
    page = min(page, pages)
    rows = Enum.slice(ordered(valid), (page - 1) * per, per)
    socket |> assign(review_page: page, review_pages: pages) |> display(rows, valid)
  end

  defp display(socket, rows, selected) do
    totals =
      Enum.reduce(selected, %{}, fn {_, row}, sums ->
        cents = row.next_payment.amount_cents
        Map.update(sums, row.loan.currency_code, cents, &(&1 + cents))
      end)

    issues =
      socket.assigns.selected |> Map.take(MapSet.to_list(socket.assigns.failed)) |> ordered()

    socket
    |> assign(totals: totals, receipt_count: map_size(selected))
    |> stream(:payments, rows, reset: true)
    |> stream(:issues, issues, reset: true)
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user={@current_user} locale={@locale} page="partner">
      <div id="repayment-work" class="application-work" lang={@locale}>
        <.link
          navigate={~p"/partner"}
          id="workspace-link"
          class="link inline-flex items-center min-h-11"
        >
          ‹ {gettext("Partner workspace")}
        </.link>

        <div :if={is_nil(@partner_id)} class="alert alert-warning mt-4">
          {gettext("Your account is not linked to a lending partner.")}
        </div>

        <%= if @partner_id do %>
          <p
            :if={@notice}
            id="collection-result"
            role={if @notice.kind == :ok, do: "status", else: "alert"}
            class={[
              "my-3 rounded-xl p-3 font-semibold",
              if(@notice.kind == :ok,
                do: "bg-success/10 text-secondary",
                else: "bg-error/10 text-error"
              )
            ]}
          >
            {@notice.message}
          </p>
          <div :if={!@preview}>
            <.collection_groups
              collections={@result.collections}
              locale={@locale}
              q={@q}
              period={@result.period}
            />
            <.form
              for={@search}
              id="repayments-search"
              phx-change="search"
              phx-submit="search"
              class="mt-4"
            >
              <.input
                field={@search[:q]}
                name="q"
                id="repayments-search-q"
                type="search"
                phx-debounce="300"
                label={gettext("Search by borrower or loan…")}
                class="input w-full h-auto min-h-11 py-2 px-3"
              />
            </.form>
          </div>

          <section :if={@preview} id="payment-preview" tabindex="-1" phx-mounted={JS.focus()}>
            <h1 class="font-display text-2xl font-semibold">{gettext("Preview payments")}</h1>
            <p class="mt-2">{gettext("Check each receipt before you confirm.")}</p>
          </section>

          <div
            :if={!@preview && @result.period != :future && @result.total > 0}
            class="flex flex-wrap gap-3 items-center my-4"
            id="page-receipts"
          >
            <p class="flex-1 basis-72">
              {gettext("Only select payments you received. You can also record one payment directly.")}
            </p>
            <button
              :if={@can_add_page}
              class="action"
              id="add-page"
              phx-click="add_page"
              phx-value-items={@page_items}
            >
              {gettext("I received all payments on this page")}
            </button>
          </div>

          <section
            :if={@preview || @receipt_count > 0 || (@result.period != :future && @result.total > 0)}
            class="review-card"
            id="receipt-selection"
            data-pending={@receipt_count > 0}
          >
            <p
              id="selection-total"
              role="status"
              class="flex flex-wrap items-baseline gap-3 font-semibold"
            >
              {gettext("Selected payments · %{count}", count: num(@receipt_count, @locale))}
              <.payment_totals totals={@totals} locale={@locale} />
            </p>
            <div :if={@preview} id="confirm-actions" class="review-actions">
              <button class="action" id="cancel-receipts" phx-click="cancel">
                {gettext("Cancel")}
              </button>
              <button
                class="action primary"
                id="confirm-receipts"
                phx-click="confirm"
                phx-value-revision={@preview.revision}
                phx-disable-with={gettext("Confirm payments")}
              >
                {gettext("Confirm payments")}
              </button>
            </div>
            <div
              :if={
                !@preview && (@receipt_count > 0 || (@result.total > 0 && @result.period != :future))
              }
              id="receipt-actions"
              class="review-actions"
            >
              <button :if={@receipt_count > 0} id="clear-receipts" class="action" phx-click="clear">
                {gettext("Clear all")}
              </button>
              <button
                class={["action", @receipt_count > 0 && "primary"]}
                id="preview-receipts"
                phx-click="preview"
                phx-mounted={@receipt_count > 0 && JS.focus()}
                disabled={@receipt_count == 0}
              >
                {gettext("Preview payments")}
              </button>
            </div>
          </section>

          <section :if={MapSet.size(@failed) > 0} id="receipt-issues" class="my-4" role="alert">
            <h2 class="text-lg font-semibold">
              {gettext("Check these receipts · %{count}", count: MapSet.size(@failed))}
            </h2>
            <p>
              {gettext(
                "This installment changed or is no longer due. Check the loan before you try again."
              )}
            </p>
            <ul id="failed-payments" phx-update="stream">
              <li :for={{id, row} <- @streams.issues} id={id} class="review-card space-y-3">
                <.receipt preserve={true} row={row} locale={@locale} today={@result.collections.date} />
                <button
                  :if={!@preview}
                  class="action"
                  id={"discard-#{row.next_payment.id}"}
                  phx-click="remove"
                  phx-value-item={row.next_payment.id}
                >
                  {gettext("Remove receipt")}
                </button>
              </li>
            </ul>
          </section>

          <.pages
            page={if @preview, do: @review_page, else: @result.page}
            pages={if @preview, do: @review_pages, else: @result.pages}
            review={@preview != nil}
            period={@period}
            q={@q}
          />

          <p :if={!@preview && @result.total == 0} id="empty-payments" class="my-4">
            {gettext("No payments in this list.")}
          </p>
          <ul id="repayment-list" phx-update="stream">
            <li
              :for={{id, row} <- @streams.payments}
              id={id}
              class="review-card receipt-row"
              data-item={row.next_payment.id}
              data-selected={Map.has_key?(@selected, row.next_payment.id)}
            >
              <.receipt
                preserve={@receipt_count > 0}
                row={row}
                locale={@locale}
                today={@result.collections.date}
              />
              <div
                :if={
                  !@preview && @result.period != :future &&
                    !MapSet.member?(@failed, row.next_payment.id)
                }
                class="review-actions"
              >
                <button
                  :if={
                    Map.has_key?(@selected, row.next_payment.id) ||
                      !MapSet.member?(@selected_loans, row.loan.id)
                  }
                  id={"receipt-#{row.next_payment.id}"}
                  class="action"
                  aria-pressed={to_string(Map.has_key?(@selected, row.next_payment.id))}
                  phx-click={
                    if Map.has_key?(@selected, row.next_payment.id), do: "remove", else: "add"
                  }
                  phx-value-item={row.next_payment.id}
                >
                  {if Map.has_key?(@selected, row.next_payment.id),
                    do: gettext("Remove receipt"),
                    else: gettext("Add receipt")}
                </button>
                <button
                  :if={@receipt_count == 0}
                  id={"record-#{row.next_payment.id}"}
                  class="action"
                  phx-click="record_repayment"
                  phx-value-installment_id={row.next_payment.id}
                >
                  {gettext("Record repayment")}
                </button>
              </div>
            </li>
          </ul>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  defp receipt(assigns) do
    assigns = assign(assigns, :late, Date.diff(assigns.today, assigns.row.next_payment.due_on))

    ~H"""
    <div class="min-w-0">
      <.link
        href={~p"/loans/#{@row.loan.slug}"}
        target={@preserve && "_blank"}
        rel="noopener"
        class="inline-block link font-semibold"
      >
        {@row.borrower_name} · {@row.title}
        <span :if={@row.fallback_used} class="badge badge-warning badge-xs">
          {String.upcase(@row.resolved_locale || "en")}
        </span>
      </.link>
      <div class="my-1 font-medium"><.payment_date item={@row} locale={@locale} /></div>
      <p :if={@late > 0} class="font-semibold text-error">
        {gettext("Days overdue · %{days}", days: @late)}
      </p>
      <p class="text-sm text-base-content/75">
        {@row.repayment.paid_count}/{@row.repayment.total_count} {gettext("repaid")}
      </p>
    </div>
    """
  end

  defp pages(assigns) do
    ~H"""
    <nav :if={@pages > 1} id="repayment-pages" class="review-actions mt-4">
      <.link
        :if={@page > 1}
        id="previous-payments"
        class="action"
        patch={!@review && collection_path(@period, @q, @page - 1)}
        phx-click={@review && "review_page"}
        phx-value-page={@page - 1}
      >
        ‹ {gettext("Prev")}
      </.link>
      <span class="self-center text-center">{gettext("Page")} {@page} / {@pages}</span>
      <.link
        :if={@page < @pages}
        id="next-payments"
        class="action"
        patch={!@review && collection_path(@period, @q, @page + 1)}
        phx-click={@review && "review_page"}
        phx-value-page={@page + 1}
      >
        {gettext("Next")} ›
      </.link>
    </nav>
    """
  end
end
