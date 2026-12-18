import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/person.model.dart';
import 'package:immich_mobile/fork/diagnostics/fork_diagnostics.dart';
import 'package:immich_mobile/fork/people_menu/data/people_menu_service.dart';
import 'package:immich_mobile/fork/people_menu/logic/people_menu_logic.dart';
import 'package:immich_mobile/fork/people_menu/widgets/feature_photo_picker.dart';
import 'package:immich_mobile/fork/people_menu/widgets/merge_picker.dart';
import 'package:immich_mobile/utils/people.utils.dart';

// FORK(people-menu): the menu that pops up where you hold a face in Library > People.

enum _Action { name, birthday, feature, hide, merge, favorite }

Future<void> showPersonMenu(
  BuildContext context,
  WidgetRef ref, {
  required Person person,
  required List<Person> everyone,
  required Offset at,
}) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final choice = await showMenu<_Action>(
    context: context,
    position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      PopupMenuItem(
        value: _Action.name,
        child: _Row(Icons.edit_outlined, person.name.isEmpty ? 'Add name' : 'Rename'),
      ),
      PopupMenuItem(
        value: _Action.birthday,
        child: _Row(Icons.cake_outlined, person.birthDate == null ? 'Add birthday' : 'Change birthday'),
      ),
      const PopupMenuItem(value: _Action.feature, child: _Row(Icons.face_retouching_natural_outlined, 'Change featured photo')),
      const PopupMenuItem(value: _Action.hide, child: _Row(Icons.visibility_off_outlined, 'Hide person')),
      const PopupMenuItem(value: _Action.merge, child: _Row(Icons.merge_type_rounded, 'Merge with…')),
      PopupMenuItem(
        value: _Action.favorite,
        child: _Row(
          person.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          person.isFavorite ? 'Remove from favorites' : 'Favorite',
        ),
      ),
    ],
  );
  if (choice == null || !context.mounted) return;
  final service = ref.read(peopleMenuServiceProvider);
  final messenger = ScaffoldMessenger.of(context);
  final label = person.name.isEmpty ? 'This person' : person.name;

  Future<void> run(Future<void> Function() action, String doneMessage, {SnackBarAction? undo}) async {
    try {
      await action();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(doneMessage), action: undo, duration: const Duration(seconds: 4)));
    } catch (e) {
      ForkDiagnostics.event('people', 'menu action failed');
      messenger.showSnackBar(SnackBar(content: Text('Could not do that: $e')));
    }
  }

  switch (choice) {
    case _Action.name:
      await showNameEditModal(context, person);
    case _Action.birthday:
      await showBirthdayEditModal(context, person);
    case _Action.feature:
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FeaturePhotoPicker(person: person)));
    case _Action.hide:
      await run(
        () => service.setHidden(person.id, true),
        '$label hidden',
        undo: SnackBarAction(label: 'Undo', onPressed: () => unawaited(service.setHidden(person.id, false))),
      );
    case _Action.merge:
      final other = await pickMergePerson(context, mergeCandidates(everyone, person), person);
      if (other != null) {
        await run(() => service.merge(person.id, other.id), 'Merged ${other.name.isEmpty ? 'person' : other.name} into $label');
      }
    case _Action.favorite:
      await run(
        () => service.setFavorite(person.id, !person.isFavorite),
        person.isFavorite ? '$label removed from favorites' : '$label added to favorites',
      );
  }
}

class _Row extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Row(this.icon, this.text);

  @override
  Widget build(BuildContext context) => Row(children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(text)]);
}
