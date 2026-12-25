defmodule KivaWeb.PartnerLive do
  @moduledoc """
  Partner chat-assisted loan application workspace. Pick/resume a borrower, reuse
  prior facts, fill the structured form, and submit for staff review. Every
  mutation goes through `Kiva.Commands` (the single mutation path).
  """
  use KivaWeb, :live_view

  alias Kiva.{Commands, LoanApplications, Taxonomy}
  alias Kiva.Localization.Resolver
  import KivaWeb.ApplicationComponents
  import KivaWeb.CollectionComponents

  def mount(params, _session, socket) do
    socket =
      socket
      |> assign(
        page_title: gettext("Partner workspace"),
        partner_id: socket.assigns.current_user.managed_partner_id,
        mode: :list,
        draft: nil,
        suggestions: %{},
        b_cursor: nil,
        b_stack: [],
        b_next: nil
      )
      |> load_lists()

    socket = if params["draft"], do: open_draft(socket, params["draft"]), else: socket
    {:ok, socket}
  end

  defp load_lists(socket) do
    pid = socket.assigns.partner_id
    lim = Kiva.Pagination.default_limit()

    rows =
      (pid && LoanApplications.list_partner_borrowers(pid, socket.assigns[:b_cursor], lim)) || []

    bpage = Enum.take(rows, lim)

    bnext =
      if length(rows) > lim,
        do: Kiva.Pagination.encode({List.last(bpage).inserted_at, List.last(bpage).id}),
        else: nil

    {drafts, active} =
      ((pid && LoanApplications.list_partner_drafts(pid)) || [])
      |> Enum.split_with(&(&1.status == "draft"))

    socket
    |> stream(:active, active, reset: true)
    |> stream(:drafts, drafts, reset: true)
    |> assign(
      borrowers: bpage,
      b_next: bnext,
      has_drafts: drafts != [],
      has_applications: active != [],
      overview: (pid && Kiva.Lending.partner_overview(pid)) || nil,
      sectors: Taxonomy.list_sectors(socket.assigns.locale)
    )
  end

  def handle_event("b_next", _, socket) do
    {:noreply,
     socket
     |> assign(
       b_stack: [socket.assigns.b_cursor | socket.assigns.b_stack],
       b_cursor: socket.assigns.b_next
     )
     |> load_lists()}
  end

  def handle_event("b_prev", _, socket) do
    case socket.assigns.b_stack do
      [p | rest] -> {:noreply, socket |> assign(b_cursor: p, b_stack: rest) |> load_lists()}
      [] -> {:noreply, socket}
    end
  end

  def handle_event("new_loan", %{"borrower-id" => bid}, socket) do
    case Commands.execute("start_loan_application", socket.assigns.current_user, %{
           "borrower_id" => bid
         }) do
      {:ok, %{draft_id: id}} -> {:noreply, open_draft(socket, id)}
      {:error, reason} -> {:noreply, put_flash(socket, :error, inspect(reason))}
    end
  end

  def handle_event("create_borrower", %{"borrower" => params}, socket) do
    case Commands.execute("create_borrower", socket.assigns.current_user, params) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Borrower added."))
         |> push_event("close-modal", %{id: "onboard_borrower_modal"})
         |> load_lists()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, inspect(reason))}
    end
  end

  def handle_event("edit_draft", %{"id" => id}, socket),
    do: {:noreply, open_draft(socket, id)}

  def handle_event("back", _, socket),
    do: {:noreply, socket |> assign(mode: :list, draft: nil) |> load_lists()}

  def handle_event("draft_changed", %{"draft" => fields}, socket) do
    {:noreply, assign(socket, form: to_form(fields, as: :draft), invalid: [])}
  end

  def handle_event("save_draft", %{"draft" => fields} = params, socket) do
    draft = socket.assigns.draft
    request = %{"loan_draft_id" => draft.id, "review_round" => draft.review_round}
    actor = socket.assigns.current_user
    save_only = params["intent"] == "save"

    case Commands.execute("save_loan_draft", actor, Map.merge(fields, request)) do
      {:ok, _} when save_only ->
        {:noreply, socket |> put_flash(:info, gettext("Draft saved.")) |> open_draft(draft.id)}

      {:ok, _} ->
        case Commands.execute("submit_loan_for_review", actor, request) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(mode: :list, draft: nil)
             |> load_lists()
             |> put_flash(
               :info,
               gettext(
                 "Staff must approve the application and all translations. You can leave this page."
               )
             )}

          {:error, {:ineligible, "draft_complete", _}} ->
            saved = LoanApplications.get_draft(draft.id)
            {:noreply, invalid(socket, fields, LoanApplications.missing_fields(saved))}

          {:error, _} ->
            {:noreply, unavailable(socket)}
        end

      {:error, %Ecto.Changeset{errors: errors}} ->
        keys =
          for {key, _} <- errors do
            case key do
              :loan_amount_cents -> :amount
              :repayment_term_months -> :term
              k when k in [:sector_id, :source_locale_code, :borrower_id] -> k
              _ -> :title
            end
          end

        {:noreply, invalid(socket, fields, Enum.uniq(keys))}

      {:error, _} ->
        {:noreply, unavailable(socket)}
    end
  end

  def handle_event("use_prior_terms", _, socket) do
    s = socket.assigns.suggestions

    values =
      Map.merge(
        socket.assigns.form.params,
        %{"amount" => div(s.prior_amount_cents, 100), "term" => s.prior_term_months}
      )

    {:noreply, assign(socket, form: to_form(values, as: :draft), invalid: [])}
  end

  defp invalid(socket, fields, missing) do
    socket
    |> assign(form: to_form(fields, as: :draft), invalid: missing)
    |> put_flash(
      :error,
      gettext("Not ready to submit") <> " · " <> Enum.map_join(missing, ", ", &field_label/1)
    )
  end

  defp unavailable(socket),
    do: put_flash(socket, :error, gettext("This draft is no longer available for edits."))

  defp open_draft(socket, id) do
    with {:ok, n} when is_integer(n) <- Ecto.Type.cast(:id, id),
         draft = LoanApplications.get_draft(n),
         true <- LoanApplications.editable?(draft, socket.assigns.current_user) do
      src = LoanApplications.source_lc(draft)

      suggestions =
        if draft.borrower, do: LoanApplications.reuse_suggestions(draft.borrower), else: %{}

      fields =
        Map.new(LoanApplications.text_fields(), fn key ->
          value = src && Map.fetch!(src, key)

          {to_string(key),
           if(key != :risk_summary_public or !LoanApplications.placeholder?(value), do: value)}
        end)

      values =
        Map.merge(fields, %{
          "amount" => if(draft.loan_amount_cents > 0, do: div(draft.loan_amount_cents, 100)),
          "term" => draft.repayment_term_months,
          "sector_id" => draft.sector_id,
          "source_locale_code" => draft.source_locale_code
        })

      assign(socket,
        mode: :draft,
        draft: draft,
        invalid: [],
        suggestions: suggestions,
        form: to_form(values, as: :draft)
      )
    else
      _ -> unavailable(socket)
    end
  end

  defp borrower_name(nil, _), do: gettext("Loan application")

  defp borrower_name(b, locale) do
    case Resolver.resolve_public(b.translations, locale).row do
      nil -> b.public_id
      row -> row.display_name
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      locale={@locale}
      live_chat={true}
      page="partner"
    >
      <h1
        lang={@locale}
        class="font-display text-2xl sm:text-4xl hyphens-auto wrap-anywhere font-semibold text-secondary"
      >
        {gettext("Partner workspace")}
      </h1>

      <div :if={is_nil(@partner_id)} class="alert alert-warning mt-4">
        {gettext("Your account is not linked to a lending partner.")}
      </div>

      <%= if @partner_id do %>
        <div :if={@mode == :list}>
          <.collection_groups collections={@overview.collections} locale={@locale} />

          <section id="partner-applications" class="application-work mt-4">
            <h2 :if={@has_applications} class="font-display font-semibold text-xl">
              {gettext("Drafts & submissions")}
            </h2>
            <div id="active-applications" phx-update="stream">
              <article :for={{id, d} <- @streams.active} id={id} class="review-card">
                <h3 class="text-lg font-semibold">
                  {borrower_name(d.borrower, @locale)} · {application_status(d.status)}
                </h3>
                <p :if={LoanApplications.source_lc(d)}>{LoanApplications.source_lc(d).title}</p>
                <%= if d.status == "changes_requested" do %>
                  <p :if={d.submitted_by} class="text-sm my-2">{assignee(d.submitted_by)}</p>
                  <p class="whitespace-pre-wrap font-medium">{d.changes_requested_reason}</p>
                  <button
                    :if={LoanApplications.editable?(d, @current_user)}
                    id={"correct-#{d.id}"}
                    class="action primary mt-3"
                    phx-click="edit_draft"
                    phx-value-id={d.id}
                  >
                    {gettext("Correct application")}
                  </button>
                <% else %>
                  <p class="mt-2">
                    {gettext(
                      "Staff must approve the application and all translations. You can leave this page."
                    )}
                  </p>
                  <p :if={Kiva.Lending.pending_locales(d) != []} class="mt-1 text-sm">
                    {gettext("Translations")} · {Enum.map_join(
                      Kiva.Lending.pending_locales(d),
                      ", ",
                      &locale_native_name/1
                    )}
                  </p>
                <% end %>
              </article>
            </div>
          </section>
          <p class="text-base-content/70">
            {gettext("Start a new loan application for one of your borrowers, or onboard a new one.")}
          </p>

          <div :if={@overview} class="stats stats-vertical sm:stats-horizontal max-w-full shadow mt-2">
            <div class="stat">
              <div class="stat-title">{gettext("Active loans")}</div>
              <div class="stat-value text-2xl">{@overview.count}</div>
            </div>
            <div class="stat">
              <div class="stat-title">{gettext("Raised for my borrowers")}</div>
              <div class="stat-value text-2xl">
                {money(@overview.total_funded_cents, "USD", @locale)}
              </div>
            </div>
            <div class="stat">
              <div class="stat-title">{gettext("Fundraising")}</div>
              <div class="stat-value text-2xl">{@overview.live_count}</div>
            </div>
          </div>
          <button class="btn btn-primary btn-sm mt-4" onclick="onboard_borrower_modal.showModal()">
            <.icon name="hero-plus" class="size-4" /> {gettext("Onboard a new borrower")}
          </button>

          <dialog id="onboard_borrower_modal" class="modal">
            <div class="modal-box">
              <h3 class="font-display text-xl font-semibold text-secondary">
                {gettext("Onboard a new borrower")}
              </h3>
              <form
                id="new-borrower-form"
                phx-submit="create_borrower"
                class="grid sm:grid-cols-2 gap-3 mt-4"
              >
                <input
                  name="borrower[name]"
                  placeholder={gettext("Borrower name")}
                  required
                  class="input input-bordered input-sm w-full sm:col-span-2"
                />
                <select name="borrower[country_code]" class="select select-bordered select-sm w-full">
                  <option value="GT">Guatemala</option>
                  <option value="KE">Kenya</option>
                  <option value="US">United States</option>
                </select>
                <select name="borrower[sector_id]" class="select select-bordered select-sm w-full">
                  <option value="">{gettext("Sector")}</option>
                  <option :for={s <- @sectors} value={s.id}>{s.name}</option>
                </select>
                <input
                  name="borrower[image_url]"
                  placeholder={gettext("Photo URL")}
                  class="input input-bordered input-sm w-full sm:col-span-2"
                />
                <input
                  name="borrower[public_bio]"
                  placeholder={gettext("Short bio")}
                  class="input input-bordered input-sm w-full sm:col-span-2"
                />
                <div class="modal-action sm:col-span-2">
                  <button type="button" class="btn btn-ghost" onclick="onboard_borrower_modal.close()">
                    {gettext("Cancel")}
                  </button>
                  <button class="btn btn-primary">{gettext("Add borrower")}</button>
                </div>
              </form>
            </div>
            <form method="dialog" class="modal-backdrop">
              <button>{gettext("close")}</button>
            </form>
          </dialog>

          <div class="grid sm:grid-cols-2 gap-3 mt-4">
            <div :for={b <- @borrowers} class="card bg-base-100 border border-base-200">
              <div class="card-body p-4 flex-row flex-wrap items-center justify-between">
                <div class="flex items-center gap-3">
                  <div :if={b.image_url} class="avatar">
                    <div class="w-9 rounded-full"><img src={b.image_url} alt="" /></div>
                  </div>
                  <div>
                    <p class="font-semibold">{borrower_name(b, @locale)}</p>
                    <p class="text-xs text-base-content/60">{Taxonomy.name(b.sector, @locale)}</p>
                  </div>
                </div>
                <button
                  class="btn btn-sm btn-primary"
                  phx-click="new_loan"
                  phx-value-borrower-id={b.id}
                >
                  <.icon name="hero-plus" class="size-4" /> {gettext("New loan")}
                </button>
              </div>
            </div>
          </div>

          <div :if={@b_stack != [] or @b_next} class="flex items-center gap-3 mt-4">
            <button
              class="btn btn-xs btn-outline rounded-full"
              phx-click="b_prev"
              disabled={@b_stack == []}
            >
              ‹ {gettext("Prev")}
            </button>
            <button
              class="btn btn-xs btn-outline rounded-full"
              phx-click="b_next"
              disabled={is_nil(@b_next)}
            >
              {gettext("Next")} ›
            </button>
          </div>

          <section class="application-work mt-6">
            <h2 :if={@has_drafts} class="text-xl font-semibold">{gettext("Drafts & submissions")}</h2>
            <div id="partner-drafts" phx-update="stream" class="grid sm:grid-cols-2 gap-x-4">
              <article :for={{id, d} <- @streams.drafts} id={id} class="review-card">
                <h3 class="font-semibold">
                  {borrower_name(d.borrower, @locale)} · {application_status(d.status)}
                </h3>
                <p :if={LoanApplications.source_lc(d)}>{LoanApplications.source_lc(d).title}</p>
                <button
                  id={"continue-#{d.id}"}
                  class="action mt-2"
                  phx-click="edit_draft"
                  phx-value-id={d.id}
                >
                  {gettext("Continue")}
                </button>
              </article>
            </div>
          </section>
        </div>

        <div :if={@mode == :draft && @draft} class="application-work mt-2 max-w-3xl">
          <button class="link link-primary py-3" phx-click="back">
            <.icon name="hero-arrow-left" class="size-4" /> {gettext("Back")}
          </button>
          <h2 class="font-display font-semibold text-2xl">
            {borrower_name(@draft.borrower, @locale)} · {application_status(@draft.status)}
          </h2>
          <p
            :if={@draft.changes_requested_reason}
            id="partner-request"
            class="my-3 border-l-4 border-primary p-3 bg-base-200 whitespace-pre-line"
          >
            {@draft.changes_requested_reason}
          </p>
          <div :if={@suggestions[:prior_amount_cents]} class="mt-2 flex flex-wrap gap-3 items-center">
            <span>
              {gettext("Previous loan")} · {money(@suggestions.prior_amount_cents, "USD", @locale)} / {@suggestions.prior_term_months} {gettext(
                "months"
              )}
            </span>
            <button class="action" phx-click="use_prior_terms">
              {gettext("Use this amount and term")}
            </button>
          </div>

          <.form
            id="loan-draft"
            for={@form}
            phx-change="draft_changed"
            phx-submit="save_draft"
            novalidate
            class="review-card"
          >
            <div :if={@invalid != []} id="draft-errors" role="alert" class="mb-4">
              <p class="font-semibold">{gettext("Check these fields")}</p>
              <ul class="list-disc pl-5">
                <li :for={key <- @invalid}>
                  <a class="link" href={"#draft_#{key}"}>{field_label(key)}</a>
                  <span :if={key == :amount}>
                    {gettext("Use a positive amount in multiples of $25.")}
                  </span>
                  <span :if={key == :term}>
                    {gettext("Enter a positive number of whole months.")}
                  </span>
                </li>
              </ul>
            </div>
            <.input
              :if={!@draft.borrower_id}
              field={@form[:borrower_id]}
              type="select"
              label={field_label(:borrower_id)}
              options={Enum.map(@borrowers, &{borrower_name(&1, @locale), &1.id})}
              prompt="—"
              required
            />
            <div class="grid sm:grid-cols-2 gap-x-4">
              <.input
                field={@form[:amount]}
                type="number"
                min="25"
                step="25"
                required
                label={field_label(:amount)}
                aria-invalid={to_string(:amount in @invalid)}
              />
              <.input
                field={@form[:term]}
                type="number"
                min="1"
                step="1"
                required
                label={field_label(:term)}
                aria-invalid={to_string(:term in @invalid)}
              />
              <.input
                field={@form[:sector_id]}
                type="select"
                label={field_label(:sector_id)}
                required
                prompt="—"
                aria-invalid={to_string(:sector_id in @invalid)}
                options={Enum.map(@sectors, &{&1.name, &1.id})}
              />
              <.input
                field={@form[:source_locale_code]}
                type="select"
                label={field_label(:source_locale_code)}
                options={
                  Enum.map(Kiva.Localization.supported_locales(), &{locale_native_name(&1), &1})
                }
              />
            </div>
            <.input
              :for={key <- LoanApplications.text_fields()}
              field={@form[key]}
              label={field_label(key)}
              type={if key in [:title, :short_description], do: "text", else: "textarea"}
              required={key in [:title, :borrower_story, :loan_use]}
              aria-invalid={to_string(key in @invalid)}
            />
            <p class="text-sm mb-4" id="risk-source">
              {risk_label(@form[:risk_summary_public].value)}
            </p>
            <div class="review-actions">
              <button id="save-draft" class="action" name="intent" value="save">
                {gettext("Save draft")}
              </button>
              <button id="submit-review" class="action primary" name="intent" value="submit">
                {gettext("Submit for staff review")}
              </button>
            </div>
          </.form>
        </div>
      <% end %>
    </Layouts.app>
    """
  end
end
