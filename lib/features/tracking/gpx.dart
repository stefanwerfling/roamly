import '../../data/models/photo.dart';
import '../../data/models/track.dart';

/// GPX 1.1 export of a track (one `trkseg` per segment, photos as waypoints).
class Gpx {
  const Gpx._();

  static String _esc(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  static String build(Track track, List<TrackPoint> points, {List<Photo> photos = const []}) {
    final sb = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<gpx version="1.1" creator="Roamly" xmlns="http://www.topografix.com/GPX/1/1">')
      ..writeln('  <metadata><name>${_esc(track.name)}</name><time>${track.startedAt.toUtc().toIso8601String()}</time></metadata>');
    for (final ph in photos) {
      if (ph.lat == null || ph.lon == null) continue;
      sb.writeln('  <wpt lat="${ph.lat}" lon="${ph.lon}"><time>${ph.takenAt.toUtc().toIso8601String()}</time>'
          '<name>${_esc(ph.caption ?? 'Foto')}</name></wpt>');
    }
    sb.writeln('  <trk><name>${_esc(track.name)}</name>');
    int? seg;
    for (final p in points) {
      if (p.segment != seg) {
        if (seg != null) sb.writeln('    </trkseg>');
        sb.writeln('    <trkseg>');
        seg = p.segment;
      }
      sb.write('      <trkpt lat="${p.lat}" lon="${p.lon}">');
      if (p.ele != null) sb.write('<ele>${p.ele!.toStringAsFixed(1)}</ele>');
      sb.writeln('<time>${p.time.toUtc().toIso8601String()}</time></trkpt>');
    }
    if (seg != null) sb.writeln('    </trkseg>');
    sb
      ..writeln('  </trk>')
      ..writeln('</gpx>');
    return sb.toString();
  }
}
