package com.example.ailurus

import android.Manifest
import android.content.ContentProviderOperation
import android.content.Context
import android.content.ContentUris
import android.content.OperationApplicationException
import android.content.pm.PackageManager
import android.os.Build
import android.provider.CalendarContract
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.Executors

/** Private, opt-in exports only. The token is persisted before the provider is touched. */
internal class AndroidCalendarBridge(
    private val activity: MainActivity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "ailurus/android_calendar")
    private val worker = Executors.newSingleThreadExecutor()
    private val prefs = activity.getSharedPreferences("android_calendar_exports", Context.MODE_PRIVATE)
    private var permissionResult: MethodChannel.Result? = null

    init { channel.setMethodCallHandler(this) }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "listCalendars" && !hasPermission()) {
            if (permissionResult != null) {
                result.error("permission_pending", "Calendar permission request already pending", null)
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                permissionResult = result
                activity.requestPermissions(arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR), REQUEST_PERMISSION)
            } else {
                result.error("permission_denied", "Calendar permission unavailable", null)
            }
            return
        }
        if (call.method !in setOf("status", "listCalendars", "setCalendar", "upsert", "upsertGroup", "remove", "pendingUpsertIds", "retryPending", "forgetExports")) {
            result.notImplemented()
            return
        }
        dispatch(result) {
            when (call.method) {
                "status" -> mapOf("calendarId" to selectedCalendar(), "hasPermission" to hasPermission(), "pendingCount" to pendingKeys().size, "selectionToken" to selectionToken())
                "listCalendars" -> { requirePermission(); calendars().map { mapOf("id" to it.id, "name" to it.name, "account" to (it.account ?: "")) } }
                "setCalendar" -> setCalendar(call)
                "upsert", "upsertGroup", "remove" -> enqueueAndRun(call)
                "pendingUpsertIds", "retryPending" -> {
                    val args = call.arguments as? Map<*, *>
                        ?: throw BridgeError("invalid_argument", "Expected calendar selection")
                    if (selectedCalendar() != null || args["selectionToken"] != null) requireSelectionToken(args)
                    if (call.method == "pendingUpsertIds") pendingUpsertIds() else retryPending()
                }
                "forgetExports" -> forgetExports()
                else -> throw BridgeError("invalid_argument", "Unknown calendar operation")
            }
        }
    }

    fun onRequestPermissionsResult(requestCode: Int) {
        if (requestCode != REQUEST_PERMISSION) return
        val result = permissionResult ?: return
        permissionResult = null
        if (!hasPermission()) result.error("permission_denied", "Calendar permission denied", null)
        else dispatch(result) { requirePermission(); calendars().map { mapOf("id" to it.id, "name" to it.name, "account" to (it.account ?: "")) } }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        permissionResult?.error("activity_closed", "Activity closed", null)
        permissionResult = null
        worker.shutdown()
    }

    private fun dispatch(result: MethodChannel.Result, operation: () -> Any?) {
        worker.execute {
            try {
                val value = operation()
                activity.runOnUiThread { result.success(value) }
            } catch (e: BridgeError) {
                activity.runOnUiThread { result.error(e.code, e.message, null) }
            } catch (e: SecurityException) {
                activity.runOnUiThread { result.error("permission_denied", "Calendar permission denied", null) }
            } catch (e: Exception) {
                activity.runOnUiThread { result.error("calendar_provider_error", "Calendar operation failed", null) }
            }
        }
    }

    private fun hasPermission(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
        (activity.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED &&
            activity.checkSelfPermission(Manifest.permission.WRITE_CALENDAR) == PackageManager.PERMISSION_GRANTED)

    private fun requirePermission() {
        if (!hasPermission()) throw BridgeError("permission_denied", "Calendar permission required")
    }

    private data class Destination(
        val id: Long, val name: String, val account: String?, val accountType: String?,
        val owner: String?, val calendarName: String?, val maxReminders: Int, val allowed: String?,
    ) {
        fun identity(): String = JSONArray().put(id).put(account).put(accountType).put(owner).put(calendarName).toString()
    }

    private fun calendars(): List<Destination> {
        val columns = arrayOf(CalendarContract.Calendars._ID, CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
            CalendarContract.Calendars.ACCOUNT_NAME, CalendarContract.Calendars.ACCOUNT_TYPE,
            CalendarContract.Calendars.OWNER_ACCOUNT, CalendarContract.Calendars.NAME, CalendarContract.Calendars.MAX_REMINDERS,
            CalendarContract.Calendars.ALLOWED_REMINDERS)
        val result = mutableListOf<Destination>()
        val cursor = activity.contentResolver.query(CalendarContract.Calendars.CONTENT_URI, columns,
            "${CalendarContract.Calendars.VISIBLE}=? AND ${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL}>=?",
            arrayOf("1", CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR.toString()), null)
            ?: throw BridgeError("calendar_provider_error", "Unable to read calendars")
        cursor.use {
            while (it.moveToNext()) result.add(Destination(it.getLong(0), it.getString(1) ?: "", it.getString(2), it.getString(3), it.getString(4), it.getString(5), if (it.isNull(6)) 0 else it.getInt(6), it.getString(7)))
        }
        return result
    }

    private fun destination(id: Long): Destination = calendars().singleOrNull { it.id == id }
        ?: throw BridgeError("calendar_unavailable", "Selected calendar is not visible and writable")

    private fun selectedCalendar(): Long? = if (prefs.contains(SELECTED)) prefs.getLong(SELECTED, 0) else null

    private fun selectionToken(): String? {
        if (selectedCalendar() == null) return null
        prefs.getString(SELECTION_TOKEN, null)?.let { return it }
        val token = UUID.randomUUID().toString()
        if (!prefs.edit().putString(SELECTION_TOKEN, token).commit()) throw BridgeError("storage_error", "Unable to save selection token")
        return token
    }

    private fun requireSelectionToken(args: Map<*, *>) {
        val supplied = args["selectionToken"] as? String
        val current = selectionToken()
        if (supplied == null || current == null || supplied != current) {
            throw BridgeError("calendar_changed", "Calendar selection changed")
        }
    }

    private fun setCalendar(call: MethodCall): Boolean {
        val args = call.arguments as? Map<*, *> ?: throw BridgeError("invalid_argument", "Expected calendarId")
        if (!args.containsKey("calendarId")) throw BridgeError("invalid_argument", "Expected calendarId")
        val raw = args["calendarId"]
        if (raw == null) {
            if (!prefs.edit().remove(SELECTED).remove(SELECTED_IDENTITY).putString(SELECTION_TOKEN, UUID.randomUUID().toString()).commit()) throw BridgeError("storage_error", "Unable to save selection")
            return true
        }
        val id = integer(raw, "calendarId")
        requirePermission()
        val target = destination(id)
        if ((hasTracked() && (prefs.getLong(OWNER_CALENDAR, -1) != id || prefs.getString(OWNER_IDENTITY, null) != target.identity())) ||
            pendingKeys().any { pendingDestination(it) != (id to target.identity()) }) {
            throw BridgeError("calendar_in_use", "Remove tracked exports before switching calendars")
        }
        if (!prefs.edit().putLong(SELECTED, id).putString(SELECTED_IDENTITY, target.identity()).putString(SELECTION_TOKEN, UUID.randomUUID().toString()).commit()) throw BridgeError("storage_error", "Unable to save selection")
        return true
    }

    private fun verifiedDestination(id: Long): Destination {
        val target = destination(id)
        if (prefs.getString(SELECTED_IDENTITY, null) != target.identity()) {
            throw BridgeError("calendar_changed", "Calendar identity changed; select a calendar again")
        }
        if (hasTracked() && (prefs.getLong(OWNER_CALENDAR, -1) != id || prefs.getString(OWNER_IDENTITY, null) != target.identity())) {
            throw BridgeError("calendar_in_use", "Tracked exports belong to another calendar identity")
        }
        return target
    }

    private fun forgetExports(): Any? {
        if (!prefs.edit().clear().commit()) throw BridgeError("storage_error", "Unable to clear export tracking")
        return null
    }

    private fun hasTracked(): Boolean = prefs.all.keys.any { it.startsWith(EVENT_PREFIX) }
    private fun pendingKeys(): List<String> = prefs.all.keys.filter { it.startsWith(PENDING_PREFIX) }.sorted()
    private fun key(eventId: String): String = EVENT_PREFIX + Base64.encodeToString(eventId.toByteArray(Charsets.UTF_8), Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
    private fun slotKey(root: String, index: Int): String = if (index == 0) root else "$root:slot:$index"
    private fun slotIndex(root: String, candidate: String): Int {
        if (candidate == root) return 0
        val prefix = "$root:slot:"
        if (!candidate.startsWith(prefix)) return -1
        val suffix = candidate.substring(prefix.length)
        val index = suffix.toIntOrNull() ?: return -1
        return if (index > 0 && index.toString() == suffix) index else -1
    }
    private fun groupKeys(root: String): List<String> = prefs.all.keys
        .filter { slotIndex(root, it) >= 0 }
        .sortedBy { slotIndex(root, it) }
    private fun eventId(call: MethodCall): String = (call.argument<String>("eventId") ?: "").also {
        if (it.isBlank()) throw BridgeError("invalid_argument", "eventId is required")
    }

    // Pending values are private preferences, not channel data. Each event has only
    // its latest desired operation, and the destination is captured before any
    // provider access so a retry cannot silently target a different calendar.
    private fun pendingDestination(key: String): Pair<Long, String> {
        val pending = readPending(key)
        return pending.getLong("calendarId") to pending.getString("identity")
    }

    private fun readPending(key: String): JSONObject = try {
        JSONObject(prefs.getString(key, null) ?: throw IllegalStateException("Missing pending operation"))
    } catch (_: Exception) {
        throw BridgeError("storage_error", "Unable to read pending operation")
    }

    private fun enqueueAndRun(call: MethodCall): Boolean {
        val args = call.arguments as? Map<*, *> ?: throw BridgeError("invalid_argument", "Expected event arguments")
        if (call.method != "remove" || args.containsKey("selectionToken")) requireSelectionToken(args)
        val id = eventId(call)
        val root = key(id)
        val pendingKey = PENDING_PREFIX + root
        val selected = selectedCalendar()
        val previous = if (prefs.contains(pendingKey)) pendingDestination(pendingKey) else null
        val destination = if (selected != null) {
            selected to (prefs.getString(SELECTED_IDENTITY, null)
                ?: throw BridgeError("calendar_changed", "Calendar identity unavailable"))
        } else if (call.method == "remove") {
            previous ?: if (groupKeys(root).isNotEmpty() && prefs.contains(OWNER_CALENDAR)) {
                prefs.getLong(OWNER_CALENDAR, -1) to (prefs.getString(OWNER_IDENTITY, null)
                    ?: throw BridgeError("storage_error", "Export calendar identity unavailable"))
            } else null
        } else null
        if (destination == null) return false
        if (previous != null && previous != destination) throw BridgeError("calendar_in_use", "Pending export belongs to another calendar")
        val pending = JSONObject().put("method", call.method).put("calendarId", destination.first)
            .put("identity", destination.second).put("arguments", JSONObject().put("eventId", id))
        if (!prefs.edit().putString(pendingKey, pending.toString()).commit()) throw BridgeError("storage_error", "Unable to save pending operation")
        // Disabling the calendar suspends provider access, including removals.
        if (selected == null) return false
        val result = when (call.method) {
            "upsert" -> upsert(call)
            "upsertGroup" -> upsertGroup(call)
            else -> remove(call)
        }
        clearPending(pendingKey)
        return result
    }

    private fun clearPending(key: String) {
        if (!prefs.edit().remove(key).commit()) throw BridgeError("storage_error", "Unable to clear pending operation")
    }

    private fun pendingUpsertIds(): List<String> {
        val selected = selectedCalendar() ?: return emptyList()
        val identity = prefs.getString(SELECTED_IDENTITY, null) ?: return emptyList()
        return pendingKeys().mapNotNull { key ->
            val pending = readPending(key)
            val method = pending.getString("method")
            if ((method == "upsert" || method == "upsertGroup") &&
                pending.getLong("calendarId") == selected && pending.getString("identity") == identity) {
                pending.getJSONObject("arguments").getString("eventId")
            } else null
        }
    }

    private fun runPendingRemoval(key: String, pending: JSONObject) {
        val destination = pending.getLong("calendarId") to pending.getString("identity")
        if (selectedCalendar() != destination.first || prefs.getString(SELECTED_IDENTITY, null) != destination.second) {
            throw BridgeError("calendar_changed", "Pending export calendar is not selected")
        }
        val id = pending.getJSONObject("arguments").getString("eventId")
        remove(MethodCall("remove", mapOf("eventId" to id)))
        clearPending(key)
    }

    private fun retryPending(): Int {
        if (selectedCalendar() == null) return pendingKeys().size
        for (key in pendingKeys()) {
            try {
                val pending = readPending(key)
                if (pending.getString("method") == "remove") runPendingRemoval(key, pending)
            } catch (_: Exception) { /* Retain failed operations for a later retry. */ }
        }
        return pendingKeys().size
    }
    private fun integer(value: Any?, name: String): Long {
        if (value !is Int && value !is Long) throw BridgeError("invalid_argument", "$name must be an integer")
        return (value as Number).toLong()
    }
    private fun argInt(call: MethodCall, name: String): Int {
        val n = integer(call.argument<Any>(name), name)
        if (n < Int.MIN_VALUE || n > Int.MAX_VALUE) throw BridgeError("invalid_argument", "$name out of range")
        return n.toInt()
    }

    private fun marker(token: String) = "ailurus://calendar-export/$token"
    private fun matchingEvents(calendarId: Long, token: String): List<Long> {
        val result = mutableListOf<Long>()
        val cursor = activity.contentResolver.query(CalendarContract.Events.CONTENT_URI, arrayOf(CalendarContract.Events._ID),
            "${CalendarContract.Events.CALENDAR_ID}=? AND ${CalendarContract.Events.CUSTOM_APP_PACKAGE}=? AND ${CalendarContract.Events.CUSTOM_APP_URI}=? AND ${CalendarContract.Events.DELETED}=0",
            arrayOf(calendarId.toString(), activity.packageName, marker(token)), null)
            ?: throw BridgeError("calendar_provider_error", "Unable to find owned event")
        cursor.use { while (it.moveToNext()) result.add(it.getLong(0)) }
        if (result.size > 1) throw BridgeError("ambiguous_export", "Multiple events have the same ownership marker")
        return result
    }

    private fun ownedSelection(): String = "${CalendarContract.Events._ID}=? AND ${CalendarContract.Events.CALENDAR_ID}=? AND ${CalendarContract.Events.CUSTOM_APP_PACKAGE}=? AND ${CalendarContract.Events.CUSTOM_APP_URI}=? AND ${CalendarContract.Events.DELETED}=0"
    private fun ownedArgs(id: Long, calendarId: Long, token: String) = arrayOf(id.toString(), calendarId.toString(), activity.packageName, marker(token))

    private fun assertDestination(target: Destination): ContentProviderOperation {
        val conditions = mutableListOf("${CalendarContract.Calendars._ID}=?", "${CalendarContract.Calendars.VISIBLE}=1", "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL}>=?")
        val args = mutableListOf(target.id.toString(), CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR.toString())
        for ((column, value) in listOf(
            CalendarContract.Calendars.ACCOUNT_NAME to target.account,
            CalendarContract.Calendars.ACCOUNT_TYPE to target.accountType,
            CalendarContract.Calendars.OWNER_ACCOUNT to target.owner,
            CalendarContract.Calendars.NAME to target.calendarName,
        )) {
            if (value == null) conditions.add("$column IS NULL")
            else { conditions.add("$column=?"); args.add(value) }
        }
        return ContentProviderOperation.newAssertQuery(CalendarContract.Calendars.CONTENT_URI)
            .withSelection(conditions.joinToString(" AND "), args.toTypedArray()).withExpectedCount(1).build()
    }

    private data class PreparedEvent(
        val title: String, val yearly: Boolean, val allDay: Boolean,
        val zone: TimeZone, val startMs: Long, val offsets: List<Int>,
    )

    private fun prepareEvent(call: MethodCall, calendar: Destination): PreparedEvent {
        val title = call.argument<String>("title")?.takeIf { it.isNotBlank() } ?: throw BridgeError("invalid_argument", "title is required")
        val year = argInt(call, "year"); val month = argInt(call, "month"); val day = argInt(call, "day")
        val yearly = call.argument<Boolean>("yearly") ?: throw BridgeError("invalid_argument", "yearly is required")
        val rawDays = call.argument<List<*>>("reminderDays") ?: throw BridgeError("invalid_argument", "reminderDays is required")
        val days = rawDays.map { integer(it, "reminderDays") }.also {
            if (it.any { d -> d < 0 || d > 5256000 }) throw BridgeError("invalid_argument", "reminderDays out of range")
            if (it.toSet().size != it.size) throw BridgeError("invalid_argument", "Duplicate reminder days")
        }
        if (days.size > calendar.maxReminders) throw BridgeError("reminder_limit", "Calendar reminder limit exceeded")
        if (days.isNotEmpty() && calendar.allowed != null && !calendar.allowed.split(',').map { it.trim() }.contains(CalendarContract.Reminders.METHOD_ALERT.toString())) {
            throw BridgeError("reminders_unsupported", "Calendar does not allow alert reminders")
        }
        val minuteValue = call.argument<Any>("minuteOfDay")
        val minute = when (minuteValue) {
            null -> null
            is Int, is Long -> (minuteValue as Number).toLong()
            else -> throw BridgeError("invalid_reminder_time", "minuteOfDay must be an integer")
        }
        if (days.isNotEmpty() && (minute == null || minute !in 0L..1439L)) throw BridgeError("invalid_reminder_time", "minuteOfDay required for reminders")
        if (minute != null && minute !in 0L..1439L) throw BridgeError("invalid_reminder_time", "minuteOfDay out of range")
        if (year !in 1..9999 || month !in 1..12 || day !in 1..31) throw BridgeError("invalid_argument", "Invalid date")
        val allDay = days.isEmpty()
        val zone = if (allDay) TimeZone.getTimeZone("UTC") else TimeZone.getDefault()
        val start = Calendar.getInstance(zone).apply {
            isLenient = false; clear(); set(year, month - 1, day, if (allDay) 0 else (minute!! / 60).toInt(), if (allDay) 0 else (minute!! % 60).toInt(), 0)
        }
        val startMs = try { start.timeInMillis } catch (_: IllegalArgumentException) { throw BridgeError("invalid_argument", "Invalid date or local time") }
        val offsets = days.map { d ->
            val prior = (start.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, -d.toInt()) }
            val minutes = (startMs - prior.timeInMillis) / 60000
            if (minutes < 0 || minutes > Int.MAX_VALUE) throw BridgeError("invalid_argument", "Reminder offset out of range")
            minutes.toInt()
        }
        return PreparedEvent(title, yearly, allDay, zone, startMs, offsets)
    }

    private fun upsert(call: MethodCall): Boolean {
        val calendarId = selectedCalendar() ?: return false
        requirePermission()
        val root = key(eventId(call))
        val calendar = verifiedDestination(calendarId)
        val prepared = prepareEvent(call, calendar)
        upsertSlot(calendarId, root, prepared)
        removeSlots(calendarId, groupKeys(root).filter { it != root })
        return true
    }

    private fun upsertGroup(call: MethodCall): Boolean {
        val calendarId = selectedCalendar() ?: return false
        requirePermission()
        val root = key(eventId(call))
        val calendar = verifiedDestination(calendarId)
        val args = call.arguments as? Map<*, *> ?: throw BridgeError("invalid_argument", "Expected group arguments")
        val occurrences = args["occurrences"] as? List<*> ?: throw BridgeError("invalid_argument", "occurrences is required")
        // A five-year Gregorian window can contain six lunar occurrences.
        if (occurrences.size > 6) throw BridgeError("invalid_argument", "At most six occurrences are allowed")
        val calls = occurrences.map { raw ->
            val date = raw as? Map<*, *> ?: throw BridgeError("invalid_argument", "Invalid occurrence")
            val year = integer(date["year"], "year")
            val month = integer(date["month"], "month")
            val day = integer(date["day"], "day")
            if (year !in 1L..9999L || month !in 1L..12L || day !in 1L..31L) throw BridgeError("invalid_argument", "Invalid occurrence date")
            Triple(year, month, day)
        }
        for (i in 1 until calls.size) {
            val previous = calls[i - 1]
            val current = calls[i]
            if (compareValuesBy(previous, current, { it.first }, { it.second }, { it.third }) >= 0) {
                throw BridgeError("invalid_argument", "Occurrences must be sorted and unique")
            }
        }
        if (calls.isNotEmpty()) {
            val first = calls.first()
            val limit = Triple(first.first + 5, first.second, first.third)
            if (compareValuesBy(calls.last(), limit, { it.first }, { it.second }, { it.third }) > 0) {
                throw BridgeError("invalid_argument", "Occurrences exceed a five-year span")
            }
        }
        if (calls.isEmpty()) return removeSlots(calendarId, groupKeys(root))
        fun occurrenceCall(date: Triple<Long, Long, Long>): MethodCall = MethodCall("upsert", mapOf(
            "title" to args["title"], "minuteOfDay" to args["minuteOfDay"], "reminderDays" to args["reminderDays"],
            "year" to date.first, "month" to date.second, "day" to date.third, "yearly" to false,
        ))
        // Validate every date and shared reminder setting before touching preferences or the provider.
        val prepared = calls.map { prepareEvent(occurrenceCall(it), calendar) }
        prepared.forEachIndexed { index, value -> upsertSlot(calendarId, slotKey(root, index), value) }
        val stale = groupKeys(root).filter { slotIndex(root, it) >= prepared.size }
        val removed = removeSlots(calendarId, stale)
        return prepared.isNotEmpty() || removed
    }

    private fun upsertSlot(calendarId: Long, key: String, prepared: PreparedEvent) {
        val calendar = verifiedDestination(calendarId)
        val (title, yearly, allDay, zone, startMs, offsets) = prepared
        if (offsets.size > calendar.maxReminders) throw BridgeError("reminder_limit", "Calendar reminder limit changed")
        if (offsets.isNotEmpty() && calendar.allowed != null &&
                !calendar.allowed.split(',').map { it.trim() }.contains(CalendarContract.Reminders.METHOD_ALERT.toString())) {
            throw BridgeError("reminders_unsupported", "Calendar reminder settings changed")
        }
        var token = prefs.getString(key, null)
        if (token == null) {
            if (prefs.contains(OWNER_CALENDAR) && prefs.getLong(OWNER_CALENDAR, -1) != calendarId && hasTracked()) throw BridgeError("calendar_in_use", "Tracked exports use another calendar")
            token = UUID.randomUUID().toString()
            if (!prefs.edit().putString(key, token).putLong(OWNER_CALENDAR, calendarId).putString(OWNER_IDENTITY, calendar.identity()).commit()) throw BridgeError("storage_error", "Unable to record export token")
        }
        if (prefs.getLong(OWNER_CALENDAR, -1) != calendarId) throw BridgeError("calendar_in_use", "Tracked exports use another calendar")
        val existing = matchingEvents(calendarId, token).singleOrNull()
        // An absent marker after an attempted insert is ambiguous: a provider may
        // have dropped the marker, or the app may have stopped mid-operation.
        // Never create another event in that situation.
        val attemptedKey = "attempt:$token"
        if (existing == null && prefs.getBoolean(attemptedKey, false)) {
            throw BridgeError("ambiguous_export", "Previously attempted export cannot be located")
        }
        if (existing == null && !prefs.edit().putBoolean(attemptedKey, true).commit()) {
            throw BridgeError("storage_error", "Unable to record export attempt")
        }
        val ops = ArrayList<ContentProviderOperation>()
        ops.add(assertDestination(calendar))
        val event = if (existing == null) ContentProviderOperation.newInsert(CalendarContract.Events.CONTENT_URI)
        else ContentProviderOperation.newUpdate(CalendarContract.Events.CONTENT_URI).withSelection(ownedSelection(), ownedArgs(existing, calendarId, token)).withExpectedCount(1)
        event.withValue(CalendarContract.Events.CALENDAR_ID, calendarId)
            .withValue(CalendarContract.Events.CUSTOM_APP_PACKAGE, activity.packageName)
            .withValue(CalendarContract.Events.CUSTOM_APP_URI, marker(token))
            .withValue(CalendarContract.Events.TITLE, title)
            .withValue(CalendarContract.Events.DTSTART, startMs)
            .withValue(CalendarContract.Events.EVENT_TIMEZONE, zone.id)
            .withValue(CalendarContract.Events.ALL_DAY, if (allDay) 1 else 0)
            .withValue(CalendarContract.Events.HAS_ALARM, if (offsets.isEmpty()) 0 else 1)
            .withValue(CalendarContract.Events.RRULE, if (yearly) "FREQ=YEARLY" else null)
            .withValue(CalendarContract.Events.DURATION, if (yearly) (if (allDay) "P1D" else "PT1H") else null)
            .withValue(CalendarContract.Events.DTEND, if (yearly) null else startMs + if (allDay) 86400000L else 3600000L)
        ops.add(event.build())
        if (existing != null) ops.add(ContentProviderOperation.newDelete(CalendarContract.Reminders.CONTENT_URI)
            .withSelection("${CalendarContract.Reminders.EVENT_ID}=?", arrayOf(existing.toString())).build())
        for (offset in offsets) {
            val reminder = ContentProviderOperation.newInsert(CalendarContract.Reminders.CONTENT_URI)
                .withValue(CalendarContract.Reminders.MINUTES, offset)
                .withValue(CalendarContract.Reminders.METHOD, CalendarContract.Reminders.METHOD_ALERT)
            if (existing == null) reminder.withValueBackReference(CalendarContract.Reminders.EVENT_ID, 1)
            else reminder.withValue(CalendarContract.Reminders.EVENT_ID, existing)
            ops.add(reminder.build())
        }
        val results = try {
            activity.contentResolver.applyBatch(CalendarContract.AUTHORITY, ops)
        } catch (error: OperationApplicationException) {
            // Only a provider-declared rejection followed by a successful exact
            // marker lookup proving no live row permits another insert attempt.
            // Other failures, including a failed lookup, remain ambiguous.
            if (existing == null && matchingEvents(calendarId, token).isEmpty()) {
                if (!prefs.edit().remove(attemptedKey).commit()) throw BridgeError("storage_error", "Unable to clear rejected export attempt")
            }
            throw error
        }
        val writtenId = existing ?: results.getOrNull(1)?.uri?.let { ContentUris.parseId(it) }
            ?: throw BridgeError("ambiguous_export", "Provider did not return an event ID")
        if (!prefs.edit().putLong("row:$token", writtenId).commit()) throw BridgeError("storage_error", "Unable to record exported event")
        if (matchingEvents(calendarId, token).singleOrNull() != writtenId) throw BridgeError("ambiguous_export", "Provider did not preserve the ownership marker")
    }

    private fun remove(call: MethodCall): Boolean {
        val calendarId = selectedCalendar() ?: return false
        requirePermission()
        verifiedDestination(calendarId)
        return removeSlots(calendarId, groupKeys(key(eventId(call))))
    }

    private fun removeSlots(calendarId: Long, keys: List<String>): Boolean {
        var removed = false
        var failure: Exception? = null
        for (key in keys) {
            try {
                if (removeSlot(calendarId, key)) removed = true
            } catch (error: Exception) {
                if (failure == null) failure = error
            }
        }
        failure?.let { throw it }
        return removed
    }

    private fun removeSlot(calendarId: Long, key: String): Boolean {
        requirePermission()
        val calendar = verifiedDestination(calendarId)
        val token = prefs.getString(key, null) ?: return false
        if (prefs.getLong(OWNER_CALENDAR, -1) != calendarId) throw BridgeError("calendar_in_use", "Tracked exports use another calendar")
        val existing = matchingEvents(calendarId, token).singleOrNull()
        if (existing != null) {
            val delete = ContentProviderOperation.newDelete(CalendarContract.Events.CONTENT_URI)
                .withSelection(ownedSelection(), ownedArgs(existing, calendarId, token)).withExpectedCount(1).build()
            activity.contentResolver.applyBatch(CalendarContract.AUTHORITY, arrayListOf(assertDestination(calendar), delete))
            if (matchingEvents(calendarId, token).isNotEmpty()) throw BridgeError("ambiguous_export", "Exported event remains live")
        }
        if (prefs.getBoolean("attempt:$token", false) && existing == null) {
            if (!prefs.contains("row:$token")) throw BridgeError("ambiguous_export", "Previously attempted export cannot be located")
            val rowId = prefs.getLong("row:$token", -1)
            val cursor = activity.contentResolver.query(CalendarContract.Events.CONTENT_URI,
                arrayOf(CalendarContract.Events._ID), "${CalendarContract.Events._ID}=? AND ${CalendarContract.Events.DELETED}=0", arrayOf(rowId.toString()), null)
                ?: throw BridgeError("calendar_provider_error", "Unable to verify exported event")
            cursor.use {
                if (it.moveToFirst()) throw BridgeError("ambiguous_export", "Exported event no longer has its ownership marker")
            }
        }
        if (!prefs.edit().remove(key).remove("attempt:$token").remove("row:$token").commit()) throw BridgeError("storage_error", "Unable to remove export token")
        if (!hasTracked() && !prefs.edit().remove(OWNER_CALENDAR).remove(OWNER_IDENTITY).commit()) throw BridgeError("storage_error", "Unable to clear export calendar")
        return true
    }

    private class BridgeError(val code: String, message: String) : Exception(message)
    companion object {
        private const val REQUEST_PERMISSION = 47231
        private const val SELECTED = "selected_calendar"
        private const val SELECTED_IDENTITY = "selected_identity"
        private const val SELECTION_TOKEN = "selection_token"
        private const val OWNER_CALENDAR = "owner_calendar"
        private const val OWNER_IDENTITY = "owner_identity"
        private const val EVENT_PREFIX = "event:"
        private const val PENDING_PREFIX = "pending:"
    }
}
