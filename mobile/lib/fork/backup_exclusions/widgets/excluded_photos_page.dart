import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/backup_exclusions/data/backup_exclusion_service.dart';
import 'package:immich_mobile/fork/backup_exclusions/data/backup_exclusion_sql.dart';
import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';
import 'package:immich_mobile/presentation/widgets/images/full_image.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the "Excluded photos" screen (root navigator, so no generated route is needed).
Future<void> openExcludedPhotos(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => const ExcludedPhotosPage()));

/// A card for the backup screen that opens [ExcludedPhotosPage], showing how many photos are excluded.
class ExcludedPhotosTile extends ConsumerStatefulWidget {
  const ExcludedPhotosTile({super.key});

  @override
  ConsumerState<ExcludedPhotosTile> createState() => _ExcludedPhotosTileState();
}

class _ExcludedPhotosTileState extends ConsumerState<ExcludedPhotosTile> {
  int? _count;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final state = await ref.read(backupExclusionServiceProvider).load();
    if (mounted) {
      setState(() => _count = state.entries.length);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(20)),
        side: BorderSide(color: scheme.outlineVariant, width: 1),
      ),
      elevation: 0,
      borderOnForeground: false,
      child: ListTile(
        minVerticalPadding: 18,
        title: Text('Excluded photos', style: Theme.of(context).textTheme.titleMedium),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Kept on this phone and never backed up',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_count != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(12)),
                child: Text(
                  '$_count',
                  style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w600),
                ),
              ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
        onTap: () async {
          await openExcludedPhotos(context);
          if (mounted) {
            unawaited(_refresh());
          }
        },
      ),
    );
  }
}

class ExcludedPhotosPage extends ConsumerStatefulWidget {
  const ExcludedPhotosPage({super.key});

  @override
  ConsumerState<ExcludedPhotosPage> createState() => _ExcludedPhotosPageState();
}

class _ExcludedPhotosPageState extends ConsumerState<ExcludedPhotosPage> {
  List<ExclusionEntry>? _entries;
  Map<String, LocalAsset> _assets = {};
  int _pruned = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load(prune: true));
  }

  Future<void> _load({bool prune = false}) async {
    final service = ref.read(backupExclusionServiceProvider);
    if (prune) {
      try {
        _pruned = await service.pruneMissing();
      } catch (_) {
        _pruned = 0;
      }
    }
    final state = await service.load();
    final entries = [...state.entries]..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    final assets = await BackupExclusionSql(ref.read(driftProvider)).localAssets(entries.map((e) => e.checksum));
    if (!mounted) {
      return;
    }
    setState(() {
      _entries = entries;
      _assets = assets;
    });
    if (_pruned > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Removed $_pruned ${_pruned == 1 ? 'entry' : 'entries'} for photos no longer on this phone')),
      );
      _pruned = 0;
    }
  }

  /// Opens the phone photo in the default gallery app (it can then be seen among its neighbours and deleted there).
  /// Falls back to a simple in-app viewer if no app handles it. Nothing is uploaded either way.
  Future<void> _open(LocalAsset asset, ExclusionEntry entry) async {
    if (Platform.isAndroid) {
      final kind = asset.type == AssetType.video ? 'video' : 'images';
      final uri = Uri.parse('content://media/external/$kind/media/${asset.id}');
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          return;
        }
      } catch (_) {}
    }
    if (!mounted) {
      return;
    }
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(builder: (_) => _LocalPhotoPage(asset: asset, title: entry.album)),
    );
  }

  Future<void> _allowAgain(ExclusionEntry entry) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Allow backup again?'),
        content: const Text('This photo will be uploaded the next time a backup runs, if its album is backed up.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Allow')),
        ],
      ),
    );
    if (ok != true) {
      return;
    }
    await ref.read(backupExclusionServiceProvider).remove({entry.checksum});
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    return Scaffold(
      appBar: AppBar(title: Text(entries == null ? 'Excluded photos' : 'Excluded photos (${entries.length})')),
      body: entries == null
          ? const Center(child: CircularProgressIndicator())
          : entries.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Nothing is excluded. When you empty the trash, photos that are still on this phone in a backed-up '
                  'album can be added here so they are not uploaded again.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              itemCount: entries.length,
              itemBuilder: (context, i) {
                final entry = entries[i];
                final asset = _assets[entry.checksum];
                return ListTile(
                  leading: SizedBox(
                    width: 52,
                    height: 52,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: asset == null
                          ? const ColoredBox(color: Colors.black12, child: Icon(Icons.image_not_supported_outlined))
                          : Thumbnail.fromAsset(asset: asset),
                    ),
                  ),
                  title: Text(entry.album.isEmpty ? 'Unknown album' : entry.album),
                  subtitle: Text(
                    'Excluded ${DateFormat.yMMMd().format(entry.addedAt)}${asset == null ? ' · not found on this phone' : ''}',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.cloud_upload_outlined),
                    tooltip: 'Allow backup again',
                    onPressed: () => unawaited(_allowAgain(entry)),
                  ),
                  onTap: asset == null ? null : () => unawaited(_open(asset, entry)),
                );
              },
            ),
    );
  }
}

/// Shows a phone photo full screen. It never uploads anything.
class _LocalPhotoPage extends StatelessWidget {
  final LocalAsset asset;
  final String title;

  const _LocalPhotoPage({required this.asset, required this.title});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(title.isEmpty ? 'Photo' : title),
      ),
      body: LayoutBuilder(
        builder: (context, box) => InteractiveViewer(
          maxScale: 5,
          child: Center(child: FullImage(asset, size: Size(box.maxWidth, box.maxHeight), fit: BoxFit.contain)),
        ),
      ),
    );
  }
}
