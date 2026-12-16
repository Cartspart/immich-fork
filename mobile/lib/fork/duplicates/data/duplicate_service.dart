import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/fork/duplicates/logic/duplicate_logic.dart';
import 'package:immich_mobile/fork/duplicates/model/duplicate_models.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/services/api.service.dart';

/// Talks to the server's duplicate endpoints with the app's own authenticated client (the generated API client is not
/// used, so this keeps working whatever the server version's model names are).
class DuplicateService {
  const DuplicateService();

  String get _base => Store.get(StoreKey.serverEndpoint);

  Future<List<DupGroup>> fetchGroups() async {
    final res = await NetworkRepository.client.get(Uri.parse('$_base/duplicates'), headers: ApiService.getRequestHeaders());
    if (res.statusCode != 200) throw 'The server answered ${res.statusCode}';
    return parseDuplicateGroups(jsonDecode(utf8.decode(res.bodyBytes)));
  }

  /// Marks the group as handled (the server forgets it was a duplicate set). Used for "keep all" and after deleting.
  Future<void> dismiss(String duplicateId) async {
    final http.Response res = await NetworkRepository.client.delete(
      Uri.parse('$_base/duplicates/$duplicateId'),
      headers: ApiService.getRequestHeaders(),
    );
    // 400 / 404: the server no longer has this group (it was dismissed earlier, e.g. before an Undo). Nothing to do.
    if (res.statusCode >= 300 && res.statusCode != 400 && res.statusCode != 404) {
      throw 'The server answered ${res.statusCode}';
    }
  }
}
