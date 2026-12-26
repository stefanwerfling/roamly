import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/geo/geo_math.dart';

/// Black, dimmed screen for the pocket while recording: the screen stays on (so the battery saver keeps GPS running),
/// an OLED display uses almost no power for black, and stray touches are ignored. Hold to unlock.
class PocketMode extends ConsumerStatefulWidget {
  const PocketMode({super.key});

  @override
  ConsumerState<PocketMode> createState() => _PocketModeState();
}

class _PocketModeState extends ConsumerState<PocketMode> {
  Timer? _tick;
  double _hold = 0;
  Timer? _holdTimer;

  @override
  void initState() {
    super.initState();
    final power = ref.read(powerServiceProvider);
    power.keepScreenOn(true);
    power.dim(true);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _tick = Timer.periodic(const Duration(seconds: 5), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    _holdTimer?.cancel();
    ref.read(powerServiceProvider).dim(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _startHold() {
    _holdTimer?.cancel();
    _holdTimer = Timer.periodic(const Duration(milliseconds: 30), (t) {
      setState(() => _hold = (_hold + 0.03 / 1.2).clamp(0, 1));
      if (_hold >= 1) {
        t.cancel();
        HapticFeedback.mediumImpact();
        Navigator.of(context).pop();
      }
    });
  }

  void _endHold() {
    _holdTimer?.cancel();
    setState(() => _hold = 0);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(trackingProvider);
    final t = s.track;
    const dim = Color(0xff5a5a5a);
    return PopScope(
      canPop: false, // the back gesture in the pocket must not end pocket mode
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: SizedBox(
            width: double.infinity,
            child: Column(
              children: [
                const Spacer(flex: 2),
                Text(
                  t == null ? '' : GeoMath.formatDistance(t.distanceM),
                  style: const TextStyle(color: dim, fontSize: 44, fontWeight: FontWeight.w700),
                ),
                Text(
                  [GeoMath.formatDuration(s.moving), if (!s.recording) 'pausiert'].join(' · '),
                  style: const TextStyle(color: dim, fontSize: 18),
                ),
                const SizedBox(height: 8),
                const Text('GPS läuft weiter', style: TextStyle(color: Color(0xff3c3c3c), fontSize: 13)),
                const Spacer(flex: 3),
                GestureDetector(
                  onLongPressDown: (_) => _startHold(),
                  onLongPressCancel: _endHold,
                  onLongPressUp: _endHold,
                  child: SizedBox(
                    width: 96,
                    height: 96,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox.expand(
                          child: CircularProgressIndicator(
                            value: _hold,
                            strokeWidth: 3,
                            color: const Color(0xff8a8a8a),
                            backgroundColor: const Color(0xff1e1e1e),
                          ),
                        ),
                        const Icon(Icons.lock_outline, color: dim, size: 34),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Zum Entsperren gedrückt halten', style: TextStyle(color: dim, fontSize: 13)),
                const SizedBox(height: 32),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
