import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/theme_extensions.dart';
import 'package:immich_mobile/fork/device_albums/data/recents_timeline_query.dart';
import 'package:immich_mobile/fork/device_albums/providers/device_albums.provider.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/pages/common/large_leading_tile.dart';
import 'package:immich_mobile/presentation/widgets/images/local_album_thumbnail.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';
import 'package:immich_mobile/routing/router.dart';

/// The body of the "On this device" screen: "Recents" first, then synced albums, then the rest.
class DeviceAlbumsSliverList extends ConsumerWidget {
  const DeviceAlbumsSliverList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sections = ref.watch(deviceAlbumSectionsProvider);

    return sections.when(
      loading: () => const SliverToBoxAdapter(
        child: Center(
          child: Padding(padding: EdgeInsets.all(20.0), child: CircularProgressIndicator()),
        ),
      ),
      error: (error, stack) => SliverToBoxAdapter(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Text('Error loading albums: $error', style: TextStyle(color: context.colorScheme.error)),
          ),
        ),
      ),
      data: (data) {
        final rows = <_Row>[
          const _RecentsRow(),
          if (data.synced.isNotEmpty) ...[
            _HeaderRow('Synced', data.synced.length),
            for (final album in data.synced) _AlbumRow(album, synced: true),
          ],
          if (data.notSynced.isNotEmpty) ...[
            _HeaderRow('Not synced', data.notSynced.length),
            for (final album in data.notSynced) _AlbumRow(album, synced: false),
          ],
        ];

        return SliverPadding(
          padding: const EdgeInsets.all(18.0),
          sliver: SliverList.builder(itemCount: rows.length, itemBuilder: (_, index) => rows[index].build(context)),
        );
      },
    );
  }
}

sealed class _Row {
  const _Row();
  Widget build(BuildContext context);
}

class _HeaderRow extends _Row {
  final String title;
  final int count;

  const _HeaderRow(this.title, this.count);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 8),
    child: Text(
      '$title · $count',
      style: context.textTheme.labelLarge?.copyWith(color: context.colorScheme.onSurfaceSecondary),
    ),
  );
}

class _RecentsRow extends _Row {
  const _RecentsRow();

  @override
  Widget build(BuildContext context) => const _RecentsTile();
}

class _AlbumRow extends _Row {
  final LocalAlbum album;
  final bool synced;

  const _AlbumRow(this.album, {required this.synced});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8.0),
    child: LargeLeadingTile(
      leadingPadding: const EdgeInsets.only(right: 16),
      leading: SizedBox(
        width: 80,
        height: 80,
        child: Stack(
          fit: StackFit.expand,
          children: [
            LocalAlbumThumbnail(albumId: album.id),
            Positioned(right: 4, bottom: 4, child: SyncBadge(synced: synced)),
          ],
        ),
      ),
      title: Text(album.name, style: context.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
      subtitle: Text(
        context.t.items_count(count: album.assetCount),
        style: context.textTheme.bodyMedium?.copyWith(color: context.colorScheme.onSurfaceSecondary),
      ),
      onTap: () => context.pushRoute(LocalTimelineRoute(album: album)),
    ),
  );
}

/// Corner badge on an album thumbnail: cloud = synced (backed up), crossed-out cloud = not synced. Same icons the
/// photo grid uses for server-backed and device-only photos.
class SyncBadge extends StatelessWidget {
  final bool synced;

  const SyncBadge({super.key, required this.synced});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), shape: BoxShape.circle),
    child: Padding(
      padding: const EdgeInsets.all(3),
      child: Icon(synced ? Icons.cloud_outlined : Icons.cloud_off_outlined, size: 16, color: Colors.white),
    ),
  );
}

class _RecentsTile extends ConsumerWidget {
  const _RecentsTile();

  // A throwaway album value: only used to open the shared device-album timeline page, which recognises the id.
  static final LocalAlbum _recents = LocalAlbum(id: recentsAlbumId, name: 'Recents', updatedAt: DateTime.now());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(recentsCountProvider).valueOrNull;
    final thumbnail = ref.watch(recentsThumbnailProvider).valueOrNull;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0),
      child: LargeLeadingTile(
        leadingPadding: const EdgeInsets.only(right: 16),
        leading: SizedBox(
          width: 80,
          height: 80,
          child: thumbnail == null
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.colorScheme.surfaceContainer,
                    borderRadius: const BorderRadius.all(Radius.circular(16)),
                  ),
                  child: Icon(Icons.history, size: 24, color: context.primaryColor),
                )
              : ClipRRect(
                  borderRadius: const BorderRadius.all(Radius.circular(16)),
                  child: Thumbnail.fromAsset(asset: thumbnail),
                ),
        ),
        title: Text('Recents', style: context.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
        subtitle: Text(
          count == null ? 'All photos on this device' : '${context.t.items_count(count: count)} · all photos',
          style: context.textTheme.bodyMedium?.copyWith(color: context.colorScheme.onSurfaceSecondary),
        ),
        onTap: () => context.pushRoute(LocalTimelineRoute(album: _recents)),
      ),
    );
  }
}
