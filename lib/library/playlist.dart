// ПЛЕЙЛИСТ
// Свои списки треков: имя и упорядоченный набор id. Порядок добавления
// сохраняем, поэтому внутри плейлиста треки идут так, как их добавили.
class Playlist {
  Playlist({required this.id, required this.name, List<String>? trackIds})
    : trackIds = trackIds ?? <String>[];

  final String id;
  String name;
  final List<String> trackIds;

  bool contains(String trackId) => trackIds.contains(trackId);

  void add(String trackId) {
    if (!trackIds.contains(trackId)) trackIds.add(trackId);
  }

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'tracks': trackIds};

  static Playlist? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    if (id is! String || name is! String) return null;
    final tracks = <String>[];
    final raw = json['tracks'];
    if (raw is List) {
      for (final item in raw) {
        if (item is String) tracks.add(item);
      }
    }
    return Playlist(id: id, name: name, trackIds: tracks);
  }
}
