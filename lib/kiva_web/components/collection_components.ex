defmodule KivaWeb.CollectionComponents do
  @moduledoc "The same payment groups and totals in the workspace and the searchable list."
  use KivaWeb, :html

  attr :collections, :map, required: true
  attr :locale, :string, required: true
  attr :period, :atom, default: nil
  attr :q, :string, default: ""

  def collection_groups(assigns) do
    ~H"""
    <section class="application-work mt-4" id="partner-collections">
      <.dynamic_tag
        tag_name={if @period, do: "h1", else: "h2"}
        class="font-display font-semibold text-xl"
        id="collections-heading"
      >
        {gettext("Repayments due")} · {fmt_date(@collections.date, @locale)} UTC
      </.dynamic_tag>
      <nav class="review-actions mt-3" aria-labelledby="collections-heading">
        <.link
          :for={
            {period, label} <- [
              today: gettext("Due today"),
              overdue: gettext("Overdue"),
              future: gettext("Due later")
            ]
          }
          id={"collections-#{period}"}
          class={["action flex-col", (@period || :today) == period && "primary"]}
          navigate={is_nil(@period) && collection_path(period, @q)}
          patch={@period && collection_path(period, @q)}
          aria-current={@period == period && "page"}
        >
          <span>{label} · {num(@collections[period].count, @locale)}</span>
          <.payment_totals totals={@collections[period].totals} locale={@locale} />
        </.link>
      </nav>
    </section>
    """
  end

  defp collection_path(period, q), do: ~p"/partner/repayments?#{%{period: period, q: q}}"

  attr :totals, :map, required: true
  attr :locale, :string, required: true

  def payment_totals(assigns) do
    ~H"""
    <span :for={{currency, cents} <- Enum.sort(@totals)} class="tabular-nums">
      {money(cents, currency, @locale)}
    </span>
    """
  end
end
