defmodule KivaWeb.PageController do
  use KivaWeb, :controller

  def home(conn, _params) do
    locale = conn.assigns[:locale] || "en"
    featured = Kiva.Lending.featured_loans(locale)
    render(conn, :home, page_title: "Home", featured: featured)
  end
end
