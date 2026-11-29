import 'dart:io';

import 'package:ailurus/core/calendar/calendar_type.dart';
import 'package:ailurus/features/events/domain/event_models.dart';
import 'package:ailurus/features/settings/application/sync_settings_controller.dart';
import 'package:ailurus/features/settings/data/caldav_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

EventRecord _event({
  required CalendarType calendar,
  bool leap = false,
  bool pinned = false,
  bool favorite = false,
  String timezone = 'local',
  int month = 2,
}) => EventRecord(
  id: 'new',
  type: EventType.anniversary,
  title: 'Test event',
  personName: 'Test',
  calendarType: calendar,
  sourceYear: calendar == CalendarType.gregorian ? 2020 : null,
  sourceMonth: month,
  sourceDay: 1,
  isLeapMonth: leap,
  timezone: timezone,
  note: 'Test note',
  reminderPolicy: const ReminderPolicy(),
  isPinned: pinned,
  isFavorite: favorite,
  createdAt: DateTime.utc(2023),
  updatedAt: DateTime.utc(2023),
);

void _expectCompact(String ics) {
  for (final field in [
    'X-AILURUS-EVENT-TYPE:',
    'X-AILURUS-GROUP-ID:',
    'X-AILURUS-IS-LEAP-MONTH:',
    'X-AILURUS-IS-PINNED:',
    'X-AILURUS-IS-FAVORITE:',
    'X-AILURUS-TIMEZONE:',
  ]) {
    expect(ics, isNot(contains(field)));
  }
  expect(ics, contains('CATEGORIES:anniversary'));
}

void main() {
  final service = CaldavSyncService();
  final now = DateTime(2023, 1, 1);

  test(
    'default metadata is omitted for Gregorian, lunar and invalid lunar',
    () {
      final gregorian = service.buildPreviewPayload(
        _event(calendar: CalendarType.gregorian),
        now: now,
      );
      final lunar = service.buildPreviewPayload(
        _event(calendar: CalendarType.chineseLunar),
        now: now,
      );
      final invalid = service.buildPreviewPayload(
        _event(calendar: CalendarType.chineseLunar, month: 13),
        now: now,
      );
      for (final ics in [gregorian, lunar, invalid]) {
        _expectCompact(ics);
      }
      expect(gregorian, contains('X-AILURUS-SOURCE-CALENDAR:gregorian'));
      expect(lunar, contains('X-AILURUS-SOURCE-CALENDAR:chinese-lunar'));
      expect(lunar, isNot(contains('X-AILURUS-INVALID:')));
      expect(invalid, contains('X-AILURUS-INVALID:true'));
      final invalidWithFlags = service.buildPreviewPayload(
        _event(
          calendar: CalendarType.chineseLunar,
          month: 13,
          pinned: true,
          favorite: true,
        ),
        now: now,
      );
      expect(invalidWithFlags, contains('X-AILURUS-IS-PINNED:true'));
      expect(invalidWithFlags, contains('X-AILURUS-IS-FAVORITE:true'));
      expect(invalidWithFlags, isNot(contains('X-AILURUS-EVENT-TYPE:')));
      final gregorianWithFlags = service.buildPreviewPayload(
        _event(
          calendar: CalendarType.gregorian,
          leap: true,
          pinned: true,
          favorite: true,
          timezone: 'Asia/Tokyo',
        ),
        now: now,
      );
      for (final field in [
        'X-AILURUS-IS-LEAP-MONTH:true',
        'X-AILURUS-IS-PINNED:true',
        'X-AILURUS-IS-FAVORITE:true',
        'X-AILURUS-TIMEZONE:Asia/Tokyo',
      ]) {
        expect(gregorianWithFlags, contains(field));
      }
    },
  );

  test('true and nonlocal metadata round trips alongside legacy metadata', () async {
    final modern = service.buildPreviewPayload(
      _event(
        calendar: CalendarType.chineseLunar,
        leap: true,
        pinned: true,
        favorite: true,
        timezone: 'Asia/Shanghai',
      ),
      now: now,
    );
    for (final field in [
      'X-AILURUS-IS-LEAP-MONTH:true',
      'X-AILURUS-IS-PINNED:true',
      'X-AILURUS-IS-FAVORITE:true',
      'X-AILURUS-TIMEZONE:Asia/Shanghai',
    ]) {
      expect(modern, contains(field));
    }
    expect(modern, isNot(contains('X-AILURUS-EVENT-TYPE:')));
    expect(modern, isNot(contains('X-AILURUS-GROUP-ID:')));
    expect(modern, isNot(contains('X-AILURUS-INVALID:')));

    const legacy =
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\n'
        'DTSTART;VALUE=DATE:20200201\r\nSUMMARY:Legacy\r\n'
        'CATEGORIES:birthday\r\nX-AILURUS-EVENT-TYPE:anniversary\r\n'
        'X-AILURUS-GROUP-ID:legacy\r\nX-AILURUS-IS-LEAP-MONTH:false\r\n'
        'X-AILURUS-IS-PINNED:true\r\nX-AILURUS-IS-FAVORITE:true\r\n'
        'X-AILURUS-TIMEZONE:Asia/Tokyo\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n';
    final store = {
      '/calendar/ailurus-new.ics': modern,
      '/calendar/ailurus-legacy.ics': legacy,
      '/calendar/ailurus-defaults.ics': service.buildPreviewPayload(
        _event(calendar: CalendarType.gregorian),
        now: now,
      ),
    };
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.method == 'PROPFIND') {
        await request.drain<void>();
        request.response.statusCode = 207;
        final hrefs = request.headers.value('depth') == '1'
            ? ['/calendar/', ...store.keys]
            : ['/calendar/'];
        request.response.write(
          '<d:multistatus xmlns:d="DAV:">${hrefs.map((h) => '<d:response><d:href>$h</d:href></d:response>').join()}</d:multistatus>',
        );
      } else if (request.method == 'GET' &&
          store.containsKey(request.uri.path)) {
        request.response.write(store[request.uri.path]);
      } else {
        request.response.statusCode = 405;
      }
      await request.response.close();
    });

    final result = await service.sync(
      settings: SyncSettings(
        serverUrl: 'http://127.0.0.1:${server.port}',
        calendarPath: '/calendar/',
        username: 'fixture',
        password: 'fixture',
      ),
      localEvents: [],
    );
    expect(result.errors, isEmpty);
    expect(result.downloaded, 3);
    expect(result.uploaded, 0);
    final events = {for (final e in result.downloadedEvents) e.id: e};
    final restored = events['new']!;
    expect(restored.type, EventType.anniversary);
    expect(restored.calendarType, CalendarType.chineseLunar);
    expect(restored.isLeapMonth, isTrue);
    expect(restored.isPinned, isTrue);
    expect(restored.isFavorite, isTrue);
    expect(restored.timezone, 'Asia/Shanghai');
    final old = events['legacy']!;
    expect(old.type, EventType.anniversary);
    expect(old.isLeapMonth, isFalse);
    expect(old.isPinned, isTrue);
    expect(old.isFavorite, isTrue);
    expect(old.timezone, 'Asia/Tokyo');
    final defaults = events['defaults']!;
    expect(defaults.type, EventType.anniversary);
    expect(defaults.isLeapMonth, isFalse);
    expect(defaults.isPinned, isFalse);
    expect(defaults.isFavorite, isFalse);
    expect(defaults.timezone, 'local');
  });
}
