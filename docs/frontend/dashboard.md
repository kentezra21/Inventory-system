# Sales dashboard (planned — phase 7)

Part of the Inventory app. It is the home screen for **owner, admin and manager**, on PC, web and phone.

## Content
- **KPI tiles:** today's revenue, number of sales, average ticket, gross margin. Each shows the change vs. the same period yesterday.
- **Sales by hour:** bar chart (`fl_chart`).
- **Top products:** by revenue and quantity.
- **By cashier / by location:** breakdown tables.
- **Low-stock alerts.**
- **Live feed:** recent sales appear within seconds.
- **Filters:** date range (today / 7 days / 30 days / custom) and location.

## Data flow
1. On open, fetch `/reports/summary`, `/reports/sales-by-hour`, `/reports/top-products`, `/reports/by-cashier` and `/reports/low-stock` in parallel. Each has its own Riverpod `FutureProvider` keyed by the filters.
2. Subscribe to `GET /events/stream` (SSE). On `sale.created`, update the running totals and prepend to the live feed right away.
3. Re-fetch the reports every few minutes and after a reconnect, to correct any drift from missed events.

## Layout
- **≥ 1100 px:** 4 KPI tiles in a row, then the chart and top products side by side, then tables.
- **720–1100 px:** 2×2 KPI grid with stacked sections.
- **Phone:** a single column, KPIs as a horizontal scroller, with the live feed collapsed into a card.

## Later
Push notifications (FCM) for large sales or low stock when the app is closed.
