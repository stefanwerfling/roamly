import 'package:flutter/foundation.dart';

/// A WGS84 position in degrees.
@immutable
class LatLng {
  const LatLng(this.lat, this.lon);

  final double lat;
  final double lon;

  Map<String, dynamic> toJson() => {'lat': lat, 'lon': lon};

  factory LatLng.fromJson(Map<String, dynamic> json) =>
      LatLng((json['lat'] as num).toDouble(), (json['lon'] as num).toDouble());

  @override
  bool operator ==(Object other) => other is LatLng && other.lat == lat && other.lon == lon;

  @override
  int get hashCode => Object.hash(lat, lon);

  @override
  String toString() => 'LatLng($lat, $lon)';
}
