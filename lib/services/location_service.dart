import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

enum LocationAccess { granted, denied, deniedForever, serviceOff }

/// Thin wrapper around geolocator: permission flow and the position streams for "where am I" and track recording.
class LocationService {
  Future<LocationAccess> ensureAccess() async {
    if (!await Geolocator.isLocationServiceEnabled()) return LocationAccess.serviceOff;
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    return switch (perm) {
      LocationPermission.always || LocationPermission.whileInUse => LocationAccess.granted,
      LocationPermission.deniedForever => LocationAccess.deniedForever,
      _ => LocationAccess.denied,
    };
  }

  /// Android 13+: the recording runs as a foreground service whose notification needs this permission to be visible.
  Future<void> ensureNotificationPermission() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      if (await Permission.notification.isDenied) await Permission.notification.request();
    } catch (_) {}
  }

  Future<bool> hasAccess() async {
    final perm = await Geolocator.checkPermission();
    return perm == LocationPermission.always || perm == LocationPermission.whileInUse;
  }

  Future<Position?> current() async {
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 12)),
      );
    } catch (_) {
      return Geolocator.getLastKnownPosition();
    }
  }

  /// Low-power stream for the blue dot.
  Stream<Position> watch() => Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5),
      );

  /// Stream for recording a hike. On Android it runs as a foreground service with a notification, so it keeps
  /// going with the screen off; on iOS it uses background location updates.
  Stream<Position> track() {
    final LocationSettings settings;
    if (defaultTargetPlatform == TargetPlatform.android) {
      settings = AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 4,
        intervalDuration: const Duration(seconds: 2),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Roamly zeichnet deine Wanderung auf',
          notificationText: 'Tippe, um zur App zurückzukehren.',
          notificationChannelName: 'Wanderung aufzeichnen',
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      settings = AppleSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 4,
        activityType: ActivityType.fitness,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      );
    } else {
      settings = const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 4);
    }
    return Geolocator.getPositionStream(locationSettings: settings);
  }

  Future<void> openSettings() => Geolocator.openAppSettings();
}
