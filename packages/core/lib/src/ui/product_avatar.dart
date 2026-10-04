import 'package:flutter/material.dart';

import '../models/product.dart';

/// Up to two initials from a display name, e.g. "Amina (Manager)" → "AM".
String initials(String name) {
  final words = name.replaceAll(RegExp(r'[^A-Za-z ]'), ' ').split(' ').where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return '?';
  return words.take(2).map((w) => w[0].toUpperCase()).join();
}

/// Rounded tile with the product's initials, tinted from its name.
class ProductAvatar extends StatelessWidget {
  const ProductAvatar({super.key, required this.product, this.size = 40});

  final Product product;
  final double size;

  static const _tints = [
    (Color(0xFFCCFBF1), Color(0xFF115E59)),
    (Color(0xFFE0E7FF), Color(0xFF3730A3)),
    (Color(0xFFFEF3C7), Color(0xFF92400E)),
    (Color(0xFFFCE7F3), Color(0xFF9D174D)),
    (Color(0xFFDCFCE7), Color(0xFF166534)),
    (Color(0xFFE0F2FE), Color(0xFF075985)),
  ];

  @override
  Widget build(BuildContext context) {
    final (light, dark) = _tints[product.name.codeUnits.fold<int>(0, (a, b) => a + b) % _tints.length];
    // Pastel tile on light backgrounds; a translucent tint with pastel text on dark.
    final (bg, fg) = Theme.of(context).brightness == Brightness.dark
        ? (light.withValues(alpha: 0.2), light)
        : (light, dark);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(size * 0.25)),
      child: Text(
        initials(product.name),
        style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: size * 0.34),
      ),
    );
  }
}
