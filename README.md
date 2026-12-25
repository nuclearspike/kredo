# Kredo

**A microlending demo in five languages, built with AI and directed by [@nuclearspike](https://github.com/nuclearspike).**

What should four people see when a borrower makes her last payment?

In [one Kredo test](test/kiva_web/live/shared_loan_facts_test.exs), Rosa makes
the final $50 payment on a $100 loan. Her partner records it once. Rosa sees
**No quedan pagos** (no payments remain). One lender sees a $37.50 share of
that payment. The other sees $12.50. A second browser tab cannot record the
same payment twice.

Kredo runs locally with Elixir, Phoenix LiveView and PostgreSQL. It uses
synthetic people, loans and payments. This independent experiment has no
affiliation with Kiva Microfunds. It is separate from KivaLens.

[Three-minute demo](docs/DEMO.md) · [Screenshots](docs/screenshots/README.md) · [Run locally](#running-it) ·
[What changed](#what-changed-in-december) · [Project hours](#the-experiment) ·
[Known limits](#known-limits) · [License](#license)

## The experiment

**About 25 hours of active session time through the December 25, 2026 merge.**
The [August estimate](https://github.com/nuclearspike/kredo/commit/661de5dfd44710b1ff28bb4465b095131ea020e4)
covered the first 15.8 hours. Later work added about 9.2 hours.

| Period in 2026 | Work | Approx. hours |
|---|---|---:|
| June 27 – July 28 | First prototype, five languages, APIs and demo data | 8.6 |
| August 10–12 | Kredo name, publication work and five role audits | 7.2 |
| August 12, after the estimate | Repayment schedules, API performance and screenshot gallery | 5.0 |
| October | Review, demo, case study and public source release | 1.1 |
| December 14–25 | Loan corrections, contributions, repayments, audit records and merge checks | 3.1 |
| **Total** | **Through [`f92ba1a`](https://github.com/nuclearspike/kredo/commit/f92ba1a9d711e0ce6dcf8046b9fbe5abc196a856)** | **25** |

The first two rows retain the original Claude Code estimate. The later rows
use timestamps from available Kredo sessions in Claude Code and Codex.
Each session contributes the time between events up to 30 minutes apart.
Concurrent sessions count once. This measure includes agent work. It excludes
time away from the sessions and this README update. The logs stay private.

I made the product and design decisions. AI agents wrote
the code, demo content, tests and audits. After the first build, I used the
[role audits](docs/storytime/README.md) to check whether each person could
complete a task across several screens.

## What changed in December

The [August audits](docs/storytime/SYNTHESIS_five_actor_audit_2026-08-12.md)
found 18 high-severity gaps when 309 tests passed. The December work followed
a loan across accounts, with particular attention to what happens after a
mistake, a retry or a change in another tab.

| Who | What they can do now | Evidence |
|---|---|---|
| Partner and staff | Correct the same application, compare a translation with its source and retain the review history. The borrower can see who acts next without access to private notes. | [Application tests](test/kiva_web/live/application_correction_live_test.exs) |
| Visitor | Choose a loan before sign-in. A lender returns to that loan with the search, language and valid amount intact. Sign-in alone creates no contribution. | [Return tests](test/kiva_web/live/loan_sign_in_test.exs) |
| Lender | Confirm an exact amount. If only $25 remains, Kredo rejects a $100 request and asks for a new choice. A checkout retry cannot duplicate a contribution. | [Contribution tests](test/kiva/contribution_test.exs) |
| Partner | Separate overdue, current and future installments. Select receipts across pages, preview the total and retry only the receipts that need attention. | [Receipt tests](test/kiva_web/live/daily_repayments_live_test.exs) |
| Borrower and lenders | Check the same repayment from separate accounts. The borrower sees the next amount due or the end of the loan. Each lender sees their own share. | [Repayment tests](test/kiva_web/live/shared_loan_facts_test.exs) |
| Team visitor | See the team’s original name and posts when English is unavailable. Check the total number of distinct loans and the amounts for the eight most recent loans. | [Team tests](test/kiva/teams_test.exs) · [Browser test](test/browser/teams.mjs) |
| Auditor | Trace the history of a loan even when an optional field contains a value that JSON cannot represent. | [Audit tests](test/kiva/provenance_test.exs) |

### December 25 verification

[GitHub CI passed for the December merge](https://github.com/nuclearspike/kredo/actions/runs/51749025083).
With the team regressions, the local suite passed **378 tests**, up from 320 at the
[October release](docs/RELEASE-READINESS.md). One [batch test](test/kiva/daily_repayments_test.exs)
confirmed **1,992 receipts** in a single operation. A separate
[browser test](test/browser/repayments.mjs) checked cancellation, two tabs,
partial success and retry. It checked 11 control groups in German at two widths,
1,160 pixels with standard text and 320 pixels with 125% text.

[![Kredo home page with loan cards for three borrowers](docs/screenshots/02-home.webp)](docs/screenshots/README.md)

The [31-screen gallery](docs/screenshots/README.md) shows the December 25 demo.
See the [team profile](docs/screenshots/README.md#team-detail), compare
[Rosa’s payment](docs/screenshots/README.md#the-borrower) with
[the lender’s share](docs/screenshots/README.md#my-impact), or follow
[a partner’s daily repayments](docs/screenshots/README.md#daily-repayments).

## What it actually does

1. A field partner registers a borrower and drafts a loan. The workspace can
   reuse facts from earlier loans.
2. Staff review the original text and the four translations. Publication
   requires approval in all five languages.
3. Lenders choose amounts in $25 increments. They can support one loan, use
   a basket or give a team credit for a contribution.
4. The partner releases the funds. A schedule alone creates no payment
   obligation. The borrower sees the next installment once repayment starts.
5. The partner records receipts. Kredo updates the loan and sends notices to
   the borrower and lenders in their own languages. **My impact** shows
   cumulative repayments. Kredo has no wallet or balance available to lend again.

### Shared rules

- **Languages.** Kredo supports English, Spanish, German, French and Dutch.
  The interface identifies content that falls back to English.
- **Commands.** The interface and the assistant share
  [`Kiva.Commands`](lib/kiva/commands.ex). It checks the role, inputs and
  eligibility, then records the result. The assistant previews a proposed
  change and waits for confirmation.
- **Trust.** Loan pages show trustee endorsements. Staff can inspect the sources,
  translations and approvals behind a listing. The audit records distinguish
  synthetic history from events that occur in the app.
- **Teams.** Lenders can share posts and request translations on team boards.
- **Developers.** The portal provides API keys, OAuth applications and
  documentation for each interface.

## API surfaces

The compatibility layer implements selected parts of Kiva’s public APIs.
KivaLens served as the reference client. The v2 interfaces use a separate
design. See the [compatibility guide](docs/kiva_api_compatibility.md) for coverage.

| Interface | Path | Coverage |
|---|---|---|
| Legacy REST v1 | `/v1/*.json` | Loan search, details, lenders, journals, partners, teams and `my/*` |
| Modern GraphQL | `/graphql` | Kiva-style `lend`, `my` and shop queries |
| OAuth2 | `/oauth/authorize`, `/oauth/token` | Client authorization and token exchange |
| Platform v2 | `/api/v2`, `/api/graphql` | Kredo REST and GraphQL with API keys |

## Performance at scale

The [August benchmark](https://github.com/nuclearspike/kredo/commit/36cbb482ae6ffa3bc6f27c4821bd782d94d7660c)
used a production build and local PostgreSQL on one laptop. The database
held **1,100,205 loans**, 5,501,015 localized rows and 1,375,081 contributions.

| Request | Median time |
|---|---:|
| `GET /v1/loans/search.json?per_page=100` with the exact total | 38 ms |
| Same request without the count, for comparison | 11 ms |
| `GET /v1/loans/{id}.json` | 2.7 ms |
| `GET /api/v2/loans` | 3.6 ms |

The legacy API requires an exact count on every page. The first page took
313 ms before an index supported the default sort. The index cut that to
78 ms. Two more changes cut the median to 38 ms.

- `count(*)` let PostgreSQL use the 8 MB status index. The old `count(id)`
  needed a 70 MB index that also contained the ID.
- The bulk loader now runs `VACUUM` after `COPY`. PostgreSQL can skip page
  reads when the visibility map marks all rows on a page as visible.

The [December work log](IMPLEMENTATION_LOG.md) also records a test with
677,769 items in the translation queue. The first page took 10,123 ms before
the query and index changes and 313 ms after them. These figures describe
specific local runs.

## Running it

Use Elixir 1.19, Erlang/OTP 28, PostgreSQL and Node.js 24 for the local demo.
Keep the development server on localhost. Use a separate demo database and
synthetic data only.

For a new installation, run these commands from the repository root.

```bash
mix setup
mix phx.server
```

Open <http://localhost:4100>. The default database connection uses the
PostgreSQL socket in `/tmp` and the current user. For TCP, set `PGHOST`,
`PGPORT`, `PGUSER` and `PGPASSWORD` for both commands.

If you already have a demo database, make a backup first. Apply the new
migrations with `mix ecto.migrate`. A database reset deletes your data.

### Sign in

Choose a demo account on the sign-in page. All four accounts use the public
password `password`.

| Role | Email | First screen |
|---|---|---|
| Borrower | `borrower@kredo.test` | `/portal` with the current loan and payment history |
| Lender | `lender@kredo.test` | The selected loan or `/loans`. **My impact** opens `/portfolio`. |
| Partner | `partner@kredo.test` | `/partner` with applications and payments due |
| Admin | `admin@kredo.test` | `/admin` with loan and translation reviews |

Use the globe menu to change the language. Follow the
[local walkthrough](docs/DEMO.md#run-the-local-walkthrough) to try each role.

### Tests

Run the application tests with `mix test`. The tests use a separate database
and disable the real model. The project also provides two local checks.

| Command | What it checks |
|---|---|
| `mix precommit` | Compilation with warnings as errors, unused dependencies, code format and tests |
| `mix test.repayments` | The partner’s browser workflow and control layout at two widths |

The browser check requires Node.js, the `playwright` package and Chromium.
Set `CHROMIUM_PATH` if you use a separate Chromium executable. The check
starts a local server and uses an isolated test transaction.

### Generating fake data at any scale

A fresh `mix setup` creates three loans. To add the 200 loans, contributions
and team posts used in the gallery, run this command once on a fresh demo
database after setup.

```bash
mix run priv/repo/seeds_loans.exs
```

With the expanded demo open on localhost, run `node test/browser/teams.mjs`
to check the team profile at three widths. The test uses the same browser
tools as the repayment check.

For larger datasets, the [data generator](scripts/loan_gen/README.md) uses 208 templates and
needs no API key. It reads the current database IDs and writes CSV files
to `scripts/loan_gen/csv/`. Git ignores these files.

The loaders add records to the database. Check the `KREDO_DB` target before
use. The default is `kiva_dev`. Run the scripts after `mix setup`.

```bash
# Add 250,000 loans and 50,000 lenders with schedules, updates and notifications
python3 scripts/loan_gen/build_csv.py --loans 250000 --users 50000
scripts/loan_gen/load.sh

# Optionally add one million historical loans with localized text
python3 scripts/loan_gen/build_1m.py --count 1000000
scripts/loan_gen/load_1m.sh
```

### Optional AI assistant

The assistant uses an offline script unless you configure a model.
**Ask Mode** queries GraphQL with the current user’s permissions.
**Command Mode** previews a registered command. The user must confirm the
change before Kredo executes it.

| Variable | Purpose |
|---|---|
| `KIVA_LLM_ENDPOINT` | Chat completions URL. The local default is `http://127.0.0.1:1234/v1/chat/completions`. |
| `OPENAI_MODEL` | Model ID. The default is `gpt-4o-mini`. |
| `OPENAI_API_KEY` | OpenAI credential. Without an explicit endpoint, this selects the OpenAI API. |
| `LLM_API_TOKEN` or `LLM_API_TOKEN_FILE` | Token or token file for a custom endpoint |

## Known limits

- **Demo funds only.** Kredo has no payment processor, account ledger,
  bank reconciliation or exchange loss calculation.
- **Local use only.** Public demo passwords, simplified OAuth and absent
  rate limits make the development server unsuitable for public access.
- **Simulated services.** Translation uses glossary substitutions.
  Moderation and blockchain attestations also use demo implementations.
- **Partial verification.** The browser checks cover specific workflows.
  The project lacks a full accessibility audit and multi-machine load tests.
  The lender dashboard still exceeds its performance target at scale.

## How it is built

| Directory | What to inspect |
|---|---|
| [`lib/kiva/`](lib/kiva/) | Commands, eligibility, loans, translations, notices and audit events |
| [`lib/kiva_web/`](lib/kiva_web/) | Phoenix LiveView pages, components, GraphQL, REST and authorization |
| [`priv/repo/`](priv/repo/) | Ecto migrations, demo accounts and loan data |
| [`test/`](test/) | Domain, API, LiveView and browser tests |

The internal modules retain the names `Kiva.*` and `KivaWeb.*`.
The [original plans](docs/prd/) also use an earlier project name.

### Project history

- [Five role audits](docs/storytime/README.md) and their
  [synthesis](docs/storytime/SYNTHESIS_five_actor_audit_2026-08-12.md)
  document the August prototype. The audits proposed 39 improvements.
- The [portfolio case study](docs/PORTFOLIO.md) and
  [source release record](docs/RELEASE-READINESS.md) describe the October release.
- The [implementation log](IMPLEMENTATION_LOG.md) links the December changes
  to their tests. The public [design contracts](docs/fractalflow/) predate
  those changes.

## License

[PolyForm Noncommercial 1.0.0](LICENSE), plus one additional grant:

- **Anyone** may read, run, modify, and share this for any **noncommercial**
  purpose — study, hobby projects, and use by nonprofits, schools, and research
  or government institutions. Running it on your own laptop, which is what the
  setup instructions above are for, is squarely within that.
- **No commercial use** is licensed to any individual, company, or organization,
  with a single exception —
- **Kiva Microfunds** may use it commercially, perpetually, for free.

### If you're from Kiva

This was built as an experiment, not a pitch, and there is no relationship
between it and you. But if any of it is useful — the compatibility layer, the
localization model, the generator, or the whole thing — it's yours. The license
already grants you full commercial rights automatically, with nothing to sign.
If you'd rather own it outright than hold a license to it, I'll assign the
copyright and hand over the repository at no charge; open an issue or get in
touch.

All demo content (stories, translations, portraits) is AI-generated and depicts
no real person.
