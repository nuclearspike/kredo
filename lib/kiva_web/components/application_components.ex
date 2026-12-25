defmodule KivaWeb.ApplicationComponents do
  @moduledoc "Shared application wording, fields and review navigation."
  use KivaWeb, :html
  alias Kiva.LoanApplications

  def field_label(:borrower_id), do: gettext("Borrower")
  def field_label(:amount), do: gettext("Amount") <> " (USD)"
  def field_label(:term), do: gettext("Term") <> " (" <> gettext("months") <> ")"
  def field_label(:sector_id), do: gettext("Sector")
  def field_label(:source_locale_code), do: gettext("Source language")
  def field_label(:title), do: gettext("Title")
  def field_label(:short_description), do: gettext("Short description")
  def field_label(:borrower_story), do: gettext("Borrower story")
  def field_label(:loan_use), do: gettext("How the loan will be used")
  def field_label(:repayment_summary), do: gettext("Repayment summary")
  def field_label(:risk_summary_public), do: gettext("Public risk summary")

  def assignee(user), do: gettext("Assigned to %{name}", name: user.display_name || user.email)

  def risk_label(value) do
    if LoanApplications.placeholder?(value),
      do: gettext("Demo placeholder. The partner has not provided a risk assessment."),
      else: gettext("Partner assessment")
  end

  def application_status("changes_requested"), do: gettext("Change requested")
  def application_status("draft"), do: gettext("Draft")
  def application_status(_), do: gettext("Staff review")

  defp decision(status) when status in ["approved", "published"], do: gettext("Approved")
  defp decision("rejected"), do: gettext("Change requested")
  defp decision(_), do: gettext("Ready for review")

  defp toggle_form(id) do
    JS.toggle(to: "##{id}") |> JS.toggle_attribute({"aria-expanded", "true", "false"})
  end

  defp change_request(assigns) do
    assigns = assign(assigns, form: to_form(%{"reason" => ""}, as: :request, id: assigns.id))

    ~H"""
    <.form
      for={@form}
      id={@id}
      class="hidden mt-4"
      phx-submit={@event}
      phx-value-id={@target}
      phx-value-version={@version}
    >
      <p :if={@owner} class="font-medium">{assignee(@owner)}</p>
      <.input
        type="textarea"
        field={@form[:reason]}
        label={gettext("Reason for the change")}
        rows="2"
        required
      />
      <button class="action primary">{@submit}</button>
    </.form>
    """
  end

  defp history(assigns) do
    ~H"""
    <details :if={@entries != []} class="mt-3 text-sm">
      <summary class="py-2 cursor-pointer font-semibold">{gettext("Correction history")}</summary>
      <div
        :for={c <- Enum.sort_by(@entries, & &1.id, :desc)}
        class="border-l-2 border-base-300 pl-3 mb-4"
      >
        <p class="font-medium">
          {gettext("Revision %{number}", number: c.review_round)} · {fmt_datetime(
            c.inserted_at,
            @locale
          )} UTC
        </p>
        <p :if={c.assignee}>{assignee(c.assignee)}</p>
        <p class="whitespace-pre-wrap">{c.reason}</p>
        <div class="grid gap-3 md:grid-cols-2">
          <div :for={snapshot <- Enum.reject([c.original, c.rejected], &is_nil/1)}>
            <strong>{locale_native_name(snapshot["locale_code"])}</strong>
            <dl>
              <div
                :for={k <- LoanApplications.text_fields()}
                :if={snapshot[to_string(k)]}
                class="mt-2"
              >
                <dt class="font-medium">{field_label(k)}</dt>
                <dd lang={snapshot["locale_code"]} class="whitespace-pre-line">
                  {snapshot[to_string(k)]}
                </dd>
              </div>
            </dl>
          </div>
        </div>
      </div>
    </details>
    """
  end

  def review_nav(assigns) do
    ~H"""
    <div id={"#{@name}-nav"} class="my-3">
      <p class="font-medium" aria-live="polite">
        {gettext("Page %{page} of %{pages} · %{total} total",
          page: @page.page,
          pages: @page.pages,
          total: @page.total
        )}
      </p>
      <p :if={@page.oldest} class="text-sm text-base-content/75">
        {gettext("Oldest request · %{date} UTC", date: fmt_datetime(@page.oldest, @locale))}
      </p>
      <div :if={@page.pages > 1} class="review-actions mt-2">
        <button
          :for={
            {key, label, n} <- [
              {"first", gettext("First page"), 1},
              {"prev", gettext("Prev"), @page.page - 1},
              {"next", gettext("Next"), @page.page + 1},
              {"last", gettext("Last page"), @page.pages}
            ]
          }
          id={"#{@name}-#{key}"}
          class="action"
          phx-click="review_page"
          phx-value-queue={@name}
          phx-value-page={n}
          disabled={n < 1 or n == @page.page or n > @page.pages}
        >
          {label}
        </button>
      </div>
    </div>
    """
  end

  def application(assigns) do
    assigns =
      assign(assigns,
        loan: assigns.item.loan,
        detail: assigns.item.detail,
        src: assigns.item.detail.source
      )

    ~H"""
    <article id={@id} class="review-card">
      <p class="text-sm font-semibold text-secondary">
        {gettext("Review the application")} · {gettext("Revision %{number}",
          number: @loan.review_round
        )}
      </p>
      <h3 class="text-xl font-display font-semibold mt-1">{@item.borrower_name} · {@item.title}</h3>
      <p>
        {@item.sector_name} · {money(@loan.loan_amount_cents, @loan.currency_code, @locale)} · {@loan.repayment_term_months} {gettext(
          "months"
        )}
      </p>
      <p :if={@src} class="mt-2 text-sm">
        {gettext("Source language")} · {locale_native_name(@src.locale_code)}
      </p>
      <details open class="mt-2 text-sm">
        <summary class="cursor-pointer font-semibold py-2">{gettext("Review details")}</summary>
        <dl :if={@src} class="grid gap-3 md:grid-cols-2">
          <div :for={k <- LoanApplications.text_fields() -- [:title]} :if={Map.get(@src, k)}>
            <dt class="font-medium text-base-content/70">{field_label(k)}</dt>
            <dd :if={k == :risk_summary_public} class="font-semibold">
              {risk_label(@src.risk_summary_public)}
            </dd>
            <dd
              :if={
                k != :risk_summary_public or !LoanApplications.placeholder?(@src.risk_summary_public)
              }
              lang={@src.locale_code}
              class="whitespace-pre-line"
            >
              {Map.get(@src, k)}
            </dd>
          </div>
        </dl>
        <p :if={@detail.missing != []} class="mt-1 font-medium">
          {gettext("Missing")} · {Enum.map_join(
            LoanApplications.missing_fields(@loan),
            ", ",
            &field_label/1
          )}
        </p>
      </details>
      <.history entries={@loan.corrections} locale={@locale} />
      <ul class="flex flex-wrap gap-x-4 gap-y-1 text-sm border-t border-base-200 pt-3 mt-3">
        <li :for={t <- @detail.translations} :if={!t.is_source}>
          <span class="font-semibold">{locale_native_name(t.locale)}</span> · {decision(t.status)}
        </li>
      </ul>
      <button
        :if={@detail.pending != []}
        id={"translations-#{@loan.id}"}
        class="link link-primary font-medium text-left py-3"
        phx-click={JS.push("filter_translations") |> JS.focus(to: "#translation-queue")}
        phx-value-loan={@loan.id}
      >
        {gettext("Review these translations")} <.icon name="hero-arrow-down" class="size-4" />
      </button>
      <div class="review-actions mt-2">
        <button
          id={"publish-#{@loan.id}"}
          class={["action", @detail.pending == [] && "primary"]}
          phx-click="approve_loan"
          phx-value-id={@loan.id}
          phx-value-round={@loan.review_round}
        >
          {gettext("Approve & publish")}
        </button>
        <button
          class="action"
          phx-click={toggle_form("request-#{@loan.id}")}
          aria-expanded="false"
          aria-controls={"request-#{@loan.id}"}
        >
          {gettext("Request changes")}
        </button>
      </div>
      <.change_request
        id={"request-#{@loan.id}"}
        target={@loan.id}
        version={@loan.review_round}
        event="request_changes"
        owner={@loan.submitted_by}
        submit={gettext("Send back to partner")}
      />
    </article>
    """
  end

  def translation(assigns) do
    t = assigns.item
    editable = t.task && t.task.assignee_id == assigns.actor.id
    revision = Map.new(LoanApplications.text_fields(), &{to_string(&1), Map.get(t.row, &1)})

    assigns =
      assign(assigns,
        t: t,
        editable: editable,
        form: to_form(revision, as: :revision, id: "edit-#{t.lc_id}")
      )

    ~H"""
    <article id={@id} class="review-card">
      <%= if @t.loan do %>
        <p class="text-sm font-semibold text-secondary">
          {if @t.task,
            do: gettext("Correct the translation"),
            else: gettext("Compare the translation")} · {locale_native_name(@t.locale)} · {gettext(
            "Revision %{number}",
            number: @t.row.version
          )}
        </p>
        <h3 class="font-display font-semibold text-xl mt-1">
          {Kiva.Lending.loan_identity(@t.loan, @locale).borrower_name} · {@t.original &&
            @t.original.title}
        </h3>
        <p :if={@t.status == "machine"} class="text-sm font-medium">
          {gettext("machine · review pending")}
        </p>
        <p class="text-sm">
          {money(@t.loan.loan_amount_cents, @t.loan.currency_code, @locale)} · {@t.loan.repayment_term_months} {gettext(
            "months"
          )}
        </p>
        <div :if={@t.task} class="my-3 bg-base-200 rounded-xl p-3">
          <p :if={@t.task.assignee} class="font-semibold">{assignee(@t.task.assignee)}</p>
          <p class="whitespace-pre-wrap">{@t.task.reason}</p>
        </div>
        <.form
          :if={@t.original}
          for={@form}
          id={"revision-#{@t.lc_id}"}
          phx-submit="revise_tx"
          phx-value-id={@t.lc_id}
          phx-value-version={@t.row.version}
        >
          <div
            :for={k <- LoanApplications.text_fields()}
            :if={Map.get(@t.original, k) || Map.get(@t.row, k)}
            class="grid gap-2 md:gap-x-5 md:grid-cols-2 border-t border-base-200 py-3 mt-2 text-sm"
          >
            <h4 class="font-semibold md:col-span-2">{field_label(k)}</h4>
            <div>
              <p class="text-base-content/70">
                {gettext("Original")} · {locale_native_name(@t.original.locale_code)}
              </p>
              <p lang={@t.original.locale_code} class="whitespace-pre-line">
                {Map.get(@t.original, k)}
              </p>
            </div>
            <div :if={!@editable}>
              <p class="text-base-content/70">
                {gettext("Translation")} · {locale_native_name(@t.locale)}
              </p>
              <p lang={@t.locale} class="whitespace-pre-wrap">{Map.get(@t.row, k)}</p>
            </div>
            <.input
              :if={@editable}
              type="textarea"
              field={@form[k]}
              lang={@t.locale}
              rows="2"
              readonly={
                k == :risk_summary_public and
                  LoanApplications.placeholder?(@t.original.risk_summary_public)
              }
              required={not is_nil(Map.get(@t.original, k))}
              label={"#{field_label(k)} · #{locale_native_name(@t.locale)}"}
            />
          </div>
          <button :if={@editable} class="action primary">{gettext("Submit revision")}</button>
        </.form>
        <.history entries={@t.history} locale={@locale} />
      <% else %>
        <h3 class="font-semibold">
          {status_label(@t.entity_type)} · {locale_native_name(@t.locale)}
        </h3>
        <p class="whitespace-pre-wrap my-2" lang={@t.locale}>{@t.snippet}</p>
      <% end %>
      <div :if={!@t.task} class="review-actions mt-3">
        <button
          :if={@t.status != "rejected"}
          class="action primary"
          phx-click="approve_tx"
          phx-value-type={@t.entity_type}
          phx-value-id={@t.lc_id}
          phx-value-version={@t.row.version}
        >
          {gettext("Approve")}
        </button>
        <button
          :if={@t.loan}
          class="action"
          aria-expanded="false"
          aria-controls={"reject-#{@t.lc_id}"}
          phx-click={toggle_form("reject-#{@t.lc_id}")}
        >
          {gettext("Reject")}
        </button>
        <button
          :if={!@t.loan}
          class="action"
          phx-click="reject_other"
          phx-value-type={@t.entity_type}
          phx-value-id={@t.lc_id}
          phx-value-version={@t.row.version}
        >
          {gettext("Reject")}
        </button>
      </div>
      <.change_request
        :if={@t.loan && !@t.task}
        id={"reject-#{@t.lc_id}"}
        target={@t.lc_id}
        version={@t.row.version}
        event="reject_tx"
        owner={@actor}
        submit={gettext("Reject and correct it myself")}
      />
    </article>
    """
  end
end
