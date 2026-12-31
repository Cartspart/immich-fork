import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/album_sorter/data/album_sorter_store.dart';
import 'package:immich_mobile/fork/album_sorter/data/app_album_sorter_ops.dart';
import 'package:immich_mobile/fork/album_sorter/model/album_sorter_models.dart';
import 'package:immich_mobile/fork/album_sorter/widgets/album_sorter_page.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:intl/intl.dart';

/// Opens the album sorter's start screen on top of everything (including the bottom navigation bar).
Future<void> openAlbumSorter(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => const AlbumSorterSetupPage()));
}

/// Choose what to sort (all photos or one album), the order, and optionally the photo to start from.
class AlbumSorterSetupPage extends ConsumerStatefulWidget {
  const AlbumSorterSetupPage({super.key});

  @override
  ConsumerState<AlbumSorterSetupPage> createState() => _AlbumSorterSetupPageState();
}

class _AlbumSorterSetupPageState extends ConsumerState<AlbumSorterSetupPage> {
  AlbumSorterPrefs _prefs = const AlbumSorterPrefs();
  List<SorterAlbum> _albums = const [];
  bool _loaded = false;
  bool _useAlbum = false;
  String? _albumId;
  String? _startId;
  _StartMode _mode = _StartMode.beginning;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    final ops = AppAlbumSorterOps(ref);
    final prefs = await AlbumSorterStore(ref.read(driftProvider)).load();
    try {
      await ops.refreshAlbums();
    } catch (_) {
      // Use the albums already in the app.
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _prefs = prefs;
      _mode = prefs.resumeFor(null, prefs.field) != null ? _StartMode.resume : _StartMode.beginning;
      _albums = ops.ownAlbums();
      _loaded = true;
    });
  }

  AlbumSorterConfig _config(String? startId) => AlbumSorterConfig(
    albumId: _useAlbum ? _albumId : null,
    field: _prefs.field,
    ascending: _prefs.ascending,
    startAssetId: startId,
    onlyUnsorted: _prefs.onlyUnsorted,
  );

  int? get _resumeMs => _prefs.resumeFor(_useAlbum ? _albumId : null, _prefs.field);

  /// Changing the order changes which saved "continue" point applies.
  void _resetStart() {
    _startId = null;
    _mode = _resumeMs != null ? _StartMode.resume : _StartMode.beginning;
  }

  String? get _albumName => _albums.where((a) => a.id == _albumId).firstOrNull?.name;

  Future<void> _pickAlbum() async {
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (context, scroll) => ListView.builder(
          controller: scroll,
          itemCount: _albums.length,
          itemBuilder: (context, i) => ListTile(
            leading: SizedBox(width: 44, height: 44, child: ClipRRect(borderRadius: BorderRadius.circular(8), child: _SmallCover(assetId: _albums[i].coverAssetId))),
            title: Text(_albums[i].name),
            onTap: () => Navigator.of(sheetContext).pop(_albums[i].id),
          ),
        ),
      ),
    );
    if (id != null && mounted) {
      setState(() {
        _albumId = id;
        _resetStart();
      });
    }
  }

  Future<void> _pickStart() async {
    final ids = await AppAlbumSorterOps(ref).orderedAssetIds(_config(null));
    if (!mounted) {
      return;
    }
    final picked = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => StartPhotoPickerPage(ids: ids)));
    if (picked != null && mounted) {
      setState(() {
        _startId = picked;
        _mode = _StartMode.picked;
      });
    }
  }

  Future<void> _start() async {
    await AlbumSorterStore(ref.read(driftProvider)).save(_prefs);
    String? startId = _mode == _StartMode.picked ? _startId : null;
    final ms = _resumeMs;
    if (_mode == _StartMode.resume && ms != null) {
      startId = await AppAlbumSorterOps(ref).firstIdAfter(_config(null), ms);
      if (startId == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Nothing left after the point you stopped at. Choose "The beginning" to go again.')),
          );
        }
        return;
      }
    }
    if (!mounted) {
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AlbumSorterPage(config: _config(startId))));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final canStart = _loaded && (!_useAlbum || _albumId != null);

    return Scaffold(
      appBar: AppBar(title: const Text('Album sorter')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Go through your photos one at a time and file each into albums.', style: textTheme.bodyMedium),
                const SizedBox(height: 20),
                Text('What to sort', style: textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('All photos')),
                    ButtonSegment(value: true, label: Text('One album')),
                  ],
                  selected: {_useAlbum},
                  onSelectionChanged: (value) => setState(() {
                    _useAlbum = value.first;
                    _resetStart();
                  }),
                ),
                if (_useAlbum)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_albumName ?? 'Choose an album'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: _pickAlbum,
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Only unsorted photos'),
                  subtitle: Text(
                    _useAlbum
                        ? 'Skip photos that are also in another album.'
                        : 'Skip photos that are already in an album.',
                  ),
                  value: _prefs.onlyUnsorted,
                  onChanged: (value) => setState(() {
                    _prefs = _prefs.copyWith(onlyUnsorted: value);
                    _resetStart();
                  }),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Tap to pick several albums'),
                  subtitle: const Text('A tap ticks an album and nothing moves on until you press Next.'),
                  value: _prefs.tapToMulti,
                  onChanged: (value) => setState(() => _prefs = _prefs.copyWith(tapToMulti: value)),
                ),
                const SizedBox(height: 12),
                Text('Order', style: textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<SorterOrderField>(
                  showSelectedIcon: false,
                  segments: [for (final f in SorterOrderField.values) ButtonSegment(value: f, label: Text(f.label, textAlign: TextAlign.center))],
                  selected: {_prefs.field},
                  onSelectionChanged: (value) => setState(() {
                    _prefs = _prefs.copyWith(field: value.first);
                    _resetStart();
                  }),
                ),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Newest first'), icon: Icon(Icons.arrow_downward_rounded)),
                    ButtonSegment(value: true, label: Text('Oldest first'), icon: Icon(Icons.arrow_upward_rounded)),
                  ],
                  selected: {_prefs.ascending},
                  onSelectionChanged: (value) => setState(() {
                    _prefs = _prefs.copyWith(ascending: value.first);
                    _resetStart();
                  }),
                ),
                const SizedBox(height: 20),
                Text('Start from', style: textTheme.titleSmall),
                _StartOption(
                  title: 'The beginning',
                  selected: _mode == _StartMode.beginning,
                  onTap: () => setState(() => _mode = _StartMode.beginning),
                ),
                if (_resumeMs != null)
                  _StartOption(
                    title: _useAlbum ? 'Where you left off in this album' : 'Where you left off',
                    subtitle: 'After ${DateFormat.yMMMd().add_jm().format(DateTime.fromMillisecondsSinceEpoch(_resumeMs!))}',
                    selected: _mode == _StartMode.resume,
                    onTap: () => setState(() => _mode = _StartMode.resume),
                  ),
                _StartOption(
                  title: _startId == null ? 'A photo you choose' : 'The photo you picked',
                  selected: _mode == _StartMode.picked,
                  trailing: TextButton(onPressed: canStart ? _pickStart : null, child: const Text('Choose photo')),
                  onTap: _startId == null ? (canStart ? _pickStart : null) : () => setState(() => _mode = _StartMode.picked),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(onPressed: canStart ? _start : null, icon: const Icon(Icons.play_arrow_rounded), label: const Text('Start sorting')),
                const SizedBox(height: 12),
                Text(
                  'Only photos on the server are shown. Photos you trash go to Immich\'s trash, not deleted for good.',
                  style: textTheme.bodySmall,
                ),
              ],
            ),
    );
  }
}

