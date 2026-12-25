# Kredo in screenshots

These 31 screens show the local demo on December 25, 2026. All people, loans,
portraits and payments are synthetic. No real money moves.

Follow one payment from [Rosa’s portal](#the-borrower) to the
[lender’s share](#my-impact). Or open the [team profile](#team-detail)
and compare the eight recent loans with the total for the whole team.

[Discover](#discover) · [Lender](#the-lender) · [Borrower](#the-borrower) ·
[Partner](#the-partner) · [Staff](#staff-and-admin) ·
[Languages](#five-languages) · [Developers](#developers)

## Discover

### Browse loans

Filter by status or sector. The cards show how much each borrower needs
and how much lenders have contributed.

![Loans with status filters, sector filters and four borrower cards](01-browse-loans.webp)

### Home

![Marta, Salma and Petrona on the English home page](02-home.webp)

### Help & FAQ

![The first answer explains how a loan reaches the borrower](03-help-and-faq.webp)

### A loan page

Compare three loans. Petrona has received funds and has a payment due.
Salma and Minh still need contributions.

![Petrona’s construction loan with two payments made and one overdue](04-loan-detail-construction-materials.webp)

![Salma needs another $500 for school uniform fabric](05-loan-detail-school-uniform-fabric.webp)

![Minh requests a direct loan for a grinder for his mill](06-loan-detail-grinder-mill.webp)

### Lending teams

![Team directory with member counts, total contributions and a Spanish language badge](07-lending-teams.webp)

### Team detail

Tejedoras Unidas Supporters has six members. They contributed **$17,600
across 135 distinct loans**. The list shows the eight most recent loans.
Each amount includes all contributions from this team to that loan.

The **ES** badge identifies the original Spanish text. Readers can request
an English translation of each message. [Open the full-size team profile](08-team-detail.webp).

![Tejedoras Unidas Supporters with loan totals and three Spanish posts on the message board](08-team-detail.webp)

## The lender

### From sign-in to confirmation

The sign-in page keeps Salma’s name, loan and amount in view. The lender
can then confirm a $25 contribution or cancel it.

![Sign-in page for Salma’s loan with $500 left to fund](28-lender-sign-in.webp)

![The lender can confirm or cancel a $25 contribution to Salma](29-lender-confirmation.webp)

### My impact

Rosa paid **$118.75**. Morgan’s share was **$28.13**. The portfolio reports
how much Morgan has received to date. Kredo has no wallet.

![Morgan’s portfolio with Rosa’s repayment under Latest change](09-lender-my-impact.webp)

### Money coming back

The solid line shows receipts. The dashed line shows the schedule.
Future payments are estimates.

![Chart of cumulative repayments with amounts due soon and amounts behind schedule](10-lender-money-coming-back.webp)

### Sectors you support

![Sector totals and the countries where Morgan has supported borrowers](11-lender-sectors-supported.webp)

### Loans you’ve touched

Morgan made two contributions to Rosa’s loan. The two rows show separate
shares of the same payment. The country view groups contributions together.

![Morgan’s two contributions to Rosa show shares of $25 and $3.13](12-lender-loans-touched.webp)

![The same portfolio grouped by country with totals lent and repaid](13-lender-loans-grouped-by-country.webp)

### Repayment schedule

![Rosa’s loan detail page shows one paid installment and seven scheduled installments](14-lender-repayment-schedule.webp)

### Notifications

![Morgan’s notices for full funding, release of funds and repayment](15-lender-notifications.webp)

## The borrower

Rosa sees the whole payment, the next due date and a message from a lender.
Compare the same record in English, German and Spanish. The Spanish page
marks the simulated machine translation as pending review.

![English portal with one of eight payments complete on Rosa’s second loan](16-borrower-portal-en.webp)

![German portal with the same loan, repayment progress and message](17-borrower-portal-de.webp)

![Spanish portal with the payment and a translation status badge](18-borrower-portal-es.webp)

## The partner

### Daily repayments

Ana can check amounts due today, overdue and due later. In this example,
she selects two receipts. The preview shows **$218.75** before she confirms.

![Partner workspace with repayment totals and Lucía’s application under staff review](25-partner-workspace.webp)

![Overdue installments of $118.75 for Rosa and $100 for Petrona](26-partner-repayments.webp)

![Payment preview with both receipts and the options to confirm or cancel](27-partner-preview.webp)

### Application correction

Staff asked Ana to list the quantities of clinic supplies. She can correct
Lucía’s original application and submit it for another review.

![Staff request above the original Spanish application with its amount, term and editable text](31-partner-correction.webp)

## Staff and admin

### Loan review

Before the correction, staff could read the Spanish application, inspect
the four translations and request a change.

![Lucía’s loan in the review queue with links to translations and a Request changes button](30-admin-review.webp)

### Distribution analytics

![Loans by status and country, amounts by sector and translation coverage](21-admin-operations.webp)

### Moderation and permissions

![A direct permission flagged for review above the audit timeline](22-admin-moderation-and-outliers.webp)

### Partners and trustees

![Partner and trustee directories with countries, status and suspension controls](23-admin-partners-and-trustees.webp)

## Five languages

The French home page and the Dutch version of Salma’s loan complement the
[three portal examples](#the-borrower).

![French home page with three loan cards](19-home-fr.webp)

![Salma’s loan in Dutch with local number formats](20-loan-detail-nl.webp)

## Developers

The GraphiQL explorer runs a query as the demo lender. The response includes
a loan title and status for each contribution.

![GraphiQL query for me.lendings and results from Morgan’s portfolio](24-developer-graphiql-lendings.webp)

## About the demo data

These images use the [local demo and optional 200 loans](../../README.md#generating-fake-data-at-any-scale).
The demo includes synthetic schedules that can predate a simulated release
of funds. The examples show different steps in the demo. Your dates,
amounts and loan states can vary.

[Three-minute walkthrough](../DEMO.md) · [Project README](../../README.md)
