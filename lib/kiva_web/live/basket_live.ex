defmodule KivaWeb.BasketLive do
  @moduledoc "Review the exact contributions that can proceed. Keep everything else."
  use KivaWeb, :live_view

  alias Kiva.{Basket, Commands}
  alias KivaWeb.Contribution

  def mount(_params, _session, socket) do
    {:ok, socket |> assign(page_title: gettext("Basket"), receipt: nil) |> load()}
  end

  defp load(socket) do
    items = Basket.items(socket.assigns.current_user.id, socket.assigns.locale)
    eligible = Enum.reject(items, & &1.problem)
    snapshot = Map.new(items, &{to_string(&1.loan_id), &1})

    socket
    |> assign(
      snapshot: snapshot,
      total_cents: Enum.sum_by(eligible, & &1.amount_cents),
      quote_id: Ecto.UUID.generate()
    )
    |> stream(:items, items, reset: true)
  end

  def handle_event(action, %{"loan-id" => id}, socket)
      when action in ["remove", "change_amount"] do
    user = socket.assigns.current_user
    item = socket.assigns.snapshot[id]

    result =
      if item do
        Basket.with_item(user, item, fn saved ->
          case {action, item.problem} do
            {"remove", _} ->
              Commands.execute("remove_loan_from_basket", user, %{"loan_id" => saved.loan_id})

            {"change_amount", {:amount_exceeds_remaining, cents}} ->
              Commands.execute("add_loan_to_basket", user, %{
                "loan_id" => saved.loan_id,
                "amount_cents" => cents
              })

            _ ->
              {:error, :basket_changed}
          end
        end)
      else
        {:error, :basket_changed}
      end

    socket = socket |> clear_flash() |> load()

    case result do
      {:ok, _} ->
        {:noreply, socket}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, Contribution.problem(reason, socket.assigns.locale))}
    end
  end

  def handle_event("checkout", %{"quote" => id}, %{assigns: %{quote_id: id}} = socket) do
    user = socket.assigns.current_user
    snapshot = socket.assigns.snapshot
    eligible = snapshot |> Map.values() |> Enum.reject(& &1.problem)
    %{lent: lent, skipped: skipped} = Basket.checkout(user, eligible)
    socket = socket |> clear_flash() |> load()
    receipt = receipt(lent, snapshot, socket.assigns.locale)

    cond do
      lent != [] and skipped == [] and socket.assigns.snapshot == %{} ->
        {:noreply,
         socket |> put_flash(:contribution, receipt) |> push_navigate(to: ~p"/portfolio")}

      Enum.any?(skipped, &(&1.reason == :basket_changed)) ->
        {:noreply,
         socket
         |> assign(receipt: receipt)
         |> put_flash(:error, Contribution.problem(:basket_changed, socket.assigns.locale))}

      true ->
        {:noreply, assign(socket, receipt: receipt)}
    end
  end

  def handle_event("checkout", _, socket), do: {:noreply, socket}

  defp receipt([], _, _), do: nil

  defp receipt(lent, snapshot, locale) do
    entries =
      Enum.map(lent, fn r ->
        item = Map.fetch!(snapshot, to_string(r.loan_id))

        %{
          "slug" => r.slug,
          "title" => item.title,
          "thanks" => Contribution.thanks(item.borrower || item.title, r.amount_cents, locale),
          "progress" =>
            Contribution.progress(r.before_percent, r.after_percent, r.remaining_cents, locale)
        }
      end)

    %{"entries" => entries, "total" => money(Enum.sum_by(lent, & &1.amount_cents), "USD", locale)}
  end

  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      locale={@locale}
      live_chat={true}
      page="basket"
    >
      <h1 class="font-display text-3xl sm:text-4xl font-semibold text-secondary">
        {gettext("Your lending basket")}
      </h1>

      <.basket_receipt :if={@receipt} receipt={@receipt} />

      <div :if={@snapshot == %{}} class="hero bg-base-200 rounded-box py-12 mt-4">
        <div class="hero-content text-center">
          <div>
            <p class="text-base-content/70">{gettext("Your basket is empty.")}</p>
            <.link navigate={~p"/loans"} class="btn btn-primary btn-sm mt-3">
              {gettext("Browse loans")}
            </.link>
          </div>
        </div>
      </div>

      <div>
        <ul id="basket-items" phx-update="stream" class="space-y-2 mt-4">
          <li
            :for={{dom_id, item} <- @streams.items}
            id={dom_id}
            class="card bg-base-100 border border-base-200"
          >
            <div id={"basket-item-#{item.loan_id}"} class="card-body p-4">
              <div class="flex items-center justify-between gap-3 flex-wrap">
                <div class="min-w-0">
                  <.link navigate={~p"/loans/#{item.slug}"} class="font-semibold link">
                    {item.title}
                  </.link>
                  <p>{item.borrower}</p>
                  <p :if={!item.problem} class="text-sm text-base-content/70">
                    {Contribution.remaining(item.remaining_cents, @locale)}
                  </p>
                </div>
                <div class="flex items-center gap-3">
                  <span class="font-semibold">{money(item.amount_cents, "USD", @locale)}</span>
                  <button
                    id={"basket-remove-#{item.loan_id}"}
                    phx-click="remove"
                    phx-value-loan-id={item.loan_id}
                    aria-label={gettext("Remove %{name}", name: item.title)}
                    class="btn btn-ghost btn-circle"
                  >
                    <.icon name="hero-trash" class="size-5" />
                  </button>
                </div>
              </div>
              <div :if={item.problem} class="flex flex-wrap items-center justify-between gap-2">
                <p role="alert" id={"basket-problem-#{item.loan_id}"} class="font-semibold">
                  {Contribution.problem(item.problem, @locale)}
                </p>
                <button
                  :if={match?({:amount_exceeds_remaining, _}, item.problem)}
                  id={"basket-change-#{item.loan_id}"}
                  phx-click="change_amount"
                  phx-value-loan-id={item.loan_id}
                  class="btn btn-outline"
                >
                  {gettext("Use %{amount}", amount: money(item.remaining_cents, "USD", @locale))}
                </button>
              </div>
            </div>
          </li>
        </ul>

        <div :if={@total_cents > 0} class="flex justify-end mt-4">
          <button
            id="checkout"
            phx-click="checkout"
            phx-value-quote={@quote_id}
            class="btn btn-primary"
          >
            <.icon name="hero-heart" class="size-4" />
            {gettext("Lend %{amount}", amount: money(@total_cents, "USD", @locale))}
          </button>
        </div>
        <p :if={@snapshot != %{}} class="text-xs text-base-content/70 mt-2">
          {gettext("Demo — no real money moves. Repayments are simulated.")}
        </p>
      </div>
    </Layouts.app>
    """
  end
end
