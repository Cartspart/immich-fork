/// Orders [albums] for the grid: albums the user has already arranged keep that order; albums that are not in
/// [savedOrder] (new ones) come first, in the order given. Ids in [savedOrder] that no longer exist are dropped.
List<T> orderAlbums<T>(List<T> albums, List<String> savedOrder, String Function(T) idOf) {
  final byId = {for (final album in albums) idOf(album): album};
  final saved = {...savedOrder};
  return [
    for (final album in albums)
      if (!saved.contains(idOf(album))) album,
    for (final id in savedOrder.toSet())
      if (byId.containsKey(id)) byId[id] as T,
  ];
}

/// A copy of [items] with the item at [from] moved so that it ends up at index [to].
List<T> moveItem<T>(List<T> items, int from, int to) {
  if (from < 0 || from >= items.length || to < 0 || to >= items.length || from == to) {
    return List<T>.of(items);
  }
  final result = List<T>.of(items);
  final item = result.removeAt(from);
  result.insert(to, item);
  return result;
}
