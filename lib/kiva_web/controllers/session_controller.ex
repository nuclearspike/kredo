defmodule KivaWeb.SessionController do
  use KivaWeb, :controller

  alias Kiva.{Accounts, Lending}
  alias KivaWeb.{LoanReturn, UserAuth}

  def new(conn, params), do: sign_in_form(conn, params, "", nil)

  def create(conn, %{"user" => %{"email" => email, "password" => password}} = params) do
    case Accounts.get_user_by_email_and_password(email, password) do
      nil ->
        conn
        |> put_status(:unauthorized)
        |> sign_in_form(params, email, gettext("Invalid email or password"))

      user ->
        UserAuth.log_in_user(conn, user, params)
    end
  end

  defp sign_in_form(conn, params, email, error) do
    slug = LoanReturn.slug(params)
    opts = LoanReturn.options(params)
    profile = slug && Lending.get_localized_loan(slug, conn.assigns.locale)

    render(conn, :new,
      page_title: gettext("Sign in"),
      profile: profile,
      unavailable: Map.has_key?(params, "loan") && is_nil(profile),
      login_path: LoanReturn.login_path(slug, opts),
      back_path:
        if(profile,
          do: LoanReturn.loan_path(profile.loan.slug, opts),
          else: LoanReturn.results_path(opts)
        ),
      form: Phoenix.Component.to_form(%{"email" => email}, as: :user),
      demo_form: Phoenix.Component.to_form(%{"password" => "password"}, as: :user),
      error_message: error
    )
  end

  def delete(conn, _params) do
    conn
    |> put_flash(:info, "You have been logged out.")
    |> UserAuth.log_out_user()
  end
end
