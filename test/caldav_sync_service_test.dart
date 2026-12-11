import 'dart:convert';
import 'dart:io';

import 'package:ailurus/core/calendar/calendar_type.dart';
import 'package:ailurus/features/events/domain/event_models.dart';
import 'package:ailurus/features/settings/application/sync_settings_controller.dart';
import 'package:ailurus/features/settings/data/caldav_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lunar/lunar.dart';

// A deliberately small, in-memory simulated WebDAV server, not a CalDAV server.
class Fixture {
  Fixture(this.server);
  final HttpServer server;
  final Map<String, String> store = {};
  final List<String> calls = [];

  void start() {
    server.listen((request) async {
      final path = request.uri.path;
      calls.add(
        '${request.method} $path depth=${request.headers.value('depth') ?? '-'}',
      );
      if (request.method == 'PROPFIND') {
        await request.drain<void>();
        request.response.statusCode = 207;
        request.response.headers.contentType = ContentType(
          'application',
          'xml',
        );
        final hrefs = request.headers.value('depth') == '1'
            ? ['/calendar/', ...store.keys]
            : ['/calendar/'];
        request.response.write(
          '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">${hrefs.map((h) => '<d:response><d:href>$h</d:href></d:response>').join()}</d:multistatus>',
        );
      } else if (request.method == 'PUT') {
        store[path] = await utf8.decoder.bind(request).join();
        request.response.statusCode = 201;
      } else if (request.method == 'GET') {
        final body = store[path];
        request.response.statusCode = body == null ? 404 : 200;
        if (body != null) request.response.write(body);
      } else {
        request.response.statusCode = 405;
      }
      await request.response.close();
    });
  }
}

EventRecord record(
  String id,
  CalendarType calendar,
  int month,
  int day,
  String note,
) => EventRecord(
  id: id,
  type: calendar == CalendarType.gregorian
      ? EventType.birthday
      : EventType.anniversary,
  title: calendar == CalendarType.gregorian ? 'Ada Birthday' : 'Moon Festival',
  personName: 'Ada',
  calendarType: calendar,
  sourceYear: calendar == CalendarType.gregorian ? 1996 : null,
  sourceMonth: month,
  sourceDay: day,
  isLeapMonth: false,
  timezone: 'Asia/Shanghai',
  note: note,
  reminderPolicy: const ReminderPolicy(),
  createdAt: DateTime.utc(2024),
  updatedAt: DateTime.utc(2024),
);

void main() {
  test(
    'native CalDAV sync: PUT then fresh GET via simulated loopback fixture',
    () async {
      final fixture = Fixture(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      );
      addTearDown(() => fixture.server.close(force: true));
      fixture.start();
      final settings = SyncSettings(
        serverUrl: 'http://127.0.0.1:${fixture.server.port}',
        calendarPath: '/calendar/',
        username: 'fixture',
        password: 'fixture',
        languageCode: 'en',
      );
      final service = CaldavSyncService();
      final greg = record(
        'greg',
        CalendarType.gregorian,
        6,
        18,
        'Birthday note',
      );
      final lunar = record(
        'lunar',
        CalendarType.chineseLunar,
        8,
        15,
        'Lunar note',
      );
      final first = await service.sync(
        settings: settings,
        localEvents: [greg, lunar],
      );
      expect(first.errors, isEmpty);
      expect(first.uploaded, 2);
      expect(first.downloaded, 0);
      expect(fixture.calls.where((c) => c.startsWith('PUT ')).length, 2);
      final gregIcs = fixture.store['/calendar/ailurus-greg.ics']!;
      final lunarIcs = fixture.store['/calendar/ailurus-lunar.ics']!;
      for (final part in [
        'BEGIN:VCALENDAR',
        'DTSTART;VALUE=DATE:19960618',
        'X-AILURUS-TITLE:Ada Birthday',
        'X-AILURUS-SOURCE-CALENDAR:gregorian',
        'DESCRIPTION:Birthday note',
        'RRULE:FREQ=YEARLY',
      ]) {
        expect(gregIcs, contains(part));
      }
      for (final part in [
        'BEGIN:VCALENDAR',
        'X-AILURUS-TITLE:Moon Festival',
        'X-AILURUS-SOURCE-CALENDAR:chinese-lunar',
        'X-AILURUS-SOURCE-MONTH:8',
        'X-AILURUS-SOURCE-DAY:15',
        'DESCRIPTION:Lunar note',
      ]) {
        expect(lunarIcs, contains(part));
      }
      expect(lunarIcs, isNot(contains('X-AILURUS-IS-LEAP-MONTH:')));
      expect(lunarIcs, matches(RegExp(r'DTSTART;VALUE=DATE:\d{8}')));
      final lunarDate = RegExp(r'DTSTART;VALUE=DATE:(\d{4})(\d{2})(\d{2})')
          .firstMatch(lunarIcs)!;
      final converted = Solar.fromYmd(
        int.parse(lunarDate[1]!),
        int.parse(lunarDate[2]!),
        int.parse(lunarDate[3]!),
      ).getLunar();
      expect([converted.getMonth(), converted.getDay()], [8, 15]);

      fixture.calls.clear();
      final readback = await CaldavSyncService().sync(
        settings: settings,
        localEvents: [],
      );
      expect(readback.errors, isEmpty);
      expect(readback.uploaded, 0);
      expect(readback.downloaded, 2);
      expect(fixture.calls.where((c) => c.startsWith('PUT ')), isEmpty);
      expect(
        fixture.calls.where((c) => c.startsWith('GET ')),
        unorderedEquals([
          'GET /calendar/ailurus-greg.ics depth=-',
          'GET /calendar/ailurus-lunar.ics depth=-',
        ]),
      );
      final returned = {
        for (final item in readback.downloadedEvents) item.id: item,
      };
      expect(returned['greg']!.title, 'Ada Birthday');
      expect(returned['greg']!.calendarType, CalendarType.gregorian);
      expect(
        [
          returned['greg']!.sourceYear,
          returned['greg']!.sourceMonth,
          returned['greg']!.sourceDay,
        ],
        [1996, 6, 18],
      );
      expect(returned['greg']!.note, 'Birthday note');
      expect(returned['lunar']!.title, 'Moon Festival');
      expect(returned['lunar']!.calendarType, CalendarType.chineseLunar);
      expect(returned['lunar']!.type, EventType.anniversary);
      expect(
        [
          returned['lunar']!.sourceMonth,
          returned['lunar']!.sourceDay,
          returned['lunar']!.isLeapMonth,
        ],
        [8, 15, false],
      );
      expect(returned['lunar']!.note, 'Lunar note');
    },
  );
}
