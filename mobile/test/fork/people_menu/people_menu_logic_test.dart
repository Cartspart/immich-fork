import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/person.model.dart';
import 'package:immich_mobile/fork/people_menu/logic/people_menu_logic.dart';

void main() {
  test('favourites first, everyone else keeps their order', () {
    const a = Person(id: 'a', name: 'A');
    const b = Person(id: 'b', name: 'B', isFavorite: true);
    const c = Person(id: 'c', name: 'C');
    const d = Person(id: 'd', name: 'D', isFavorite: true);
    expect(favoritesFirst([a, b, c, d]).map((p) => p.id), ['b', 'd', 'a', 'c']);
  });

  test('merge candidates exclude the person themselves', () {
    const a = Person(id: 'a', name: 'A');
    const b = Person(id: 'b', name: 'B');
    expect(mergeCandidates([a, b], a), [b]);
  });
}
