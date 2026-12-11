import 'dart:convert';
import 'dart:io';

import 'package:ailurus/core/calendar/calendar_type.dart';
import 'package:ailurus/features/events/data/event_repository.dart';
import 'package:ailurus/features/events/domain/event_models.dart';
import 'package:flutter_test/flutter_test.dart';

EventRecord event(String id) => EventRecord(
  id: id,
  type: EventType.birthday,
  title: id,
  personName: null,
  calendarType: CalendarType.gregorian,
  sourceYear: 2000,
  sourceMonth: 1,
  sourceDay: 1,
  isLeapMonth: false,
  timezone: 'UTC',
  note: null,
  reminderPolicy: const ReminderPolicy(),
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  late Directory directory;
  late File file;
  late EventRepository repository;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('event_repository_test');
    file = File('${directory.path}/events.json');
    repository = EventRepository(storagePath: file.path);
  });

  tearDown(() async {
    repository.close();
    await directory.delete(recursive: true);
  });

  test(
    'corrupt data is preserved, errors propagate, and load can retry',
    () async {
      const String corrupt = '{"data": [invalid';
      await file.writeAsString(corrupt);
      await expectLater(repository.watchEvents().first, throwsFormatException);
      await expectLater(repository.save(event('new')), throwsFormatException);
      await expectLater(repository.delete('old'), throwsFormatException);
      expect(await file.readAsString(), corrupt);

      await file.writeAsString(jsonEncode(<String, Object>{'data': []}));
      await repository.save(event('new'));
      expect((await repository.all()).single.id, 'new');
    },
  );

  test('invalid records are not discarded or overwritten', () async {
    const String corrupt = '{"data": [{}]}';
    await file.writeAsString(corrupt);
    await expectLater(repository.all(), throwsFormatException);
    await expectLater(repository.save(event('new')), throwsFormatException);
    expect(await file.readAsString(), corrupt);
  });

  test(
    'failed writes leave disk and stream state unchanged and can retry',
    () async {
      await repository.save(event('old'));
      final String original = await file.readAsString();
      final Directory blockedTemp = Directory('${file.path}.tmp');
      await blockedTemp.create();
      final List<List<EventRecord>> emissions = <List<EventRecord>>[];
      final subscription = repository.watchEvents().listen(emissions.add);
      await Future<void>.delayed(Duration.zero);

      await expectLater(
        repository.save(event('new')),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        repository.delete('old'),
        throwsA(isA<FileSystemException>()),
      );
      expect(await file.readAsString(), original);
      expect((await repository.all()).map((e) => e.id), <String>['old']);
      expect(emissions.length, 1);

      await blockedTemp.delete();
      await Future.wait(<Future<void>>[
        repository.save(event('new')),
        repository.delete('old'),
      ]);
      expect((await repository.all()).map((e) => e.id), <String>['new']);
      final EventRepository reloaded = EventRepository(storagePath: file.path);
      expect((await reloaded.all()).single.id, 'new');
      reloaded.close();
      await subscription.cancel();
    },
  );
}
