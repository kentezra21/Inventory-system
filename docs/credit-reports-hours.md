# Credit sales, company information, reports and worker hours (Pro)

Four NK Flow Pro features. On Basic they show **Pay more to unlock**, and the
server answers 403 `plan_feature`. In the console they're switches under
**Plan & billing**, like the other Pro features.

| Feature (console key) | Where |
|---|---|
| Credit sales (`credit_sales`) | POS checkout and the **Credit** button on the till; Inventory → Insights → **Credit** |
| Company information (`company_info`) | Inventory → settings → **Company information** |
| Weekly & monthly reports (`period_reports`) | Inventory → Insights → **Reports** |
| Worker hours (`staff_hours`) | The clock button on the till and in Inventory; Inventory → Insights → **Hours** |

## Credit sales

At checkout, choose **Credit**. Enter what the customer pays now in cash (or
nothing), and the customer's **name and phone number**, which are required
because they owe the money. The rest is owed.

A credit sale is:

| Status | When |
|---|---|
| **Unpaid** | none of it has been paid |
| **Partly paid** | some has been paid, at the till or since |
| **Paid** | nothing is owed |

When the customer comes back, tap the **Credit** button (wallet icon) on the
till, or open **Insights → Credit** in Inventory. Find them by name, phone or
receipt number, open the sale and tap **Record payment**: the amount (it
can't be more than is owed) and cash, mobile money or card. The receipt then
lists each payment and the **balance due**, or **paid in full**; it can be
reprinted for the customer. The list shows what all customers owe in total.

Credit sales made while the till is offline upload like any other sale.

## Company information

**Company information** (formerly *Receipt details*) is the company's name,
address, phone, email, website and tax (VAT) number, and the message at the bottom of
receipts. It prints at the top of every receipt on every till, with a live
preview, and heads downloaded reports. Changing it needs Pro; on Basic the
page is locked.

## Weekly and monthly reports

**Insights → Reports**: choose **Weekly** (Monday to Sunday) or **Monthly**,
and step back with the arrows. Each report has:

- sales, gross profit, credit given and collected, and what customers owe now;
- every day of the period, with the best day highlighted;
- payments by method, sales by staff member, best sellers;
- worker hours, when that feature is on.

**Download PDF** makes an A4 report with the company information at the top.
**Excel (CSV)** makes a spreadsheet that opens in Excel. In a browser they
download; on a PC they go into Downloads; on a phone the share sheet opens
(WhatsApp, email, Drive, Files).

## Worker hours

Everyone clocks themselves in and out with the clock button: on the till's
top bar, and in Inventory (the sidebar on a PC, the top bar on a phone). While
on shift it shows how long, e.g. **On shift 2h 05m**; tap it to clock out.

**Insights → Hours** shows each person's hours this week, last week or this
month, who is on shift now, and every shift. A shift someone forgot to end
can be closed with **Clock out**; it then shows who closed it. Hours count
only the part of a shift inside the period, so a night shift splits across
days and weeks correctly.

## API

| Endpoint | Who |
|---|---|
| `POST /sales` with a payment `{"method": "credit"}` | selling roles; needs customer name and phone |
| `GET /credit?status=open\|unpaid\|partial\|paid\|all&q=` | selling roles |
| `POST /sales/{id}/credit-payments` `{method, amount_cents, reference}` | selling roles |
| `GET /reports/period?from=&to=&utc_offset=` | owner, admin, manager |
| `GET /shifts/me`, `POST /shifts/clock-in`, `POST /shifts/clock-out` | everyone |
| `GET /shifts?from=&to=`, `POST /shifts/{id}/end` | owner, admin, manager |
| `PUT /settings/receipt` (now with `email`, `website`) | owner, admin, manager; Pro |

Sales return `credit_cents`, `repaid_cents`, `balance_cents` and
`payment_status`. Migration `000010_credit_hours` adds the `credit` payment
method, `credit_payments` and `shifts` (one open shift per person).
