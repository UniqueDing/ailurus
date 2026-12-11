import 'package:ailurus/core/calendar/calendar_type.dart';
import 'package:ailurus/features/events/application/providers.dart';
import 'package:ailurus/features/events/domain/event_models.dart';
import 'package:ailurus/features/events/domain/occurrence_calculator.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final androidCalendarProvider = Provider<AndroidCalendar>((ref) {
  return AndroidCalendar(readEvents: ref.watch(eventRepositoryProvider).all);
});

class AndroidCalendarStatus {
  const AndroidCalendarStatus({
    required this.calendarId,
    required this.hasPermission,
    this.pendingCount = 0,
    this.selectionToken,
  });

  final int? calendarId;
  final bool hasPermission;
  final int pendingCount;
  final String? selectionToken;
}

class AndroidCalendarChoice {
  const AndroidCalendarChoice({
    required this.id,
    required this.name,
    required this.account,
  });

  final int id;
  final String name;
  final String account;
}

class AndroidCalendar {
  AndroidCalendar({
    MethodChannel? channel,
    DateTime Function()? clock,
    bool? supported,
    Future<List<EventRecord>> Function()? readEvents,
  }) : _channel = channel ?? const MethodChannel('ailurus/android_calendar'),
       _clock = clock ?? DateTime.now,
       _supported = supported,
       _readEvents = readEvents;

