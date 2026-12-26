import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/geo/latlng.dart';

enum TravelMode {
  driving('Auto', Icons.directions_car_outlined),
  transit('ÖPNV', Icons.directions_transit_outlined),
  walking('Zu Fuß', Icons.directions_walk),
  bicycling('Fahrrad', Icons.directions_bike);

  const TravelMode(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Hands route planning to Google Maps: the universal link opens the app when installed, otherwise the browser.
/// Without an origin Google Maps starts from the current position.
class RouteLauncher {
  const RouteLauncher._();

  static Uri directionsUri(LatLng destination, {TravelMode mode = TravelMode.driving, String? name}) =>
      Uri.https('www.google.com', '/maps/dir/', {
        'api': '1',
        'destination': '${destination.lat},${destination.lon}',
        'travelmode': mode.name,
      });

  static Future<bool> open(LatLng destination, {TravelMode mode = TravelMode.driving}) async {
    final uri = directionsUri(destination, mode: mode);
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return true;
    return launchUrl(uri, mode: LaunchMode.platformDefault);
  }

  static Future<bool> openWeb(Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);
}
