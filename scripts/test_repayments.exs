# Local release check. Start a loopback endpoint against an isolated test transaction.
unless Mix.env() == :test, do: raise("Use MIX_ENV=test")

alias Ecto.Adapters.SQL.Sandbox
alias Kiva.{Accounts, CollectionFixtures, LendingFixtures, Localization, Repo}
alias KivaWeb.Endpoint

config = Application.fetch_env!(:kiva, Endpoint)

Application.put_env(
  :kiva,
  Endpoint,
  Keyword.merge(config, server: true, http: [ip: {127, 0, 0, 1}, port: 0])
)

{:ok, _} = Application.ensure_all_started(:kiva)
Logger.configure(level: :warning)
{:ok, {_, port}} = Endpoint.server_info(:http)
Sandbox.mode(Repo, :manual)
owner = Sandbox.start_owner!(Repo, shared: true)

try do
  for code <- Localization.supported_locales() do
    Repo.insert!(%Localization.Locale{code: code, english_name: code, native_name: code},
      on_conflict: :nothing
    )
  end

  base = LendingFixtures.loan_fixture()

  {:ok, actor} =
    Accounts.register_user(%{
      email: "partner@kredo.test",
      role: "partner",
      password: "password",
      default_locale_code: "de"
    })

  Accounts.set_managed_partner(actor, base.partner.id)

  CollectionFixtures.collection_loans(base, 1992, prefix: "taller")
  CollectionFixtures.collection_loans(base, 2, days: -36, term: 2, prefix: "atelier")
  CollectionFixtures.collection_loans(base, 2, days: 21, prefix: "futuro")

  {_, 0} =
    System.cmd("node", ["test/browser/repayments.mjs", to_string(port)],
      into: IO.stream(:stdio, :line)
    )
after
  Sandbox.stop_owner(owner)
end
