import 'dart:async';
import 'dart:io';

import 'package:ailurus/core/calendar/calendar_type.dart';
import 'package:ailurus/features/events/application/android_calendar.dart';
import 'package:ailurus/features/events/data/event_repository.dart';
import 'package:ailurus/features/events/domain/event_models.dart';
import 'package:ailurus/features/events/domain/occurrence_calculator.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ailurus/android_calendar_test');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  Map<String, Object?> currentStatus = {
    'calendarId': 42,
    'hasPermission': true,
  };
  Object? Function(MethodCall)? override;

  EventRecord event({
    CalendarType calendarType = CalendarType.gregorian,
    int month = 6,
    int day = 15,
    Feb29Policy feb29Policy = Feb29Policy.feb28,
    ReminderPolicy reminderPolicy = const ReminderPolicy(),
  }) => EventRecord(
    id: 'event-1',
    type: EventType.birthday,
    title: 'Title',
    personName: 'Name',
    calendarType: calendarType,
    sourceYear: 2000,
    sourceMonth: month,
    sourceDay: day,
    isLeapMonth: false,
    timezone: 'local',
    note: 'private note',
    reminderPolicy: reminderPolicy,
    feb29Policy: feb29Policy,
    createdAt: DateTime(2020),
    updatedAt: DateTime(2020),
  );

  AndroidCalendar calendar(
    DateTime now, {
    bool supported = true,
    Future<List<EventRecord>> Function()? readEvents,
  }) => AndroidCalendar(
    channel: channel,
    clock: () => now,
    supported: supported,
    readEvents: readEvents,
  );

  setUp(() {
    calls.clear();
    currentStatus = {'calendarId': 42, 'hasPermission': true};
    override = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (override != null) return override!(call);
      return switch (call.method) {
        'status' => currentStatus,
        'listCalendars' => <Object?>[
          {'id': 42, 'name': 'Work', 'account': 'Local'},
        ],
        'upsert' || 'upsertGroup' || 'remove' => true,
        _ => null,
      };
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'status, choices, selection and removal use the channel contract',
    () async {
      final service = calendar(DateTime(2025));
      final status = await service.status();
      expect(status.calendarId, 42);
      expect(status.hasPermission, isTrue);
      expect(status.pendingCount, 0);
      final choices = await service.listCalendars();
      expect(
        [choices.single.id, choices.single.name, choices.single.account],
        [42, 'Work', 'Local'],
      );
      await service.setCalendar(null);
      expect(calls.last.arguments, {'calendarId': null});
      expect(await service.remove('event-1'), isTrue);
      expect(calls.last.arguments, {'eventId': 'event-1'});
    },
  );

  test('status reports pending count and validates present values', () async {
    final service = calendar(DateTime(2025));
    currentStatus['pendingCount'] = 3;
    expect((await service.status()).pendingCount, 3);
    for (final invalid in [null, -1, '3']) {
      currentStatus['pendingCount'] = invalid;
      await expectLater(service.status(), throwsA(isA<PlatformException>()));
    }
  });

  test('retry returns the native remaining count', () async {
    override = (call) => switch (call.method) {
      'status' => currentStatus,
      'pendingUpsertIds' => <String>[],
      'retryPending' => 2,
      _ => null,
    };
    expect(await calendar(DateTime(2025)).retryPending(), 2);
    expect(calls.map((c) => c.method), [
      'status',
      'pendingUpsertIds',
      'retryPending',
    ]);
    expect(calls.last.arguments, {'selectionToken': null});
    override = (call) => switch (call.method) {
      'status' => currentStatus,
      'pendingUpsertIds' => <String>[],
      _ => null,
    };
    await expectLater(
      calendar(DateTime(2025)).retryPending(),
      throwsA(isA<PlatformException>()),
    );
  });

  test('retry refreshes current records and removes confirmed missing records with one token', () async {
    currentStatus['selectionToken'] = 'generation-1';
    override = (call) => switch (call.method) {
      'status' => currentStatus,
      'pendingUpsertIds' => ['event-1', 'deleted'],
      'upsert' || 'remove' => true,
      'retryPending' => 0,
      _ => null,
    };
    final service = calendar(
      DateTime(2025),
      readEvents: () async => [event().copyWith(title: 'Edited')],
    );
    expect(await service.retryPending(), 0);
    expect(calls.map((c) => c.method), [
      'status',
      'pendingUpsertIds',
      'upsert',
      'remove',
      'retryPending',
    ]);
    for (final call in calls.skip(1)) {
      expect((call.arguments as Map)['selectionToken'], 'generation-1');
    }
    expect((calls[2].arguments as Map)['title'], 'Edited');
    expect((calls[3].arguments as Map)['eventId'], 'deleted');
  });

  test(
    'retry defers upserts on repository read failure but retries removals',
    () async {
      override = (call) => switch (call.method) {
        'status' => currentStatus,
        'pendingUpsertIds' => ['event-1'],
        'retryPending' => 1,
        _ => throw StateError('unexpected mutation'),
      };
      final directory = await Directory.systemTemp.createTemp('calendar-test-');
      final file = File('${directory.path}/events.json');
      await file.writeAsString('{invalid');
      final repository = EventRepository(storagePath: file.path);
      try {
        final service = calendar(DateTime(2025), readEvents: repository.all);
        expect(await service.retryPending(), 1);
        expect(calls.map((c) => c.method), [
          'status',
          'pendingUpsertIds',
          'retryPending',
        ]);
      } finally {
        repository.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test('retry continues after an individual reconciliation failure', () async {
    override = (call) {
      switch (call.method) {
        case 'status':
          return currentStatus;
        case 'pendingUpsertIds':
          return ['event-1', 'deleted'];
        case 'upsert':
          throw PlatformException(code: 'reminder_limit');
        case 'remove':
          return true;
        case 'retryPending':
          return 1;
      }
      return null;
    };
    final service = calendar(DateTime(2025), readEvents: () async => [event()]);
    expect(await service.retryPending(), 1);
    expect(calls.map((c) => c.method), [
      'status',
      'pendingUpsertIds',
      'upsert',
      'remove',
      'retryPending',
    ]);
  });

  test(
    'normal upserts carry the selected token for both event types',
    () async {
      currentStatus['selectionToken'] = 'generation-1';
      final service = calendar(DateTime(2025));
      await service.upsert(event());
      expect((calls.last.arguments as Map)['selectionToken'], 'generation-1');
      await service.upsert(event(calendarType: CalendarType.chineseLunar));
      expect(calls.last.method, 'upsertGroup');
      expect((calls.last.arguments as Map)['selectionToken'], 'generation-1');
    },
  );

  test('mutations serialize and the queue recovers after a failure', () async {
    final gate = Completer<void>();
    final started = Completer<void>();
    override = (call) {
      if (call.method == 'status') return currentStatus;
      if (call.method == 'upsert') {
        started.complete();
        return gate.future.then(
          (_) => throw PlatformException(code: 'calendar_changed'),
        );
      }
      if (call.method == 'remove') return true;
      if (call.method == 'pendingUpsertIds') return <String>[];
      if (call.method == 'retryPending') return 0;
      return null;
    };
    final service = calendar(DateTime(2025));
    final first = service.upsert(event());
    final failure = expectLater(
      first,
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'calendar_changed',
        ),
      ),
    );
    await started.future;
    final second = service.remove('event-1');
    final third = service.setCalendar(42);
    final fourth = service.forgetExports();
    final fifth = service.retryPending();
    expect(calls.map((c) => c.method), ['status', 'upsert']);
    gate.complete();
    await failure;
    expect(await second, isTrue);
    await third;
    await fourth;
    expect(await fifth, 0);
    expect(calls.map((c) => c.method), [
      'status',
      'upsert',
      'remove',
      'setCalendar',
      'forgetExports',
      'status',
      'pendingUpsertIds',
      'retryPending',
    ]);
  });

  test('retry preserves sanitized failure reasons', () async {
    override = (_) => throw PlatformException(
      code: 'reminder_limit',
      message: 'private native message',
      details: 'private details',
    );
    await expectLater(
      calendar(DateTime(2025)).retryPending(),
      throwsA(
        isA<PlatformException>()
            .having((e) => e.code, 'code', 'reminder_limit')
            .having((e) => e.message, 'message', isNot(contains('private')))
            .having((e) => e.details, 'details', isNull),
      ),
    );
  });

  test('today remains today after the configured time and only approved fields are sent', () async {
    final service = calendar(DateTime(2025, 6, 15, 23));
    expect(
      await service.upsert(
        event(
          reminderPolicy: const ReminderPolicy(
            offsetsInDays: [],
            localTime: '09:30',
          ),
        ),
      ),
      isTrue,
    );
    expect(calls.map((c) => c.method), ['status', 'upsert']);
    expect(calls.last.arguments, {
      'eventId': 'event-1',
      'selectionToken': null,
      'title': 'Title',
      'year': 2025,
      'month': 6,
      'day': 15,
      'minuteOfDay': 570,
      'yearly': true,
      'reminderDays': <int>[],
    });
  });

  test(
    'February 29 fallback is one-off even in leap years; strict is annual',
    () async {
      for (final policy in Feb29Policy.values) {
        for (final now in [DateTime(2025, 1), DateTime(2028, 1)]) {
          await calendar(now)
              .upsert(event(month: 2, day: 29, feb29Policy: policy));
          final payload = calls.last.arguments as Map;
          final expected = const OccurrenceCalculator()
              .describe(event(month: 2, day: 29, feb29Policy: policy), now)
              .nextDate;
          expect(
            [payload['year'], payload['month'], payload['day']],
            [expected.year, expected.month, expected.day],
          );
          expect(payload['yearly'], policy == Feb29Policy.strictLeapOnly);
        }
      }
    },
  );

  test('lunar sends known dates as a five-year nonrecurring group', () async {
    final now = DateTime(2025, 2);
    final record = event(
      calendarType: CalendarType.chineseLunar,
      month: 1,
      day: 1,
    );
    await calendar(now).upsert(record);
    expect(calls.last.method, 'upsertGroup');
    expect(calls.last.arguments, {
      'eventId': 'event-1',
      'selectionToken': null,
      'title': 'Title',
      'minuteOfDay': 540,
      'reminderDays': [0],
      'occurrences': [
        {'year': 2026, 'month': 2, 'day': 17},
        {'year': 2027, 'month': 2, 'day': 6},
        {'year': 2028, 'month': 1, 'day': 26},
        {'year': 2029, 'month': 2, 'day': 13},
      ],
    });
  });

  test('lunar range includes prior lunar year and excludes the end date', () {
    final record = event(
      calendarType: CalendarType.chineseLunar,
      month: 12,
      day: 15,
    );
    final dates = const OccurrenceCalculator().lunarDatesBetween(
      record,
      DateTime(2025, 1, 14, 23),
      DateTime(2026, 2, 1),
    );
    expect(dates.first, DateTime(2025, 1, 14));
    expect(
      const OccurrenceCalculator().lunarDatesBetween(
        record,
        DateTime(2025, 1, 1),
        DateTime(2025, 1, 14),
      ),
      isEmpty,
    );
  });

  test('five civil years can contain six lunar occurrences', () async {
    final record = event(
      calendarType: CalendarType.chineseLunar,
      month: 11,
      day: 13,
    );
    await calendar(DateTime(2026, 1, 1)).upsert(record);
    expect(calls.last.method, 'upsertGroup');
    expect((calls.last.arguments as Map)['occurrences'], [
      {'year': 2026, 'month': 1, 'day': 1},
      {'year': 2026, 'month': 12, 'day': 21},
      {'year': 2027, 'month': 12, 'day': 10},
      {'year': 2028, 'month': 12, 'day': 28},
      {'year': 2029, 'month': 12, 'day': 17},
      {'year': 2030, 'month': 12, 'day': 7},
    ]);
  });

  test(
    'strict leap month skips absent years and empty groups are sent',
    () async {
      final record =
          event(
            calendarType: CalendarType.chineseLunar,
            month: 6,
            day: 1,
          ).copyWith(
            isLeapMonth: true,
            lunarLeapMonthPolicy: LunarLeapMonthPolicy.strict,
          );
      await calendar(DateTime(2025, 1, 1)).upsert(record);
      expect((calls.last.arguments as Map)['occurrences'], [
        {'year': 2025, 'month': 7, 'day': 25},
      ]);
      await calendar(DateTime(2026, 1, 1)).upsert(record);
      expect((calls.last.arguments as Map)['occurrences'], isEmpty);
    },
  );

  test('missing lunar day policies are resolved without invented dates', () {
    final record = event(
      calendarType: CalendarType.chineseLunar,
      month: 2,
      day: 30,
    );
    List<DateTime> dates(LunarMissingDayPolicy policy) =>
        const OccurrenceCalculator().lunarDatesBetween(
          record.copyWith(lunarMissingDayPolicy: policy),
          DateTime(2025, 1, 1),
          DateTime(2026, 1, 1),
        );
    expect(dates(LunarMissingDayPolicy.previousDay), [DateTime(2025, 3, 28)]);
    expect(dates(LunarMissingDayPolicy.nextMonthFirst), [
      DateTime(2025, 3, 29),
    ]);
    expect(dates(LunarMissingDayPolicy.skipYear), isEmpty);
  });

  test('mock group contract replaces, prunes and deletes only owned rows', () async {
    // This models the native contract; it does not exercise Calendar Provider.
    final rows = <String, List<Object?>>{
      'unrelated': ['untouched'],
    };
    override = (call) {
      if (call.method == 'status') return currentStatus;
      final args = call.arguments as Map;
      final id = args['eventId'] as String;
      switch (call.method) {
        case 'upsertGroup':
          final occurrences = List<Object?>.from(args['occurrences'] as List);
          if (occurrences.isEmpty) {
            rows.remove(id);
          } else {
            rows[id] = occurrences;
          }
          return true;
        case 'upsert':
          rows[id] = [
            <String, Object?>{
              'year': args['year'],
              'month': args['month'],
              'day': args['day'],
            },
          ];
          return true;
        case 'remove':
          rows.remove(id);
          return true;
      }
      return null;
    };
    final service = calendar(DateTime(2025, 1, 1));
    final lunar = event(
      calendarType: CalendarType.chineseLunar,
      month: 1,
      day: 1,
    );
    await service.upsert(lunar);
    final original = List<Object?>.from(rows['event-1']!);
    await service.upsert(lunar);
    expect(rows['event-1'], original);
    final strict = lunar.copyWith(
      sourceMonth: 6,
      isLeapMonth: true,
      lunarLeapMonthPolicy: LunarLeapMonthPolicy.strict,
    );
    await service.upsert(strict);
    expect(rows['event-1'], hasLength(1));
    await calendar(DateTime(2026, 1, 1)).upsert(strict);
    expect(rows.containsKey('event-1'), isFalse);
    await service.upsert(lunar);
    await service.upsert(event());
    expect(rows['event-1'], hasLength(1));
    expect((rows['event-1']!.single as Map)['month'], 6);
    await service.upsert(lunar);
    expect(rows['event-1'], original);
    await service.remove('event-1');
    expect(rows, {
      'unrelated': ['untouched'],
    });
  });

  test('unsupported operations do not access channel', () async {
    final service = calendar(DateTime(2025), supported: false);
    expect(service.isSupported, isFalse);
    expect((await service.status()).calendarId, isNull);
    expect((await service.status()).pendingCount, 0);
    expect(await service.listCalendars(), isEmpty);
    await service.setCalendar(1);
    expect(await service.upsert(event()), isFalse);
    expect(await service.remove('id'), isFalse);
    expect(await service.retryPending(), 0);
    expect(calls, isEmpty);
  });

  test(
    'disabled is a no-op; selected calendar without permission fails',
    () async {
      currentStatus = {'calendarId': null, 'hasPermission': false};
      expect(await calendar(DateTime(2025)).upsert(event()), isFalse);
      expect(calls.map((c) => c.method), ['status']);
      expect(await calendar(DateTime(2025)).remove('event-1'), isTrue);
      currentStatus = {'calendarId': 42, 'hasPermission': false};
      override = (call) {
        if (call.method == 'status') return currentStatus;
        throw PlatformException(code: 'permission_denied', message: 'private');
      };
      await expectLater(
        calendar(DateTime(2025)).upsert(event()),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'permission_denied',
          ),
        ),
      );
      expect(calls.map((c) => c.method), [
        'status',
        'remove',
        'status',
        'upsert',
      ]);
    },
  );

  test('native errors are sanitized and remain actionable', () async {
    override = (_) => throw PlatformException(
      code: 'permission_denied',
      message: 'secret password',
    );
    await expectLater(
      calendar(DateTime(2025)).listCalendars(),
      throwsA(
        isA<PlatformException>()
            .having((e) => e.code, 'code', 'permission_denied')
            .having((e) => e.message, 'message', isNot(contains('secret'))),
      ),
    );
  });

  test(
    'known native error codes survive without native messages or details',
    () async {
      for (final code in [
        'calendar_in_use',
        'permission_pending',
        'calendar_unavailable',
        'calendar_provider_error',
        'invalid_argument',
        'activity_closed',
        'reminder_limit',
        'reminders_unsupported',
        'invalid_reminder_time',
        'calendar_disabled',
        'calendar_changed',
      ]) {
        override = (_) => throw PlatformException(
          code: code,
          message: 'secret password',
          details: 'private detail',
        );
        await expectLater(
          calendar(DateTime(2025)).setCalendar(2),
          throwsA(
            isA<PlatformException>()
                .having((e) => e.code, 'code', code)
                .having((e) => e.message, 'message', isNot(contains('secret')))
                .having((e) => e.details, 'details', isNull),
          ),
        );
      }
    },
  );
}
