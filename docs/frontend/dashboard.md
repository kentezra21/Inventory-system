# Sales dashboard

Part of the Inventory app. It is the home screen for **owner, admin and manager**, on PC, web and phone.

## Content
- **Filter bar:** Today, Yesterday, 7 days, 30 days or a picked date range, plus a location menu when there is
  more than one location. It drives every sales figure except the live feed, which always shows what's happening now.
  Stock figures (value, low stock, forecast) don't depend on time and ignore it.
- **KPI tiles:** sales for the period (vs. the same length of time before it; for today, vs. yesterday up to this
  time), transactions and average ticket, stock value, low stock.
- **Sales per day:** bar chart (`fl_chart`) of the last 14 days, or longer when the period is longer (up to 90).
- **Sales by hour:** revenue per hour of the day for the period, with the busiest hour named. Over several days it
  shows a typical day. Quiet hours outside 8 am to 8 pm are trimmed.
- **Sales by cashier / by location:** each one's revenue, sales, items and share, with a toggle between the two.
- **Top sellers:** for the period, by revenue.
- **Live sales:** today's latest receipts, with a **Live / Reconnecting…** badge. New sales slide in at the top
  within a second or two; sales uploaded by an offline till are marked *Synced*.
- **Running out soon:** stock-out forecast with suggested orders.
- **Catalog health:** low stock, missing barcodes, thin margins.

## Data flow
1. On open, each figure loads through its own `FutureProvider` (`analytics.dart`). Sales figures watch
   `dashboardFilterProvider` (`dashboard_filter.dart`), so changing the period or location re-fetches them.
2. `liveEventsProvider` (core) keeps `GET /events/stream` connected for dashboard roles. It reconnects with backoff
   (1, 2, 5, 10, then every 30 s) and emits a synthetic `reconnected` event when it is back after a drop.
3. `liveFeedProvider` loads today's latest sales once, then prepends each `sale.created`.
4. The dashboard re-fetches its figures 1.5 s after a burst of events settles. It also re-fetches the catalog on
   `stock.low` and everything on `reconnected`. A 5-minute timer catches anything else, such as a price change.
5. Stock alerts (snackbar plus phone notification) check right away on `stock.low`. While the stream is live, their
   30-second poll drops to every 5 minutes.

On the web, the stream uses the browser's `EventSource` with a short-lived stream token. Elsewhere, and in demo
mode, it streams the response with dio. See [reports-and-events.md](../backend/reports-and-events.md).

**Demo mode** has a live feed too: while the dashboard is open, a simulated walk-in customer buys something every
20 seconds.

## Layout
- **≥ 1200 px:** filter bar and KPI row, then the daily chart beside top sellers, the hourly chart beside the
  cashier/location split, and live sales beside the forecast.
- **900–1200 px:** the same, but live sales sits above the forecast.
- **Phone:** a single column with live sales straight after the KPIs. The filter chips wrap.

**Demo mode** has a second location, *Market Kiosk*, which only the cashier works, so the location filter and the
split have something to show.

## Later
- Push notifications (FCM) for large sales or low stock while the app is closed. This needs a Firebase project.
