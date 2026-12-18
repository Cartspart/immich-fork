import 'package:immich_mobile/domain/models/person.model.dart';

/// Favourite people first; everyone keeps the order they already had (named first, then by face count).
List<Person> favoritesFirst(List<Person> people) => [
  ...people.where((p) => p.isFavorite),
  ...people.where((p) => !p.isFavorite),
];

/// People that can be merged into [person]: everyone else on screen.
List<Person> mergeCandidates(List<Person> people, Person person) => people.where((p) => p.id != person.id).toList();
