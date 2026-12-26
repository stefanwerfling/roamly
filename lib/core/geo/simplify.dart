import 'dart:typed_data';

/// Douglas–Peucker for interleaved `[x0, y0, x1, y1, …]`: drops points closer than [tolerance] to the simplified
/// line. Keeps first and last point. Iterative (no recursion limit on long ways).
Float32List simplifyLine(Float32List p, double tolerance) {
  final n = p.length ~/ 2;
  if (n <= 2 || tolerance <= 0) return p;
  final keep = Uint8List(n)
    ..[0] = 1
    ..[n - 1] = 1;
  final t2 = tolerance * tolerance;
  final stack = <int>[0, n - 1];
  while (stack.isNotEmpty) {
    final b = stack.removeLast(), a = stack.removeLast();
    final ax = p[a * 2], ay = p[a * 2 + 1], bx = p[b * 2], by = p[b * 2 + 1];
    final dx = bx - ax, dy = by - ay;
    final len2 = dx * dx + dy * dy;
    var worst = -1.0;
    var at = -1;
    for (var i = a + 1; i < b; i++) {
      final px = p[i * 2] - ax, py = p[i * 2 + 1] - ay;
      double d2;
      if (len2 == 0) {
        d2 = px * px + py * py;
      } else {
        final cross = px * dy - py * dx;
        d2 = cross * cross / len2;
      }
      if (d2 > worst) {
        worst = d2;
        at = i;
      }
    }
    if (at >= 0 && worst > t2) {
      keep[at] = 1;
      stack
        ..add(a)
        ..add(at)
        ..add(at)
        ..add(b);
    }
  }
  var m = 0;
  for (var i = 0; i < n; i++) {
    m += keep[i];
  }
  if (m == n) return p;
  final out = Float32List(m * 2);
  var j = 0;
  for (var i = 0; i < n; i++) {
    if (keep[i] == 1) {
      out[j++] = p[i * 2];
      out[j++] = p[i * 2 + 1];
    }
  }
  return out;
}
