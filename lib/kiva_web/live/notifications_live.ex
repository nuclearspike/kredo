defmodule KivaWeb.NotificationsLive do
  @moduledoc "Recipient-scoped tasks and loan news, newest first within each group."
  use KivaWeb, :live_view

  alias Kiva.{Commands, Notifications}

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: gettext("Notifications"), tasks?: false, news?: false)
     |> load_page(nil)}
  end

  def handle_event("older", _, %{assigns: %{before_id: nil}} = socket), do: {:noreply, socket}

  def handle_event("older", _, socket),
    do: {:noreply, load_page(socket, socket.assigns.before_id)}

  defp load_page(socket, before_id) do
    user = socket.assigns.current_user
    page = Notifications.page(user.id, before_id)
    {tasks, news} = Enum.split_with(page.notes, &(&1.type == "changes_requested"))
    unread = for n <- page.notes, is_nil(n.read_at), do: n.id

    if connected?(socket) and unread != [] do
      Commands.execute("read_notifications", user, %{"ids" => unread})
    end

    socket
    |> assign(
      before_id: page.before_id,
      unread: Notifications.unread_count(user.id),
      tasks?: socket.assigns.tasks? or tasks != [],
      news?: socket.assigns.news? or news != []
    )
    |> stream(:tasks, tasks)
    |> stream(:news, news)
  end

  defp icon_for("loan_funded"), do: "hero-check-badge"
  defp icon_for("repayment"), do: "hero-banknotes"
  defp icon_for("borrower_update"), do: "hero-megaphone"
  defp icon_for("loan_outcome"), do: "hero-sparkles"
  defp icon_for("disbursal"), do: "hero-paper-airplane"
  defp icon_for("loan_approved"), do: "hero-check-badge"
  defp icon_for("changes_requested"), do: "hero-exclamation-triangle"
  defp icon_for(_), do: "hero-bell"

  defp entry(assigns) do
    ~H"""
    <li
      id={@id}
      class={[
        "rounded-xl bg-base-100 border p-4 flex items-start gap-3",
        if(is_nil(@note.read_at), do: "border-primary", else: "border-base-200")
      ]}
    >
      <.icon name={icon_for(@note.type)} class="size-6 text-primary shrink-0" />
      <.notification note={@note} locale={@locale} />
    </li>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      locale={@locale}
      live_chat={true}
      unread={@unread}
      page="notifications"
    >
      <h1
        lang={@locale}
        class="font-display hyphens-auto wrap-anywhere text-2xl sm:text-4xl font-semibold text-secondary"
      >
        {gettext("Notifications")}
      </h1>

      <div :if={!@tasks? and !@news?} class="text-base-content/50 py-8">
        {gettext("No notifications yet. Lend to a loan, then watch it fund and repay.")}
      </div>

      <h2 :if={@tasks?} class="text-xl font-semibold mt-6">{gettext("Tasks")}</h2>
      <ul id="tasks" phx-update="stream" class="space-y-2 mt-2">
        <.entry :for={{id, note} <- @streams.tasks} id={id} note={note} locale={@locale} />
      </ul>
      <h2 :if={@news?} class="text-xl font-semibold mt-6">{gettext("News")}</h2>
      <ul id="news" phx-update="stream" class="space-y-2 mt-2">
        <.entry :for={{id, note} <- @streams.news} id={id} note={note} locale={@locale} />
      </ul>
      <button :if={@before_id} id="older-notifications" phx-click="older" class="btn btn-outline mt-4">
        {gettext("Older notifications")}
      </button>
    </Layouts.app>
    """
  end
end
