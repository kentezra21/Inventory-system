import 'quantity.dart';

/// What a product is sold and counted in (keys match the server's): by the
/// piece, or by length, weight or volume, in decimals: cable by the metre,
/// nails by the kilogram, paint by the litre.
const unitCodes = ['pcs', 'm', 'cm', 'mm', 'kg', 'g', 'l', 'ml'];

/// How each unit reads: short, as after a quantity ("2.5 m"), and in full
/// in pickers ("Metre (m)").
const _short = {'pcs': 'pcs', 'm': 'm', 'cm': 'cm', 'mm': 'mm', 'kg': 'kg', 'g': 'g', 'l': 'L', 'ml': 'ml'};
const _names = {
  'pcs': 'Piece',
  'm': 'Metre',
  'cm': 'Centimetre',
  'mm': 'Millimetre',
  'kg': 'Kilogram',
  'g': 'Gram',
  'l': 'Litre',
  'ml': 'Millilitre',
};

/// Whether quantities in [unit] are measured (decimals allowed) rather than
/// counted in whole pieces.
bool isMeasured(String unit) => unit != 'pcs' && _short.containsKey(unit);

/// "m", "kg", "L"; "pcs" for pieces.
String unitShort(String unit) => _short[unit] ?? unit;

/// "Metre (m)"; "Piece" for pieces. For pickers.
String unitLabel(String unit) => unit == 'pcs' ? 'Piece' : '${_names[unit] ?? unit} (${unitShort(unit)})';

/// A quantity with its unit: "2.5 m", "750 g"; pieces stay a bare number
/// ("3").
String formatQtyIn(double qty, String unit) =>
    isMeasured(unit) ? '${formatQty(qty)} ${unitShort(unit)}' : formatQty(qty);

/// "per m", "per kg"; "each" for pieces. After a price.
String perUnit(String unit) => isMeasured(unit) ? 'per ${unitShort(unit)}' : 'each';
