import 'package:flutter/material.dart';
import 'package:immich_mobile/domain/models/person.model.dart';
import 'package:immich_mobile/presentation/widgets/images/remote_image_provider.dart';
import 'package:immich_mobile/utils/image_url_builder.dart';

/// FORK(people-menu): pick who to merge into [keep], then confirm. Returns the chosen person, or null if cancelled.
/// The warning shown before every merge. [what] says what is about to happen; the "can't be undone" part is always there.
Future<bool> confirmMerge(BuildContext context, String what) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Merge people?'),
      content: Text('$what\n\nThis can\'t be undone.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text('Merge', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
        ),
      ],
    ),
  );
  return ok == true;
}

Future<Person?> pickMergePerson(BuildContext context, List<Person> candidates, Person keep) async {
  final picked = await showModalBottomSheet<Person>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _MergeList(candidates: candidates, keep: keep),
  );
  if (picked == null || !context.mounted) return null;
  final keepName = keep.name.isEmpty ? 'this person' : keep.name;
  final otherName = picked.name.isEmpty ? 'the selected person' : picked.name;
  final ok = await confirmMerge(context, 'All photos of $otherName will be moved to $keepName, and $otherName will be removed.');
  return ok ? picked : null;
}

class _MergeList extends StatefulWidget {
  final List<Person> candidates;
  final Person keep;

  const _MergeList({required this.candidates, required this.keep});

  @override
  State<_MergeList> createState() => _MergeListState();
}

class _MergeListState extends State<_MergeList> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final shown = widget.candidates.where((p) => p.name.toLowerCase().contains(_filter.toLowerCase())).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Merge ${widget.keep.name.isEmpty ? 'this person' : widget.keep.name} with…',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Filter people'),
              onChanged: (v) => setState(() => _filter = v),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final p = shown[i];
                return ListTile(
                  leading: CircleAvatar(
                    backgroundImage: RemoteImageProvider(url: getFaceThumbnailUrl(p.id, updatedAt: p.updatedAt)),
                  ),
                  title: Text(p.name.isEmpty ? 'Unnamed' : p.name),
                  onTap: () => Navigator.pop(context, p),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
