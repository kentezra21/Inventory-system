# Frontend setup

## Requirements
- Flutter 3.44+ (Dart 3.12+)
- Windows desktop: Visual Studio with the "Desktop development with C++" workload
- Android: Android Studio + SDK. iOS: a Mac with Xcode.

## Workspace
The repo is a **pub workspace** (root `pubspec.yaml`). One command resolves `packages/core` and both apps together:

```bash
flutter pub get      # from the repo root
```

## Running

```bash
cd apps/inventory_app
flutter run -d windows          # or chrome, or an Android/iOS device id

cd apps/pos_app
flutter run -d chrome
```

### Pointing at the API
The default is `http://localhost:8080`, or `http://10.0.2.2:8080` on the Android emulator. Override it per run:

```bash
flutter run --dart-define=API_BASE_URL=http://192.168.1.20:8080
```

- **Physical phones** need your PC's LAN IP, and Windows Firewall must allow port 8080.
- **Flutter web** needs the web origin in `CORS_ORIGINS` (the dev default `*` allows all).
- Debug/profile Android builds allow plain HTTP (`usesCleartextTraffic`); iOS allows local-network HTTP. Use HTTPS in production.

## Code generation
Models in `packages/core/lib/src/models` use `json_serializable`. After changing a model:

```bash
cd packages/core
dart run build_runner build
```

Generated `*.g.dart` files are committed.

## Quality checks

```bash
flutter analyze         # in each package/app
flutter test
```

## Conventions
- **State:** Riverpod 3 (`Provider`, `Notifier`, `AsyncNotifier`). Shared providers live in `core` (`authControllerProvider`, `productsApiProvider`, …).
- **Routing:** `go_router`. Each app has `lib/router.dart`, which redirects to `/login` when signed out.
- **Structure:** feature-first, `lib/features/<feature>/…`.
- **Money:** always `int` cents. Use `formatCents` / `parseCents` from `core`.
