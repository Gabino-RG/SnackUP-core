/// A connection only invalidates data owned by the subscribed portal.
/// The authoritative values are always retrieved over authenticated REST.
class RealtimeTopics {
  RealtimeTopics.kitchen(String businessId)
    : reviews = false,
      names = ['business:$businessId:orders', 'business:$businessId'];

  RealtimeTopics.admin() : reviews = true, names = const ['admin:reviews'];

  final bool reviews;
  final List<String> names;
  final _seen = <String>{};

  bool confirms(Object? topics) =>
      topics is List &&
      topics.length == names.length &&
      names.every(topics.contains);

  bool accepts(Map<dynamic, dynamic> message) {
    if (!names.contains(message['topic'])) return false;
    if (reviews) {
      final data = message['data'];
      if (message['type'] != 'reviews.changed' ||
          data is! Map ||
          data.isNotEmpty) {
        return false;
      }
    } else if (message['type'] == 'product.updated') {
      // A product mutation is projected onto the assigned business topic.
      // No product fields or credentials are transported by that signal.
      final data = message['data'];
      if (message['topic'] != names.last || data is! Map || data.isNotEmpty) {
        return false;
      }
    } else if (!const [
      'order.created',
      'order.updated',
      'business.updated',
    ].contains(message['type'])) {
      return false;
    }
    final id = message['id'];
    if (id is! String || id.isEmpty || !_seen.add(id)) return false;
    if (_seen.length > 1000) _seen.remove(_seen.first);
    return true;
  }
}
