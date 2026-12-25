# Kredo in three minutes

An AI-assisted engineering prototype directed by [@nuclearspike](https://github.com/nuclearspike). **Every person,
loan and payment shown is simulated.** Kredo is independent of Kiva and separate
from the KivaLens product. This is a guided demo of a local application, not a
live lending service.

## 1. Discover a loan (about one minute)

![Kredo's loan discovery interface with synthetic borrowers](screenshots/01-browse-loans.webp)

Start on **Loans**. Compare stories, countries, sectors and funding progress,
then open a listing. The loan-detail page brings translated content, repayment
information and a lending action into one view. This demonstrates domain
modeling and a data-driven interface; it does not promise repayment or process
real funds.

Follow [Salma’s loan through sign-in and confirmation](screenshots/README.md#from-sign-in-to-confirmation).
Then open [Tejedoras Unidas Supporters](screenshots/README.md#team-detail).
Compare the total for all 135 loans with the eight most recent loans.

## 2. Change perspective and language (about one minute)

![Synthetic borrower's portal in German](screenshots/17-borrower-portal-de.webp)

The same application presents different work to borrowers, lenders, partners
and staff. A borrower sees their loans and incoming messages; a lender sees
portfolio activity. English, German, Spanish, French and Dutch are included.
Use the language menu to change the interface; the demo content is generated,
and translations have not been certified by native speakers.

Compare the same loan across three accounts after a repayment.

1. Open the borrower portal. Check the release date and next payment. A plan alone creates no payment obligation.
2. As the partner, open **Due today** or **Overdue**. Use **Record repayment** for one receipt. **Due later** shows future dates.
3. As the lender, open **My impact**. Select the loan under **Latest change**. Compare the payment with the borrower portal. The lender sees their own share. The total repaid does not establish a spendable balance.

In the [borrower portal](screenshots/16-borrower-portal-en.webp), Rosa sees a
$118.75 payment. In [My impact](screenshots/09-lender-my-impact.webp), Morgan
sees a $28.13 share of that payment.

Use the [partner workspace](screenshots/README.md#daily-repayments) to record daily repayments.

1. Check each group and its total. Open a group and search for a borrower or loan.
2. Use **Add receipt** for each payment you received. Only select a whole page if you received every payment on that page.
3. Select **Preview payments**. Check the borrowers, amounts and dates. **Cancel** keeps your choices.
4. Select **Confirm payments**. To test a conflict, record one of the same payments in another tab before this step.
5. Check the accepted count and any old receipts. Remove a stale receipt before you select a different installment for that loan.

Compare the [staff review](screenshots/30-admin-review.webp) with the
[partner’s correction form](screenshots/31-partner-correction.webp).
Use the same loan for each step.

1. As the partner, submit a draft. As admin, request a source change with a reason.
2. As the partner, open **Correct application**, edit the title and submit. The borrower portal shows the next actor.
3. As admin, select **Review these translations**. Compare Spanish with the original. Reject it with a reason.
4. Correct the Spanish text. Select **Submit revision**. Review all four translations and publish the same loan.

## 3. Inspect the engineering (about one minute)

![Developer explorer querying the synthetic lender's loans](screenshots/24-developer-graphiql-lendings.webp)

Developers can inspect REST and GraphQL interfaces. Registered commands share
permission checks and audit recording; the assistant's command flow uses
preview and confirmation. The optional model backend is separate from that
command boundary. With no model configured, the assistant labels its scripted
offline mode.

Look at [`Kiva.Commands`](../lib/kiva/commands.ex),
[API compatibility tests](../test/kiva_web/kiva_v1/rest_test.exs) and the
[actor-journey audit](storytime/SYNTHESIS_five_actor_audit_2026-08-12.md).
See the [December checks](../README.md#december-25-verification) for tests of these workflows.

## Run the local walkthrough

Follow the [README setup](../README.md#running-it). For the full gallery dataset,
[add the optional 200 loans](../README.md#generating-fake-data-at-any-scale)
to a fresh demo database. Visit `http://localhost:4100`. Keep the service on localhost.

- Start as a visitor. Open **Loans** and choose a borrower.
- Choose **Support** in the drawer or **Lend to** on the full page.
- Select **Lender** on the sign-in page. Check the same borrower, loan and available amount. Sign-in alone creates no contribution.
- Choose **Lend now** to review the amount. Select **Cancel** to leave the loan unchanged.
- Use **Back to results** after a search. On small screens, open **Explore** for **My impact**.
- Sign out before you try another role. Each demo button uses a seeded account. The public demo password is `password`.
- Use **Developers** for API documentation and the explorer. No real lender
  account, payment method or hosted AI subscription is needed for the basic demo.

The seeded database is a demonstration world. Do not enter client data,
real financial information or reusable credentials. Do not run `mix ecto.reset`
on an existing database to recover a failed demo: it drops data. Keep an existing
installation intact and use a separate local checkout/database for experiments.
If setup is unavailable, this walkthrough and the [31-screen gallery](screenshots/README.md)
remain usable without signing in.

## Evidence and limits

The December 25, 2026 screenshots show a local demo with synthetic records.
The [October release record](RELEASE-READINESS.md) covers the public source.
The [current limits](../README.md#known-limits) apply to the demo.

[Back to the project](../README.md) · [Portfolio case study](PORTFOLIO.md)
