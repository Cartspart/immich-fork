import 'package:flutter/material.dart';
import 'package:immich_mobile/fork/duplicates/widgets/duplicate_review_page.dart';

/// FORK(duplicates): the entry button shown in Settings > Free up space.
class ReviewDuplicatesCard extends StatelessWidget {
  const ReviewDuplicatesCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: ListTile(
          leading: const Icon(Icons.difference_outlined),
          title: const Text('Review duplicates'),
          subtitle: const Text('Compare near-identical photos Immich found and choose which to keep'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DuplicateReviewPage())),
        ),
      ),
    );
  }
}
