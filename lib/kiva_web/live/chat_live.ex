defmodule KivaWeb.ChatLive do
  @moduledoc """
  The floating page-aware Kredo Assistant, as a **sticky** child LiveView, so a
  conversation survives navigation between pages.

  With no model connected it answers from a deterministic script and says how to
  connect one (`Kiva.AI.LLM.needs_setup?/0`), rather than degrading silently into
  a chatbot that cannot explain why it is dull.

  Rendered once in the root layout via `live_render(.., sticky: true)`, so it
  survives live navigation within a `live_session` — the conversation, messages,
  and open/closed state persist as the user moves around the app (SPA feel).
  Page-awareness is kept fresh by the `ChatNav` JS hook, which pushes the current
  path on every navigation.
  """
  use KivaWeb, :live_view

  alias Kiva.AI
  alias Kiva.AI.Assistant
  alias KivaWeb.Contribution

  @impl true
  def mount(_params, session, socket) do
    user = with id when not is_nil(id) <- session["user_id"], do: Kiva.Accounts.get_user(id)
    locale = Kiva.Localization.normalize(session["locale"])
    Gettext.put_locale(KivaWeb.Gettext, locale)

    # Only open a conversation once the socket is connected, so the disconnected
    # static render doesn't create a stray conversation row on every page load.
    socket =
      if connected?(socket) do
        conv =
          AI.start_conversation(%{
            user_id: user && user.id,
            actor_role: role(user),
            locale_code: locale,
            page_context: %{"page" => "/"}
          })

        assign(socket, conversation_id: conv.id)
      else
        assign(socket, conversation_id: nil)
      end

    {:ok,
     socket
     |> assign(
       current_user: user,
       locale: locale,
       page: "/",
       sequence: 0,
       proposals: %{},
       chat_form: to_form(%{"message" => ""}),
       open: false,
       opened: false,
       needs_setup: Kiva.AI.LLM.needs_setup?()
     )
     |> stream(:messages, []), layout: false}
  end

  @impl true
  def handle_event("toggle", _, socket),
    do: {:noreply, assign(socket, open: !socket.assigns.open, opened: true)}

  def handle_event("close_chat", _, socket), do: {:noreply, assign(socket, open: false)}

  def handle_event("page_changed", %{"page" => page}, socket),
    do: {:noreply, assign(socket, page: page)}

  def handle_event("send", %{"message" => text}, socket) when is_binary(text) and text != "" do
    result = Assistant.respond(ctx(socket), text)

    seq = socket.assigns.sequence + 2

    reply = %{
      id: seq,
      role: "assistant",
      text: result.reply,
      action: result[:action],
      slug: result[:slug]
    }

    socket =
      socket
      |> stream_insert(:messages, %{id: seq - 1, role: "user", text: text})
      |> stream_insert(:messages, reply)
      |> assign(sequence: seq)
      |> push_event("chat:reveal", %{id: seq})

    if action = result[:action] do
      proposal = %{
        id: seq,
        preview_id: action.preview_id,
        name: action[:name],
        slug: result[:slug]
      }

      {:noreply, update(socket, :proposals, &Map.put(&1, to_string(action.preview_id), proposal))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("send", _, socket), do: {:noreply, socket}

  def handle_event(event, %{"preview-id" => id}, socket)
      when event in ["confirm_command", "cancel_command"] do
    case Map.pop(socket.assigns.proposals, to_string(id)) do
      {nil, _} ->
        {:noreply, socket}

      {proposal, remaining} ->
        decide(event, proposal, assign(socket, proposals: remaining))
    end
  end

  defp decide(event, proposal, socket) do
    user = socket.assigns.current_user
    conv = socket.assigns.conversation_id
    locale = socket.assigns.locale

    result =
      case event do
        "confirm_command" -> AI.confirm_preview(conv, user, proposal.preview_id)
        "cancel_command" -> AI.cancel_preview(conv, user, proposal.preview_id)
      end

    case result do
      {:ok, %{"locale" => code}} ->
        {:noreply, redirect(socket, to: ~p"/locale/#{code}")}

      {:ok, receipt} ->
        thanks = Contribution.thanks(proposal.name, receipt["amount_cents"], locale)

        progress =
          Contribution.progress(
            receipt["before_percent"],
            receipt["after_percent"],
            receipt["remaining_cents"],
            locale
          )

        finish(socket, proposal, thanks <> "\n" <> progress)

      :ok ->
        finish(socket, proposal, gettext("Cancelled."))

      {:error, reason} ->
        finish(socket, proposal, Contribution.problem(reason, locale))
    end
  end

  defp finish(socket, proposal, text) do
    message = %{id: proposal.id, role: "assistant", text: text, slug: proposal.slug, status: true}

    {:noreply,
     socket |> stream_insert(:messages, message) |> push_event("chat:reveal", %{id: message.id})}
  end

  defp ctx(socket) do
    %{
      conversation_id: socket.assigns.conversation_id,
      actor: socket.assigns.current_user,
      role: role(socket.assigns.current_user),
      locale: socket.assigns.locale,
      page: socket.assigns.page || "/"
    }
  end

  defp role(nil), do: "public"
  defp role(%{role: r}), do: r

  @impl true
  def render(assigns) do
    ~H"""
    <div id="kiva-chat-root" phx-hook="ChatNav" class="fixed bottom-4 right-4 z-50">
      <div
        :if={@opened}
        id="chat-panel"
        class={[
          "card bg-base-100 border border-base-300 shadow-[0_24px_70px_-10px_rgba(0,0,0,0.45)]! w-[calc(100vw-2rem)] sm:w-[32rem] max-w-[32rem] mb-2 absolute bottom-20 right-0 max-h-[calc(100dvh-7rem)] overflow-y-auto",
          !@open && "hidden!"
        ]}
      >
        <div class="card-body min-h-0 p-3 gap-2">
          <div class="flex items-center justify-between">
            <h3 class="font-semibold flex items-center gap-1">
              <.icon name="hero-sparkles" class="size-5 text-primary" /> {gettext("Kredo Assistant")}
            </h3>
            <button
              id="chat-close"
              phx-click="toggle"
              aria-label={gettext("Close")}
              class="btn btn-ghost btn-sm btn-circle"
            >
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </div>

          <%!-- Say up front that no model is connected, so the limitation is
               discoverable without having to type a question first. --%>
          <div :if={@needs_setup} class="alert alert-info py-2 px-3 text-xs">
            <.icon name="hero-information-circle" class="size-4 shrink-0" />
            <span>
              {gettext(
                "Offline mode — scripted answers only. Ask me how to connect a model to switch on the full assistant."
              )}
            </span>
          </div>

          <div
            id="chat-messages"
            phx-update="stream"
            class="max-h-80 sm:max-h-96 overflow-y-auto space-y-2 text-sm pr-1"
          >
            <p id="chat-empty" class="hidden only:block text-base-content/70">
              {gettext("Ask me about loans, how lending works, or say “switch to Spanish”.")}
            </p>
            <div
              :for={{id, m} <- @streams.messages}
              id={id}
              class={["chat", (m.role == "user" && "chat-end") || "chat-start"]}
            >
              <div class={["chat-bubble", m.role == "user" && "chat-bubble-primary"]}>
                <p role={m[:status] && "status"} class="whitespace-pre-line">{m.text}</p>
                <.link
                  :if={m[:slug]}
                  navigate={~p"/loans/#{m.slug}"}
                  phx-click={JS.push("close_chat")}
                  class="link"
                >
                  {gettext("View loan")}
                </.link>
                <.contribution_actions :if={m[:action]} class="mt-2">
                  <button
                    id={"chat-confirm-#{m.action.preview_id}"}
                    phx-click="confirm_command"
                    phx-value-preview-id={m.action.preview_id}
                    class="btn btn-primary"
                  >
                    <.icon name="hero-check" class="size-4" /> {m.action.label}
                  </button>
                  <button
                    id={"chat-cancel-#{m.action.preview_id}"}
                    phx-click="cancel_command"
                    phx-value-preview-id={m.action.preview_id}
                    class="btn btn-outline"
                  >
                    {gettext("Cancel")}
                  </button>
                </.contribution_actions>
              </div>
            </div>
          </div>

          <.form for={@chat_form} id="chat-form" phx-submit="send" class="flex items-start gap-1">
            <div class="min-w-0 flex-1 [&_.fieldset]:p-0 [&_.fieldset]:m-0">
              <.input
                id={"chat-input-#{@sequence}"}
                field={@chat_form[:message]}
                type="text"
                autocomplete="off"
                aria-label={gettext("Type a message")}
                placeholder={gettext("Type a message")}
                class="input input-bordered w-full"
              />
            </div>
            <button id="chat-send" class="btn btn-primary" aria-label={gettext("Send")}>
              <.icon name="hero-paper-airplane" class="size-4" />
            </button>
          </.form>
        </div>
      </div>

      <button
        id="chat-toggle"
        aria-expanded={to_string(@open)}
        phx-click="toggle"
        class="btn btn-primary btn-circle btn-lg size-16 shadow-[0_12px_32px_-6px_rgba(0,0,0,0.5)]!"
        title={gettext("Kredo Assistant")}
      >
        <.icon name="hero-chat-bubble-left-right" class="size-6" />
      </button>
    </div>
    """
  end
end
