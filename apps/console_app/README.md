# Dukaflow Console

The developer's app for monitoring every shop running Dukaflow: uptime and outages, how many people use the POS and
Inventory apps, app errors, and phone alerts.

```
flutter run -d windows                          # against the control plane on localhost:8090
flutter run -d chrome --dart-define=DEMO=true   # sample shops, no server needed
```

See [docs/console.md](../../docs/console.md).
