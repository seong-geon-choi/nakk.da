package com.sgchoisg.nakkda

import android.app.Activity
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

/**
 * 물때 알림(만조·간조·일출·일몰) — 채널 nakkda/tide_alarm.
 *
 * Dart가 앞으로 30일치 알림 목록([{at, title, text}])을 만들어 넘기면 여기 저장해 두고
 * 가장 가까운 하나만 AlarmManager에 건다. 울리면 알림을 띄우고 다음 것을 다시 건다.
 * 재부팅·앱 업데이트 뒤에도 저장된 목록으로 이어 간다([TideAlarmReceiver]).
 *
 * 정확한 알람 권한(SCHEDULE_EXACT_ALARM)은 요청하지 않는다. 허용돼 있으면(안드로이드 11 이하 등)
 * 정확히, 아니면 10분 창 안에서 울린다(절전 상태에선 조금 늦을 수 있음).
 */
object TideAlarm {
    private const val PREFS = "tide_alarm"
    private const val KEY_ITEMS = "items"
    private const val KEY_LAST_FIRED = "last_fired_at" // 이미 띄운 알림의 가장 늦은 예정 시각
    /** 창 알람(10분)이라 예정 시각이 지나도 아직 안 울렸을 수 있어, 이만큼 지난 것까지 기다린다. */
    private const val PENDING_MS = 10 * 60 * 1000L
    private const val CHANNEL_ID = "nakkda_tide_alarm_channel"
    private const val REQUEST_CODE = 7301
    private const val NOTIFICATION_BASE_ID = 7400
    const val ACTION_FIRE = "com.sgchoisg.nakkda.TIDE_ALARM_FIRE"

    /** 기기가 꺼져 있었거나 늦게 깨어난 경우, 이보다 늦은 알림은 버린다. */
    private const val STALE_MS = 30 * 60 * 1000L

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        val ctx = activity.applicationContext
        MethodChannel(messenger, "nakkda/tide_alarm").setMethodCallHandler { call, result ->
            when (call.method) {
                "schedule" -> {
                    // 이미 띄운 알림은 빼고 저장(다시 예약해도 같은 알림이 두 번 오지 않게).
                    val lastFired = prefs(ctx).getLong(KEY_LAST_FIRED, 0L)
                    val arr = try { JSONArray(call.argument<String>("items") ?: "[]") } catch (_: Exception) { JSONArray() }
                    val keep = (0 until arr.length()).map { arr.getJSONObject(it) }
                        .filter { it.optLong("at") > lastFired }
                    prefs(ctx).edit().putString(KEY_ITEMS, JSONArray(keep).toString()).apply()
                    scheduleNext(ctx)
                    result.success(null)
                }
                "cancel" -> {
                    prefs(ctx).edit().remove(KEY_ITEMS).apply()
                    alarmManager(ctx).cancel(pendingIntent(ctx))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * 저장된 목록에서 가장 가까운 알림 하나를 건다(없으면 해제).
     * 예정 시각이 막 지났는데 아직 안 울린 것(창 알람 지연 중 다시 예약된 경우)은 곧바로 울린다.
     */
    fun scheduleNext(ctx: Context) {
        val am = alarmManager(ctx)
        val pi = pendingIntent(ctx)
        val now = System.currentTimeMillis()
        val next = load(ctx).firstOrNull { it.optLong("at") > now - PENDING_MS }
        if (next == null) {
            am.cancel(pi)
            return
        }
        val at = maxOf(next.optLong("at"), now + 1000L)
        val exact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()
        try {
            if (exact) {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
            } else {
                am.setWindow(AlarmManager.RTC_WAKEUP, at, 10 * 60 * 1000L, pi)
            }
        } catch (_: SecurityException) {
            am.setWindow(AlarmManager.RTC_WAKEUP, at, 10 * 60 * 1000L, pi)
        }
    }

    /** 때가 된 알림을 띄우고 목록에서 지운 뒤 다음 것을 건다. */
    fun fire(ctx: Context) {
        val now = System.currentTimeMillis()
        val all = load(ctx)
        // 창(10분) 안에서 조금 일찍 울릴 수 있어 10분 뒤까지는 지금 것으로 본다.
        val due = all.filter { it.optLong("at") <= now + 10 * 60 * 1000L }
        val rest = all.filter { it.optLong("at") > now + 10 * 60 * 1000L }
        due.filter { now - it.optLong("at") <= STALE_MS }.forEach { notify(ctx, it) }
        val lastFired = maxOf(
            prefs(ctx).getLong(KEY_LAST_FIRED, 0L),
            due.maxOfOrNull { it.optLong("at") } ?: 0L
        )
        prefs(ctx).edit()
            .putString(KEY_ITEMS, JSONArray(rest).toString())
            .putLong(KEY_LAST_FIRED, lastFired)
            .apply()
        scheduleNext(ctx)
    }

    private fun notify(ctx: Context, item: JSONObject) {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // 중요도 높음: 화면 위 팝업 + 기본 알림음. 진동도 켜 둔다(시끄러운 현장 대비).
            // 채널 설정은 처음 만들 때만 적용되고, 이후엔 휴대폰 설정 › 알림에서 사용자가 바꾼다.
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "물때 알림", NotificationManager.IMPORTANCE_HIGH).apply {
                    enableVibration(true)
                }
            )
        }
        val open = PendingIntent.getActivity(
            ctx, REQUEST_CODE,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val n = NotificationCompat.Builder(ctx, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_popup_reminder)
            .setContentTitle(item.optString("title"))
            .setContentText(item.optString("text"))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        try {
            // 같은 시각 알림이 서로 덮어쓰지 않도록 시각으로 ID를 나눈다(분 단위).
            val id = NOTIFICATION_BASE_ID + ((item.optLong("at") / 60000L) % 500).toInt()
            nm.notify(id, n)
        } catch (_: SecurityException) {
            // 알림 권한이 없으면 표시하지 않는다.
        }
    }

    private fun load(ctx: Context): List<JSONObject> {
        val raw = prefs(ctx).getString(KEY_ITEMS, null) ?: return emptyList()
        return try {
            val arr = JSONArray(raw)
            (0 until arr.length()).map { arr.getJSONObject(it) }.sortedBy { it.optLong("at") }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun alarmManager(ctx: Context) =
        ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager

    private fun pendingIntent(ctx: Context): PendingIntent = PendingIntent.getBroadcast(
        ctx, REQUEST_CODE,
        Intent(ctx, TideAlarmReceiver::class.java).setAction(ACTION_FIRE),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
}

/** 알람이 울리면 알림 표시, 재부팅·앱 업데이트 뒤엔 저장된 목록으로 다시 건다. */
class TideAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            TideAlarm.ACTION_FIRE -> TideAlarm.fire(context)
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED ->
                TideAlarm.scheduleNext(context)
        }
    }
}
