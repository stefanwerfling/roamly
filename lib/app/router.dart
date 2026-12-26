import 'package:go_router/go_router.dart';

import '../features/photos/photo_viewer.dart';
import '../features/shell/home_shell.dart';
import '../features/tracking/track_detail_screen.dart';

final router = GoRouter(
  routes: [
    GoRoute(path: '/', builder: (_, _) => const HomeShell()),
    GoRoute(path: '/track/:id', builder: (_, s) => TrackDetailScreen(trackId: s.pathParameters['id']!)),
    GoRoute(path: '/photos', builder: (_, s) => PhotoViewer(args: s.extra! as PhotoViewerArgs)),
  ],
);
