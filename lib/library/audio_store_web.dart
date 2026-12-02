// Хранилище музыки в браузере: файлы лежат в IndexedDB, звук играет
// через blob-ссылку. Папку выбрать нельзя, поэтому путь здесь — подпись.
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:idb_shim/idb_browser.dart';
import 'package:web/web.dart' as web;

import '../l10n.dart';
import '../track.dart';
import 'audio_store_base.dart';
import 'track_meta.dart';

AudioStore createAudioStore() => WebAudioStore();

class WebAudioStore extends AudioStore {
  static const String _dbName = 'verve_music';
  static const String _storeName = 'tracks';

  Database? _db;
  // id → blob-ссылка: нужна, чтобы освобождать память при удалении трека.
  final Map<String, String> _urls = {};

  @override
  bool get supportsFolder => false;

  @override
  String get storageLabel =>
      L10n.t("Внутри приложения (браузер)", "Inside the app (browser)");

  @override
  Future<String> defaultFolder() async =>
      L10n.t("Браузер (IndexedDB)", "Browser (IndexedDB)");

  Future<Database> _open() async {
    final existing = _db;
    if (existing != null) return existing;
    final db = await idbFactoryBrowser.open(
      _dbName,
      version: 1,
      onUpgradeNeeded: (event) {
        final database = event.database;
        if (!database.objectStoreNames.contains(_storeName)) {
          database.createObjectStore(_storeName, keyPath: 'id');
        }
      },
    );
    _db = db;
    return db;
  }

  @override
  Future<List<Track>> load(String folder) async {
    final db = await _open();
    final txn = db.transaction(_storeName, idbModeReadOnly);
    final rows = await txn.objectStore(_storeName).getAll();
    await txn.completed;
    final records = rows.whereType<Map>().toList()
      ..sort((a, b) {
        final left = (a['addedAt'] as num?)?.toInt() ?? 0;
        final right = (b['addedAt'] as num?)?.toInt() ?? 0;
        return left.compareTo(right);
      });
    final tracks = <Track>[];
    final upgrades = <String, Map<String, Object?>>{};
    for (final record in records) {
      final id = record['id'] as String?;
      final name = record['name'] as String?;
      final bytes = _asBytes(record['bytes']);
      if (id == null || name == null || bytes == null || bytes.isEmpty) {
        continue;
      }
      var title = record['title'] as String?;
      var artist = record['artist'] as String?;
      var durationMs = (record['durationMs'] as num?)?.toInt();
      var artwork = _asBytes(record['artwork']);
      // Записи, сохранённые до появления парсера тегов или обложек,
      // дочитываем сейчас и запоминаем результат.
      if (record['tagged'] != true || record['artworkChecked'] != true) {
        final meta = readTrackMeta(MemoryByteSource(bytes));
        if (record['tagged'] != true) {
          title = meta.title ?? title;
          artist = meta.artist ?? artist;
          durationMs = meta.duration?.inMilliseconds ?? durationMs;
        }
        artwork = meta.artwork ?? artwork;
        upgrades[id] = {
          'title': title,
          'artist': artist,
          'durationMs': durationMs,
          'tagged': true,
          'artwork': artwork,
          'artworkChecked': true,
        };
      }
      final url = _urlFor(id, name, bytes);
      tracks.add(
        Track(
          id: id,
          title: title ?? name,
          artist: artist ?? L10n.t("Неизвестный исполнитель", "Unknown artist"),
          origin: TrackOrigin.blob,
          location: url,
          fileName: name,
          duration: durationMs == null
              ? null
              : Duration(milliseconds: durationMs),
          artwork: artwork,
        ),
      );
    }
    if (upgrades.isNotEmpty) await _patch(upgrades);
    return tracks;
  }

  // Дописываем недостающие теги в уже сохранённые записи.
  Future<void> _patch(Map<String, Map<String, Object?>> patches) async {
    final db = await _open();
    final txn = db.transaction(_storeName, idbModeReadWrite);
    final store = txn.objectStore(_storeName);
    for (final entry in patches.entries) {
      final existing = await store.getObject(entry.key);
      if (existing is! Map) continue;
      final updated = Map<String, Object?>.from(existing);
      updated.addAll(entry.value);
      await store.put(updated);
    }
    await txn.completed;
  }

  @override
  Future<List<Track>> store(List<PickedAudio> files, String folder) async {
    final db = await _open();
    final txn = db.transaction(_storeName, idbModeReadWrite);
    final store = txn.objectStore(_storeName);
    final added = <Track>[];
    for (final file in files) {
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) continue;
      final id = _idFor(file.name, bytes.length);
      final meta = readTrackMeta(MemoryByteSource(bytes));
      final parsed = Track.fromFileName(
        id: id,
        fileName: file.name,
        origin: TrackOrigin.blob,
        location: "",
        title: meta.title,
        artist: meta.artist,
        duration: meta.duration,
        artwork: meta.artwork,
      );
      await store.put({
        'id': id,
        'name': file.name,
        'title': parsed.title,
        'artist': parsed.artist,
        'durationMs': meta.duration?.inMilliseconds,
        'tagged': true,
        'artwork': meta.artwork,
        'artworkChecked': true,
        'size': bytes.length,
        'addedAt': DateTime.now().millisecondsSinceEpoch,
        'bytes': bytes,
      });
      final url = _urlFor(id, file.name, bytes);
      added.add(
        Track(
          id: id,
          title: parsed.title,
          artist: parsed.artist,
          origin: TrackOrigin.blob,
          location: url,
          fileName: file.name,
          duration: parsed.duration,
          artwork: parsed.artwork,
        ),
      );
    }
    await txn.completed;
    return added;
  }

  // В браузере встроенные примеры уже доступны как ассеты, копировать
  // их в IndexedDB не нужно.
  @override
  Future<int> seedSamples(String folder, List<PickedAudio> files) async => 0;

  @override
  Future<void> moveAll(String from, String to) async {
    // В браузере переносить нечего: файлы уже внутри приложения.
  }

  @override
  Future<void> remove(Track track) async {
    if (track.origin != TrackOrigin.blob) return;
    final db = await _open();
    final txn = db.transaction(_storeName, idbModeReadWrite);
    await txn.objectStore(_storeName).delete(track.id);
    await txn.completed;
    final url = _urls.remove(track.id);
    if (url != null) web.URL.revokeObjectURL(url);
  }

  String _idFor(String name, int size) => "web:$name:$size";

  String _urlFor(String id, String name, Uint8List bytes) {
    final existing = _urls[id];
    if (existing != null) return existing;
    final blob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: _mimeFor(name)),
    );
    final url = web.URL.createObjectURL(blob);
    _urls[id] = url;
    return url;
  }

  Uint8List? _asBytes(Object? value) {
    if (value is Uint8List) return value;
    if (value is List<int>) return Uint8List.fromList(value);
    if (value is List) {
      return Uint8List.fromList(value.map((e) => (e as num).toInt()).toList());
    }
    return null;
  }

  String _mimeFor(String name) {
    final dot = name.lastIndexOf('.');
    final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    return switch (ext) {
      'mp3' => 'audio/mpeg',
      'wav' => 'audio/wav',
      'm4a' => 'audio/mp4',
      'aac' => 'audio/aac',
      'flac' => 'audio/flac',
      'ogg' || 'opus' => 'audio/ogg',
      _ => 'application/octet-stream',
    };
  }
}
