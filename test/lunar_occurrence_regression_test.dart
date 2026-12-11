import 'package:ailurus/core/calendar/calendar_type.dart';
import 'package:ailurus/features/events/application/android_calendar.dart';
import 'package:ailurus/features/events/domain/event_models.dart';
import 'package:ailurus/features/events/domain/occurrence_calculator.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

EventRecord lunarEvent({
  int month = 12,
  int day = 15,
  bool leap = false,
  LunarLeapMonthPolicy leapPolicy = LunarLeapMonthPolicy.regularMonth,
  LunarMissingDayPolicy missingPolicy = LunarMissingDayPolicy.previousDay,
}) => EventRecord(
  id: 'lunar',
  type: EventType.birthday,
  title: 'Birthday',
  personName: null,
  calendarType: CalendarType.chineseLunar,
  sourceYear: null,
  sourceMonth: month,
  sourceDay: day,
  isLeapMonth: leap,
  timezone: 'local',
  note: null,
  reminderPolicy: const ReminderPolicy(),
  lunarLeapMonthPolicy: leapPolicy,
  lunarMissingDayPolicy: missingPolicy,
  createdAt: DateTime(2020),
  updatedAt: DateTime(2020),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lunar_occurrence_regression');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const calculator = OccurrenceCalculator();
  Map<Object?, Object?>? export;

  setUp(() {
    export = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'status') {
        return {'calendarId': 1, 'hasPermission': true};
      }
      if (call.method == 'upsertGroup') {
        export = call.arguments as Map<Object?, Object?>;
        return true;
      }
      throw MissingPluginException();
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> check(
    EventRecord record,
    DateTime now,
    DateTime expected,
  ) async {
    final occurrence = calculator.describe(record, now);
    expect(occurrence.nextDate, expected);
    final service = AndroidCalendar(
      channel: channel,
      clock: () => now,
      supported: true,
    );
    expect(await service.upsert(record), isTrue);
    final first = (export!['occurrences']! as List).first as Map;
    expect(
      DateTime(
        first['year'] as int,
        first['month'] as int,
        first['day'] as int,
      ),
      occurrence.nextDate,
    );
  }

  test(
    'January previous lunar year agrees before, on and after occurrence',
    () async {
      final record = lunarEvent();
      await check(record, DateTime(2025, 1, 13), DateTime(2025, 1, 14));
      await check(record, DateTime(2025, 1, 14, 23), DateTime(2025, 1, 14));
      expect(
        calculator.describe(record, DateTime(2025, 1, 14, 23)).isToday,
        isTrue,
      );
      await check(record, DateTime(2025, 1, 15), DateTime(2026, 2, 2));
    },
  );

  test(
    'strict leap and missing day policies still agree with export',
    () async {
      await check(
        lunarEvent(
          month: 6,
          day: 1,
          leap: true,
          leapPolicy: LunarLeapMonthPolicy.strict,
        ),
        DateTime(2025),
        DateTime(2025, 7, 25),
      );
      for (final entry in <LunarMissingDayPolicy, DateTime>{
        LunarMissingDayPolicy.previousDay: DateTime(2025, 3, 28),
        LunarMissingDayPolicy.nextMonthFirst: DateTime(2025, 3, 29),
      }.entries) {
        await check(
          lunarEvent(month: 2, day: 30, missingPolicy: entry.key),
          DateTime(2025),
          entry.value,
        );
      }
      final skip = lunarEvent(
        month: 2,
        day: 30,
        missingPolicy: LunarMissingDayPolicy.skipYear,
      );
      final first = calculator
          .lunarDatesBetween(skip, DateTime(2025), DateTime(2030))
          .first;
      expect(first.year, greaterThan(2025));
      await check(skip, DateTime(2025), first);
    },
  );

  test('range remains inclusive at start and exclusive at end', () {
    final record = lunarEvent();
    expect(
      calculator.lunarDatesBetween(
        record,
        DateTime(2025, 1, 14),
        DateTime(2025, 1, 15),
      ),
      [DateTime(2025, 1, 14)],
    );
    expect(
      calculator.lunarDatesBetween(
        record,
        DateTime(2025, 1, 1),
        DateTime(2025, 1, 14),
      ),
      isEmpty,
    );
  });
}
