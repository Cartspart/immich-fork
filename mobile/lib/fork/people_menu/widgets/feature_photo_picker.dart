import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/person.model.dart';
import 'package:immich_mobile/fork/people_menu/data/people_menu_service.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';

/// FORK(people-menu): every photo the person is in; tap one to make it their featured photo (as in the web app).
class FeaturePhotoPicker extends ConsumerStatefulWidget {
  final Person person;

  const FeaturePhotoPicker({super.key, required this.person});

  @override
  ConsumerState<FeaturePhotoPicker> createState() => _FeaturePhotoPickerState();
}

class _FeaturePhotoPickerState extends ConsumerState<FeaturePhotoPicker> {
  late final Future<List<RemoteAsset>> _photos = ref.read(peopleMenuServiceProvider).photosOf(widget.person.id);
  bool _busy = false;

  Future<void> _choose(RemoteAsset asset) async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Use this photo?'),
        // A fixed width as well as height: the dialog measures its content, and the image cannot be measured.
        content: SizedBox(
          width: 240,
          height: 240,
          child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Thumbnail.fromAsset(asset: asset, fit: BoxFit.contain)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Set as featured')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      await ref.read(peopleMenuServiceProvider).setFeaturePhoto(widget.person.id, asset.id);
      navigator.pop();
      messenger.showSnackBar(const SnackBar(content: Text('Featured photo changed. It may take a moment to update.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not change it: $e')));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.person.name.isEmpty ? 'Featured photo' : 'Featured photo · ${widget.person.name}')),
      body: FutureBuilder<List<RemoteAsset>>(
        future: _photos,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          final photos = snap.data ?? const [];
          if (photos.isEmpty) return const Center(child: Text('No photos of this person on this phone yet.'));
          return GridView.builder(
            padding: const EdgeInsets.all(2),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 2, crossAxisSpacing: 2),
            itemCount: photos.length,
            itemBuilder: (context, i) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(_choose(photos[i])),
              child: Thumbnail.fromAsset(asset: photos[i]),
            ),
          );
        },
      ),
    );
  }
}
