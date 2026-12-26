import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/geo/geo_math.dart';
import '../../core/geo/latlng.dart';
import '../../data/regions/region_models.dart';
import '../../services/location_service.dart';
import '../../services/power_service.dart';
import '../places/map_screen.dart' show showLocationDenied;
import 'pocket_mode.dart';

/// Starts a recording (optionally at a destination) and explains a denied permission.
Future<void> startHike(BuildContext context, WidgetRef ref, {Place? place, String? name}) async {
  final access = await ref
      .read(trackingProvider.notifier)
      .start(name: name ?? (place == null ? null : 'Wanderung: ${place.name}'), placeId: place?.id);
  if (!context.mounted) return;
  if (access != LocationAccess.granted) {
    showLocationDenied(context, access, ref);
    return;
  }
  ref.read(selectedPlaceIdProvider.notifier).select(null);
  // without this Android may put the recording to sleep (Doze / Samsung "Apps im Standby")
  final power = ref.read(powerServiceProvider);
  final ps = await power.status();
  if (!ps.unrestricted) await power.requestUnrestricted();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        ps.gpsStopsWithScreenOff
            ? 'Aufzeichnung läuft. Energiesparmodus ist an: Bildschirm bleibt an, „Tasche“ dunkelt ihn ab.'
            : 'Aufzeichnung läuft — auch bei ausgeschaltetem Bildschirm.',
      ),
      duration: Duration(seconds: 3),
    ),
  );
}

/// Takes a photo with the camera and attaches it to the current recording / position.
Future<void> takePhoto(BuildContext context, WidgetRef ref, {String? placeId}) async {
  final svc = ref.read(photoServiceProvider);
  final file = await svc.takePhoto();
  if (file == null) return;
  final tracking = ref.read(trackingProvider);
  final pos = tracking.lastPosition ?? ref.read(locationProvider);
  await svc.add(
    file,
    saveToGallery: true,
    position: pos == null ? null : LatLng(pos.latitude, pos.longitude),
    trackId: tracking.track?.id,
    placeId: placeId ?? tracking.track?.placeId,
    trackPoints: tracking.points,
  );
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Foto gespeichert'), duration: Duration(seconds: 2)));
  }
}

class TrackingPanel extends ConsumerStatefulWidget {
  const TrackingPanel({super.key});

  @override
  ConsumerState<TrackingPanel> createState() => _TrackingPanelState();
}

class _TrackingPanelState extends ConsumerState<TrackingPanel> {
  Timer? _tick;
  late final PowerService _powerSvc = ref.read(powerServiceProvider);
  PowerStatus _power = const PowerStatus();
  bool _screenOn = false;
  int _n = 0;

  @override
  void initState() {
    super.initState();
    _checkPower();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (++_n % 10 == 0) _checkPower();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    if (_screenOn) _powerSvc.keepScreenOn(false);
    super.dispose();
  }

  /// In battery saver Android switches GPS off as soon as the screen goes dark. While recording we then keep the
  /// screen on (pocket mode makes that cheap) so the track has no gaps.
  Future<void> _checkPower() async {
    final p = await _powerSvc.status();
    if (!mounted) return;
    final want = p.gpsStopsWithScreenOff && ref.read(trackingProvider).recording;
    if (want != _screenOn) {
      _screenOn = want;
      await _powerSvc.keepScreenOn(want);
    }
    if (mounted) setState(() => _power = p);
  }

  void _pocket() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PocketMode()));

  Future<void> _stop() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Wanderung beenden?'),
        content: const Text('Die Aufzeichnung wird gespeichert.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Weiter wandern')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Beenden')),
        ],
      ),
    );
    if (ok != true) return;
    final t = await ref.read(trackingProvider.notifier).stop();
    if (!mounted) return;
    if (t == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Keine Strecke aufgezeichnet — die Wanderung wurde verworfen.')));
      return;
    }
    context.push('/track/${t.id}');
  }

  @override
  Widget build(BuildContext context) {
    // paused or finished: let the screen go dark again right away; recording again: check at once
    ref.listen(trackingProvider.select((x) => x.recording), (_, recording) {
      if (!recording && _screenOn) {
        _screenOn = false;
        _powerSvc.keepScreenOn(false);
      } else if (recording) {
        _checkPower();
      }
    });
    final s = ref.watch(trackingProvider);
    final t = s.track;
    if (t == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final moving = s.moving;
    final speed = moving.inSeconds > 30 ? t.distanceM / moving.inSeconds * 3.6 : null;
    Widget stat(String value, String label) => Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Text(label, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
      ),
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        child: Material(
          elevation: 6,
          color: cs.surface,
          borderRadius: BorderRadius.circular(22),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(
                      s.recording ? Icons.fiber_manual_record : Icons.pause_circle_outline,
                      color: s.recording ? const Color(0xffc8553d) : cs.onSurfaceVariant,
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        s.recording ? t.name : (s.restored ? 'Pausiert — Aufzeichnung wiederhergestellt' : 'Pausiert'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                    if (s.lastPosition != null)
                      Text(
                        'GPS ±${s.lastPosition!.accuracy.round()} m',
                        style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    stat(GeoMath.formatDistance(t.distanceM), 'Strecke'),
                    stat(GeoMath.formatDuration(moving), 'Zeit'),
                    stat('${t.ascentM.round()} m', 'Aufstieg'),
                    stat(speed == null ? '–' : speed.toStringAsFixed(1).replaceAll('.', ','), 'km/h'),
                  ],
                ),
                if (s.recording && _power.gpsStopsWithScreenOff) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                    decoration: BoxDecoration(color: cs.tertiaryContainer, borderRadius: BorderRadius.circular(14)),
                    child: Row(
                      children: [
                        Icon(Icons.battery_saver, size: 20, color: cs.onTertiaryContainer),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Energiesparmodus: Der Bildschirm bleibt an, damit GPS weiterläuft.',
                            style: theme.textTheme.bodySmall?.copyWith(color: cs.onTertiaryContainer),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _pocket,
                          icon: const Icon(Icons.dark_mode_outlined, size: 18),
                          label: const Text('Tasche'),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                // the camera is what you need most on the way: big, full width, right under the thumb
                SizedBox(
                  width: double.infinity,
                  height: 64,
                  child: FilledButton.icon(
                    onPressed: () => takePhoto(context, ref),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xff3f8f4f),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      textStyle: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    icon: const Icon(Icons.photo_camera, size: 30),
                    label: const Text('Foto aufnehmen'),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: s.recording
                          ? OutlinedButton.icon(
                              onPressed: ref.read(trackingProvider.notifier).pause,
                              icon: const Icon(Icons.pause),
                              label: const Text('Pause'),
                            )
                          : FilledButton.tonalIcon(
                              onPressed: () async {
                                final a = await ref.read(trackingProvider.notifier).resume();
                                if (a != LocationAccess.granted && context.mounted) showLocationDenied(context, a, ref);
                              },
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('Weiter'),
                            ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _stop,
                        icon: const Icon(Icons.stop),
                        label: const Text('Beenden'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
