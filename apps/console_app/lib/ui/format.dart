/// "99.91%", "100%", "—".
String pct(double? v) {
  if (v == null) return '—';
  final p = v * 100;
  if (p >= 99.995) return '100%';
  return '${p.toStringAsFixed(p >= 99 ? 2 : 1)}%';
}

/// "just now", "25 s ago", "4 min ago", "3 h ago", "2 days ago".
String ago(DateTime? t, [DateTime? now]) {
  if (t == null) return 'never';
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inSeconds < 5) return 'just now';
  if (d.inMinutes < 1) return '${d.inSeconds} s ago';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return d.inDays == 1 ? 'yesterday' : '${d.inDays} days ago';
}

/// "45 s", "21 min", "2 h 10 min", "3 days".
String span(Duration d) {
  if (d.inMinutes < 1) return '${d.inSeconds} s';
  if (d.inHours < 1) return '${d.inMinutes} min';
  if (d.inDays < 2) {
    final m = d.inMinutes % 60;
    return m == 0 ? '${d.inHours} h' : '${d.inHours} h $m min';
  }
  return '${d.inDays} days';
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "5 Oct", or "5 Oct 2025" in another year.
String day(DateTime t) =>
    t.year == DateTime.now().year ? '${t.day} ${_months[t.month - 1]}' : '${t.day} ${_months[t.month - 1]} ${t.year}';

/// "5 Oct, 14:03".
String when(DateTime t) => '${day(t)}, ${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';

/// "1,234".
String thousands(num n) {
  final s = n.round().toString();
  return s.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
}