  final MethodChannel _channel;
  final DateTime Function() _clock;
  final bool? _supported;
  final Future<List<EventRecord>> Function()? _readEvents;
  Future<void> _mutationTail = Future<void>.value();

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _mutationTail.then((_) => operation());
    _mutationTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  bool get isSupported =>
      _supported ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      const messages = <String, String>{
        'permission_denied': 'Calendar permission is required. Allow calendar access in system settings.',
        'permission_pending':
            'A calendar permission request is already in progress.',
        'calendar_in_use': 'Remove exported events before switching calendars.',
        'calendar_unavailable': 'The selected calendar is unavailable or not writable. Choose another calendar.',
        'calendar_provider_error': 'Calendar operation failed. Check your calendar settings and try again.',
        'invalid_argument': 'The event or calendar settings are invalid. Check them and try again.',
        'activity_closed': 'The calendar request was interrupted. Try again.',
        'reminder_limit': 'This calendar cannot support that many reminders. Reduce the number of reminders and try again.',
        'reminders_unsupported': 'This calendar does not support reminders. Choose another calendar or remove the reminders.',
        'invalid_reminder_time':
            'The reminder time is invalid. Choose a valid time and try again.',
        'calendar_disabled':
            'Calendar export is disabled. Choose a calendar to enable it.',
        'calendar_changed': 'The selected calendar changed. Try again.',
      };
      throw PlatformException(
        code: messages.containsKey(error.code) ? error.code : 'calendar_error',
        message: messages[error.code] ?? 'Calendar operation failed. Check your calendar settings and try again.',
      );
    } on MissingPluginException {
      throw PlatformException(
        code: 'calendar_unavailable',
        message: 'Android calendar integration is unavailable on this device.',
      );
    }
  }

  Future<AndroidCalendarStatus> status() async {
    if (!isSupported) {
      return const AndroidCalendarStatus(
        calendarId: null,
        hasPermission: false,
      );
    }
    final Map<Object?, Object?>? result = await _invoke<Map<Object?, Object?>>(
      'status',
    );
    if (result == null ||
        result['hasPermission'] is! bool ||
        (result['calendarId'] != null && result['calendarId'] is! int) ||
        (result['selectionToken'] != null &&
            result['selectionToken'] is! String) ||
        (result.containsKey('pendingCount') &&
            (result['pendingCount'] is! int ||
                (result['pendingCount'] as int) < 0))) {
      throw _invalidResponse();
    }
    return AndroidCalendarStatus(
      calendarId: result['calendarId'] as int?,
      hasPermission: result['hasPermission']! as bool,
      pendingCount: result['pendingCount'] as int? ?? 0,
      selectionToken: result['selectionToken'] as String?,
    );
  }

  Future<List<AndroidCalendarChoice>> listCalendars() async {
    if (!isSupported) return <AndroidCalendarChoice>[];
    final List<Object?>? result = await _invoke<List<Object?>>('listCalendars');
    if (result == null) throw _invalidResponse();
    return result.map((item) {
      if (item is! Map ||
          item['id'] is! int ||
          item['name'] is! String ||
          item['account'] is! String) {
        throw _invalidResponse();
      }
      return AndroidCalendarChoice(
        id: item['id'] as int,
        name: item['name'] as String,
        account: item['account'] as String,
      );
    }).toList();
  }

  Future<void> setCalendar(int? id) => _serialize(() async {
    if (!isSupported) return;
    await _invoke<void>('setCalendar', <String, Object?>{'calendarId': id});
  });

  Future<void> forgetExports() => _serialize(() async {
    if (!isSupported) return;
    await _invoke<void>('forgetExports');
  });

  Future<int> retryPending() => _serialize(() async {
    if (!isSupported) return 0;
    final current = await status();
    final boundary = <String, Object?>{
      'selectionToken': current.selectionToken,
    };
    final ids = await _invoke<List<Object?>>('pendingUpsertIds', boundary);
    if (ids == null || ids.any((id) => id is! String)) throw _invalidResponse();
    List<EventRecord>? snapshot;
    final readEvents = _readEvents;
    if (ids.isNotEmpty && readEvents != null) {
      try {
        snapshot = await readEvents();
      } catch (_) {
        // Never infer deletion from a failed repository read.
      }
    }
    if (snapshot != null) {
      final records = {for (final event in snapshot) event.id: event};
      for (final id in ids.cast<String>()) {
        try {
          final event = records[id];
          if (event == null) {
            await _remove(
              id,
              selectionToken: current.selectionToken,
              bounded: true,
            );
          } else {
            await _upsert(event, current.selectionToken);
          }
        } catch (_) {
          // Independent entries can still be reconciled on this attempt.
        }
      }
    }
    final remaining = await _invoke<int>('retryPending', boundary);
    if (remaining == null || remaining < 0) throw _invalidResponse();
    return remaining;
  });

  Future<bool> upsert(EventRecord event) => _serialize(() async {
    if (!isSupported) return false;
    final AndroidCalendarStatus current = await status();
    if (current.calendarId == null) return false;
    return _upsert(event, current.selectionToken);
  });

  Future<bool> _upsert(EventRecord event, String? selectionToken) async {
    final match = RegExp(r'^(\d{1,2}):(\d{2})$')
        .firstMatch(event.reminderPolicy.localTime.trim());
    int? minuteOfDay;
    if (match != null) {
      final int hour = int.parse(match.group(1)!);
      final int minute = int.parse(match.group(2)!);
      if (hour < 24 && minute < 60) minuteOfDay = hour * 60 + minute;
    }
    final DateTime now = _clock();
    if (event.calendarType == CalendarType.chineseLunar) {
      // Clamp February 29 to February 28 when the fifth year is not leap.
      final int endYear = now.year + 5;
      final int lastDay = DateTime(endYear, now.month + 1, 0).day;
      final DateTime end = DateTime(
        endYear,
        now.month,
        now.day.clamp(1, lastDay),
      );
      final dates = const OccurrenceCalculator().lunarDatesBetween(
        event,
        now,
        end,
      );
      return await _invoke<bool>('upsertGroup', <String, Object?>{
            'eventId': event.id,
            'selectionToken': selectionToken,
            'title': event.title,
            'minuteOfDay': minuteOfDay,
            'reminderDays': event.reminderPolicy.offsetsInDays,
            'occurrences': dates
                .map(
                  (date) => <String, int>{
                    'year': date.year,
                    'month': date.month,
                    'day': date.day,
                  },
                )
                .toList(),
          }) ??
          false;
    }
    final DateTime date = const OccurrenceCalculator()
        .describe(event, now)
        .nextDate;
    final bool feb29 = event.sourceMonth == 2 && event.sourceDay == 29;
    final bool yearly =
        !feb29 ||
        (event.feb29Policy == Feb29Policy.strictLeapOnly &&
            date.month == 2 &&
            date.day == 29);
    return await _invoke<bool>('upsert', <String, Object?>{
          'eventId': event.id,
          'selectionToken': selectionToken,
          'title': event.title,
          'year': date.year,
          'month': date.month,
          'day': date.day,
          'minuteOfDay': minuteOfDay,
          'yearly': yearly,
          'reminderDays': event.reminderPolicy.offsetsInDays,
        }) ??
        false;
  }

  Future<bool> remove(String id) => _serialize(() async {
    if (!isSupported) return false;
    return _remove(id);
  });

  Future<bool> _remove(
    String id, {
    String? selectionToken,
    bool bounded = false,
  }) async {
    return await _invoke<bool>('remove', <String, Object?>{
          'eventId': id,
          if (bounded) 'selectionToken': selectionToken,
        }) ??
        false;
  }

  PlatformException _invalidResponse() => PlatformException(
    code: 'calendar_error',
    message: 'Calendar returned an invalid response. Try again.',
  );
}
