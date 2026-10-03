# `core` package

`packages/core` holds everything both apps share. Import it with `import 'package:core/core.dart';`.

| Area | Files | What |
|---|---|---|
| Config | `src/config.dart` | `ApiConfig.baseUrl` (from `--dart-define=API_BASE_URL`) |
| Models | `src/models/` | `User`, `Role`, `AuthSession`, `Product`, `ProductDraft` (`json_serializable`) |
| API | `src/api/` | `ApiClient` (Dio + auth/refresh interceptor), `AuthApi`, `ProductsApi`, `ApiException` |
| Auth | `src/auth/` | `SessionStore` (secure storage), Riverpod providers, `AuthController` |
| Barcode | `src/barcode/` | `BarcodeInput`, `KeyboardWedgeListener`, camera scanner, `normalizeBarcode` — see [barcode.md](barcode.md) |
| UI | `src/ui/login_page.dart` | Shared sign-in screen |
| Money | `src/money.dart` | `formatCents`, `parseCents` |

## Providers

| Provider | Type |
|---|---|
| `apiBaseUrlProvider` | `String`. Override in tests. |
| `tokenStorageProvider` | `TokenStorage`. Override with `InMemoryTokenStorage` in tests. |
| `sessionStoreProvider` | `SessionStore` |
| `apiClientProvider` | `ApiClient` |
| `authApiProvider`, `productsApiProvider` | typed API wrappers |
| `authControllerProvider` | `AsyncNotifier<AuthSession?>`: `login()`, `logout()`. Null means signed out. |

## Auth flow
1. `AuthController.build()` loads any saved session from secure storage.
2. `login()` → `POST /auth/login` → `SessionStore.save()` → state updates → the router redirects.
3. Every request gets `Authorization: Bearer <access>`. On a 401 the client calls `/auth/refresh` once, saves the new pair and retries. Concurrent requests share one refresh.
4. If the refresh fails, `SessionStore.clear()` runs and the app goes back to `/login`.

## Errors
API wrappers throw `ApiException` with `message`, `statusCode`, and `code`. `isNetworkError` is true when the server couldn't be reached. `ProductsApi.byBarcode` returns `null` for an unknown barcode instead of throwing.
