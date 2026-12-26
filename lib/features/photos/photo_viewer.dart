import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/providers.dart';
import '../../data/models/photo.dart';
import '../../services/app_paths.dart';
import '../tracking/tracks_screen.dart' show formatDate;

class PhotoViewerArgs {
  const PhotoViewerArgs(this.photos, this.index);

  final List<Photo> photos;
  final int index;
}

class PhotoViewer extends ConsumerStatefulWidget {
  const PhotoViewer({super.key, required this.args});

  final PhotoViewerArgs args;

  @override
  ConsumerState<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends ConsumerState<PhotoViewer> {
  late final PageController _page = PageController(
    initialPage: widget.args.index.clamp(0, widget.args.photos.length - 1),
  );
  late List<Photo> _photos = widget.args.photos;
  late int _index = widget.args.index.clamp(0, widget.args.photos.length - 1);

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  Future<void> _caption(Photo p) async {
    final c = TextEditingController(text: p.caption ?? '');
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Bildunterschrift'),
        content: TextField(controller: c, autofocus: true, maxLines: 3, minLines: 1),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('Speichern')),
        ],
      ),
    );
    if (text == null) return;
    final updated = p.copyWith(caption: text);
    await ref.read(photoRepositoryProvider).save(updated);
    setState(() => _photos = [for (final x in _photos) x.id == p.id ? updated : x]);
  }

  Future<void> _toggleFavorite(Photo p) async {
    final updated = p.copyWith(favorite: !p.favorite);
    await ref.read(photoRepositoryProvider).setFavorite(p.id, updated.favorite);
    if (mounted) setState(() => _photos = [for (final x in _photos) x.id == p.id ? updated : x]);
  }

  Future<void> _share(Photo p) => sharePhotos([p]);

  Future<void> _delete(Photo p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Foto löschen?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Löschen')),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(photoServiceProvider).delete(p);
    if (!mounted) return;
    setState(() {
      _photos = _photos.where((x) => x.id != p.id).toList();
      _index = _index.clamp(0, _photos.isEmpty ? 0 : _photos.length - 1);
    });
    if (_photos.isEmpty) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    if (_photos.isEmpty) return const Scaffold(backgroundColor: Colors.black);
    final cur = _photos[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${_index + 1} / ${_photos.length}'),
        actions: [
          IconButton(
            tooltip: cur.favorite ? 'Kein Favorit mehr' : 'Als Favorit markieren',
            icon: Icon(
              cur.favorite ? Icons.star_rounded : Icons.star_outline_rounded,
              color: cur.favorite ? const Color(0xffffc83d) : null,
            ),
            onPressed: () => _toggleFavorite(cur),
          ),
          IconButton(tooltip: 'Teilen', icon: const Icon(Icons.share_outlined), onPressed: () => _share(cur)),
          // the partner's photos belong to the partner: only they can change or delete them
          if (cur.isMine) ...[
            IconButton(
              tooltip: 'Bildunterschrift',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _caption(cur),
            ),
            IconButton(tooltip: 'Löschen', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(cur)),
          ],
        ],
      ),
      body: Stack(
        children: [
          PageView.builder(
            controller: _page,
            itemCount: _photos.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) => InteractiveViewer(
              maxScale: 5,
              child: Center(child: Image.file(File(AppPaths.instance.abs(_photos[i].path)), fit: BoxFit.contain)),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                color: Colors.black54,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (cur.caption != null && cur.caption!.isNotEmpty)
                      Text(cur.caption!, style: const TextStyle(color: Colors.white, fontSize: 15)),
                    Text(
                      [formatDate(cur.takenAt), if (cur.lat == null) 'ohne Position'].join(' · '),
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shares photos in full quality (original files) with any app.
Future<void> sharePhotos(List<Photo> photos, {String? text}) async {
  if (photos.isEmpty) return;
  await SharePlus.instance.share(
    ShareParams(
      files: [for (final p in photos) XFile(AppPaths.instance.abs(p.path), mimeType: 'image/jpeg')],
      text: text ?? (photos.length == 1 ? photos.first.caption : null),
    ),
  );
}
