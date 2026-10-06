/// Shared code for the Inventory and POS apps: models, API client, auth and
/// barcode scanning.
library;

export 'src/api/api_client.dart';
export 'src/api/api_exception.dart';
export 'src/api/auth_api.dart';
export 'src/api/events_api.dart';
export 'src/api/insights_api.dart';
export 'src/api/inventory_api.dart';
export 'src/api/live_events.dart';
export 'src/api/products_api.dart';
export 'src/api/sales_api.dart';
export 'src/api/sync_api.dart';
export 'src/auth/providers.dart';
export 'src/auth/session_store.dart';
export 'src/barcode/barcode_input.dart';
export 'src/barcode/barcode_utils.dart';
export 'src/barcode/camera_scanner.dart';
export 'src/barcode/keyboard_wedge_listener.dart';
export 'src/config.dart';
export 'src/demo/demo_backend.dart';
export 'src/demo/demo_banner.dart';
export 'src/license/license.dart';
export 'src/license/license_ui.dart';
export 'src/models/auth_session.dart';
export 'src/models/product.dart';
export 'src/models/report.dart';
export 'src/models/sale.dart';
export 'src/models/stock.dart';
export 'src/models/user.dart';
export 'src/money.dart';
export 'src/quantity.dart';
export 'src/telemetry/telemetry.dart';
export 'src/ui/app_theme.dart';
export 'src/ui/login_page.dart';
export 'src/ui/product_avatar.dart';
export 'src/ui/receipt_view.dart';
export 'src/ui/widgets.dart';
