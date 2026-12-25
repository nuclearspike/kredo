defmodule KivaWeb.LocaleController do
  use KivaWeb, :controller

  alias Kiva.{Accounts, Localization}
  alias KivaWeb.LoanReturn

  @doc """
  Globe-dropdown handler. Sets the session locale and (if logged in) persists it
  as the user's default, then returns to the referring page.
  """
  def update(conn, %{"locale" => locale}) do
    locale = Localization.normalize(locale)

    if user = conn.assigns[:current_user] do
      Accounts.update_user_locale(user, locale)
    end

    back =
      case get_req_header(conn, "referer") do
        [ref | _] -> return_path(URI.parse(ref))
        _ -> "/"
      end

    conn
    |> put_session(:locale, locale)
    |> redirect(to: back)
  end

  # Keep the choice when the visitor changes language. Never copy an
  # arbitrary query (in particular its old locale) onto the next request.
  defp return_path(%URI{path: path, query: query}) do
    params = URI.decode_query(query || "")
    opts = LoanReturn.options(params)

    case path do
      "/login" -> LoanReturn.login_path(LoanReturn.slug(params), opts)
      "/loans" -> LoanReturn.results_path(opts)
      "/loans/" <> slug -> LoanReturn.loan_path(URI.decode(slug), opts)
      nil -> ~p"/"
      "//" <> _ -> ~p"/"
      _ -> path
    end
  end
end
