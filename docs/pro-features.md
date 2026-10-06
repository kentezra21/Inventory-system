# Pro features, stock capture and VAT

Phase 10 adds the features that make up Dukaflow Pro, plus two changes for every plan: stock capture mode and VAT
on receipts. Which plan includes what is in [plans.md](plans.md).

## For every plan

### Stock capture mode

Stock can only be entered while a manager has **stock capture** on. That covers receiving deliveries, counting stock
and correcting it. Outside it, the stock figures can only change through sales.

- A manager turns it on from the **Stock capture** card at the top of the dashboard, on phone or PC: for 2, 4 or 8
  hours, or until turned off. It switches itself off at the end.
- Stock screens show whether it's on. Anyone trying to enter stock while it's off is told so; a manager can turn it on
  from that message.
- The server enforces it: `POST /inventory/movements` answers 403 `capture_mode_off` while it's off.
- On Basic, stock entry also has to come from the one registered scanning device (see [plans.md](plans.md)).

### VAT on receipts

Prices include VAT. Receipts show the VAT inside the total, per rate, for example "VAT 16% included 25.52", and list
VAT-exempt items (such as fresh milk) separately. The discount is shared across lines in proportion to their value, as
the server does, so the VAT lines add up to the tax recorded on the sale.

### Customers at checkout

The cashier can add a customer's phone (and name) at checkout. It's optional. Phone numbers are stored as digits, so
"0712 345 678" and "0712345678" are the same customer. It shows on the receipt and lets receipts be found by phone.

## Pro

Managers find these under **Insights** in the Inventory app. On Basic each tab shows a greyed preview with **Pay more
to unlock**, and the server refuses the reports (403 `plan_feature`).

| Tab | Shows |
|---|---|
| **Staff** | Each employee's revenue, sales, average sale, items per sale, revenue per day worked, discounts given and sales with a customer, for 7, 30 or 90 days. Tap someone for their daily sales chart, what they sell most, and their receipts. |
| **Customers** | Customers recorded at checkout: visits, spend, average sale, last visit, regulars; and what share of sales had a customer. Tap a customer for their receipts. |
| **Products** | Each product's pace (fast, steady, slow, not selling) by daily sales against the rest of the shop, days of stock left, how long a delivery takes to sell out on average, and how much of the oldest delivery on the shelf has sold. Tap a product for its deliveries. |
| **Expiring** | Dated stock still on the shelf that expires within 30 days, soonest first, with its value at cost. Expiry dates are added when receiving stock (the calendar button on each line). |
| **Receipts** | Every receipt, searchable by receipt number, customer phone or name, or cashier, for any period. Opening a copy marks it **COPY** and logs who opened it and when. On Basic, today's and yesterday's receipts are available; older ones need the archive. |

### How "time to sell" and "expiring" are worked out

Both replay a product's stock movements on the assumption that the oldest stock leaves first, which is how shelves are
worked: each delivery is used up by sales and downward corrections before the next one; upward corrections top up the
newest delivery; stock sold below zero is repaid by the next delivery. A delivery's time to sell is from its arrival
to the sale that used its last unit. What's left of each dated delivery is what the expiry list shows. The figures
cover all locations together.

## API

| Endpoint | Who | Plan |
|---|---|---|
| `GET /api/v1/inventory/capture-mode` | any signed-in user | all |
| `PUT /api/v1/inventory/capture-mode` `{"on": true, "hours": 4}` | owner, admin, manager | all |
| `POST /api/v1/inventory/movements` with `expiry_date` on receive items | stock roles, capture mode on | Pro |
| `GET /api/v1/reports/staff?from=&to=&utc_offset=` | owner, admin, manager | Pro |
| `GET /api/v1/reports/customers?from=&to=&limit=` | owner, admin, manager | Pro |
| `GET /api/v1/reports/products?days=` | owner, admin, manager | Pro |
| `GET /api/v1/reports/products/{id}/deliveries?days=` | owner, admin, manager | Pro |
| `GET /api/v1/inventory/expiring?days=&utc_offset=` | owner, admin, manager | Pro |
| `GET /api/v1/sales?q=&offset=` (older than 2 days) | selling roles | Pro |
| `POST /api/v1/sales/{id}/copies` | selling roles | all |
| `GET /api/v1/sales/{id}/copies` | owner, admin, manager | Pro |

`POST /sales` and `POST /sync/sales` accept `customer_name` and `customer_phone`. Migration 000006 adds the expiry
date to stock movements, the capture-mode setting, the customer on sales and the receipt-copy log.

## Not yet

- **Receipt printers.** Receipts are kept and can be viewed and copied, but printing to a receipt printer isn't built.
- **Expiry per location.** Expiry and time to sell treat all locations as one.