enum _StartMode { beginning, resume, picked }

class _StartOption extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool selected;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _StartOption({required this.title, this.subtitle, required this.selected, this.trailing, this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: selected ? Theme.of(context).colorScheme.primary : null),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: trailing,
      onTap: onTap,
    );
  }
}

/// A grid of every photo in the chosen order; tapping one makes it the first photo of the session.
class StartPhotoPickerPage extends StatelessWidget {
  final List<String> ids;

  const StartPhotoPickerPage({super.key, required this.ids});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Choose the first photo')),
      body: Scrollbar(
        interactive: true,
        child: GridView.builder(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisSpacing: 2, crossAxisSpacing: 2),
          itemCount: ids.length,
          itemBuilder: (context, i) => GestureDetector(
            onTap: () => Navigator.of(context).pop(ids[i]),
            child: _SmallCover(assetId: ids[i]),
          ),
        ),
      ),
    );
  }
}

class _SmallCover extends ConsumerWidget {
  final String? assetId;

  const _SmallCover({required this.assetId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final id = assetId;
    final asset = id == null ? null : ref.watch(sorterAssetProvider(id)).valueOrNull;
    return ColoredBox(color: scheme.surfaceContainerHighest, child: Thumbnail.fromAsset(asset: asset));
  }
}
