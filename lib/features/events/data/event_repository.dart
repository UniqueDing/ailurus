import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ailurus/features/events/domain/event_models.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class EventRepository {
  EventRepository({String? storagePath}) : _storagePath = storagePath;

  static const int _schemaVersion = 1;

  final StreamController<List<EventRecord>> _controller =
      StreamController<List<EventRecord>>.broadcast();
  final Map<String, EventRecord> _items = <String, EventRecord>{};
  Future<void>? _initFuture;
  String? _storagePath;
  Future<void> _mutationTail = Future<void>.value();

  Stream<List<EventRecord>> watchEvents() {
    return Stream<List<EventRecord>>.multi((multi) {
      _ensureInitialized()
          .then((_) {
            multi.add(_sortedValues());
          })
          .catchError((Object error, StackTrace stackTrace) {
            multi.addError(error, stackTrace);
          });

      final StreamSubscription<List<EventRecord>> subscription = _controller
          .stream
          .listen(multi.add, onError: multi.addError);
      multi.onCancel = () => subscription.cancel();
    });
  }

  Future<EventRecord?> getById(String id) async {
    await _ensureInitialized();
    return _items[id];
  }

  Future<void> save(EventRecord record) => _mutate((items) {
    items[record.id] = record;
  });

  Future<void> delete(String id) => _mutate((items) {
    items.remove(id);
  });

  Future<void> _mutate(void Function(Map<String, EventRecord>) change) {
    final Future<void> operation = _mutationTail.then((_) async {
      await _ensureInitialized();
      final Map<String, EventRecord> next = Map<String, EventRecord>.of(_items);
      change(next);
      await _persist(next);
      _items
        ..clear()
        ..addAll(next);
      _controller.add(_sortedValues());
    });
    _mutationTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<List<EventRecord>> all() async {
    await _ensureInitialized();
    return _sortedValues();
  }

  void close() {
    _controller.close();
  }

  List<EventRecord> _sortedValues() {
    final List<EventRecord> values = _items.values.toList();
    values.sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
    return values;
  }

  Future<void> _ensureInitialized() {
    return _initFuture ??= _loadFromDisk().catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      _initFuture = null;
      Error.throwWithStackTrace(error, stackTrace);
    });
  }

  Future<void> _loadFromDisk() async {
    if (_storagePath == null) {
      final Directory directory = await getApplicationSupportDirectory();
      _storagePath = p.join(directory.path, 'events.json');
    }
    final File file = File(_storagePath!);
    final String content;
    try {
      content = await file.readAsString();
    } on PathNotFoundException {
      return;
    }
    final Object? decoded = jsonDecode(content);
    final List<Object?> data;
    if (decoded is Map<String, Object?>) {
      if (decoded['data'] is! List<Object?> ||
          (decoded.containsKey('schemaVersion') &&
              decoded['schemaVersion'] != _schemaVersion)) {
        throw const FormatException('Invalid or unsupported event data');
      }
      data = decoded['data']! as List<Object?>;
    } else if (decoded is List<Object?>) {
      data = decoded;
    } else {
      throw const FormatException('Invalid event data');
    }
    final Map<String, EventRecord> loaded = <String, EventRecord>{};
    for (final Object? item in data) {
      final EventRecord? record = EventRecord.fromJson(item);
      if (record == null || loaded.containsKey(record.id)) {
        throw const FormatException('Invalid event record');
      }
      loaded[record.id] = record;
    }
    _items.addAll(loaded);
  }

  Future<void> _persist(Map<String, EventRecord> values) async {
    final String storagePath = _storagePath!;

    final File file = File(storagePath);
    final List<Map<String, Object?>> items = values.values
        .map((EventRecord item) => item.toJson())
        .toList();
    final Map<String, Object?> payload = <String, Object?>{
      'schemaVersion': _schemaVersion,
      'data': items,
    };
    final File temp = File('$storagePath.tmp');
    await temp.writeAsString(jsonEncode(payload), flush: true);
    await temp.rename(file.path);
  }
}
