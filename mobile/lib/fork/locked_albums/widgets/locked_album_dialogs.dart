import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_album_service.dart';
import 'package:immich_mobile/fork/locked_albums/logic/locked_album_logic.dart';

/// Asks for a name; null when cancelled. The name stays on this phone.
Future<String?> askAlbumName(BuildContext context, {String title = 'New private album', String initial = ''}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Album name', helperText: 'Stays on this phone only'),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim().isEmpty ? null : v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(ctx, controller.text.trim().isEmpty ? null : controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    ),
  ).whenComplete(controller.dispose);
}

/// Pick one or several private albums (or make a new one) for [checksums]. Returns true when something was added.
Future<bool> showLockedAlbumPicker(BuildContext context, WidgetRef ref, Set<String> checksums) async {
  if (checksums.isEmpty) {
    return false;
  }
  final result = await showModalBottomSheet<_PickResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _Picker(checksums: checksums),
  );
  if (result == null || !context.mounted) {
    return false;
  }
  final controller = ref.read(lockedAlbumsProvider.notifier);
  var ids = {...result.albumIds};
  if (result.newName != null) {
    ids.add(await controller.create(result.newName!));
  }
  if (ids.isEmpty) {
    return false;
  }
  await controller.add(ids, checksums);
  if (context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(ids.length == 1 ? 'Added to private album' : 'Added to ${ids.length} private albums')));
  }
  return true;
}

class _PickResult {
  final Set<String> albumIds;
  final String? newName;

  const _PickResult(this.albumIds, this.newName);
}

class _Picker extends ConsumerStatefulWidget {
  final Set<String> checksums;

  const _Picker({required this.checksums});

  @override
  ConsumerState<_Picker> createState() => _PickerState();
}

class _PickerState extends ConsumerState<_Picker> {
  final Set<String> _chosen = {};
  String? _newName;

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(lockedAlbumsProvider).valueOrNull;
    final albums = view?.sorted ?? const [];
    final count = _chosen.length + (_newName == null ? 0 : 1);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Row(
            children: [
              Expanded(child: Text('Add to private album', style: Theme.of(context).textTheme.titleMedium)),
              TextButton.icon(
                onPressed: () async {
                  final name = await askAlbumName(context);
                  if (name != null) {
                    setState(() => _newName = name);
                  }
                },
                icon: const Icon(Icons.add_rounded),
                label: const Text('New album'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              if (_newName != null)
                CheckboxListTile(
                  value: true,
                  onChanged: (_) => setState(() => _newName = null),
                  secondary: const Icon(Icons.fiber_new_rounded),
                  title: Text(_newName!),
                  subtitle: const Text('New album'),
                ),
              for (final a in albums)
                CheckboxListTile(
                  value: _chosen.contains(a.id),
                  onChanged: (v) => setState(() => v == true ? _chosen.add(a.id) : _chosen.remove(a.id)),
                  secondary: const Icon(Icons.photo_album_outlined),
                  title: Text(lockedAlbumLabel(a.id, view?.names ?? const {})),
                  subtitle: Text(
                    widget.checksums.every(a.checksums.contains) ? 'Already in here' : '${a.checksums.length} photos',
                  ),
                ),
              if (albums.isEmpty && _newName == null)
                const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No private albums yet. Make one with New album.'))),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: count == 0 ? null : () => Navigator.pop(context, _PickResult(_chosen, _newName)),
              child: Text(count == 0 ? 'Choose albums' : count == 1 ? 'Add to 1 album' : 'Add to $count albums'),
            ),
          ),
        ),
      ],
    );
  }
}
