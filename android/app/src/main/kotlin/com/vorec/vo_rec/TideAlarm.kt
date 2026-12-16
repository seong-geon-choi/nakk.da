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
import android.media.AudioAttributes
import android.media.RingtoneManager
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
    // 채널 소리 설정은 만든 뒤 바꿀 수 없어 새 채널로 교체(알람음으로 반복). 옛 채널은 지운다.
    private const val CHANNEL_ID = "nakkda_tide_alarm_v2"
    private const val CHANNEL_OLD = "nakkda_tide_alarm_channel"
    const val ACTION_DISMISS = "com.sgchoisg.nakkda.TIDE_ALARM_DISMISS"
    const val EXTRA_NOTIF_ID = "notif_id"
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
                // 설정 화면 '알림 시험': 지금 바로 실제와 같은 알람을 한 번 울린다.
                "test" -> {
                    notify(ctx, JSONObject()
                        .put("at", System.currentTimeMillis())
                        .put("title", "물때 알림 시험")
                        .put("text", "만조·간조·일출·일몰 알림은 이렇게 울립니다"))
                    result.success(null)
                }
                // 안드로이드 14+는 알람·전화 앱이 아니면 '전체 화면 알림'이 기본으로 꺼져 있을 수 있다.
                // 꺼져 있으면 물때 알림이 전체 화면 대신 일반 알림으로만 뜨므로 설정으로 안내한다.
                "canFullScreen" -> {
                    val ok = Build.VERSION.SDK_INT < 34 ||
                        (ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                            .canUseFullScreenIntent()
                    result.success(ok)
                }
                "openFullScreenSettings" -> {
                    if (Build.VERSION.SDK_INT >= 34) {
                        try {
                            activity.startActivity(
                                Intent(android.provider.Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT)
                                    .setData(android.net.Uri.parse("package:" + ctx.packageName))
                            )
                        } catch (_: Exception) {
                            activity.startActivity(
                                Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                    .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, ctx.packageName)
                            )
                        }
                    }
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

    /** 알람형 알림([AlarmAlert]): 전체화면 + 끄기, 1분 뒤 자동 종료. */
    private fun notify(ctx: Context, item: JSONObject) {
        ensureChannel(ctx)
        // 같은 시각 알림이 서로 덮어쓰지 않도록 시각으로 ID를 나눈다(분 단위).
        val id = NOTIFICATION_BASE_ID + ((item.optLong("at") / 60000L) % 500).toInt()
        val stop = PendingIntent.getBroadcast(
            ctx, id,
            Intent(ctx, TideAlarmReceiver::class.java).setAction(ACTION_DISMISS).putExtra(EXTRA_NOTIF_ID, id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val title = item.optString("title")
        val text = item.optString("text")
        AlarmAlert.post(
            ctx, CHANNEL_ID, id,
            title = title,
            text = text,
            screenTitle = "🌊 $title",
            screenMessage = text,
            stopIntent = stop,
            insistent = true, // 리시버에서 바로 울리므로 시스템이 채널 소리·진동을 끌 때까지 반복
        )
    }

    /**
     * 알람음을 쓰되 알림 음량 경로(USAGE_NOTIFICATION)로 울리는 채널 — 휴대폰 소리 모드를 따른다:
     * 소리 모드면 알람음+진동, 진동 모드면 진동만, 무음이면 조용히(끌 때까지·최대 1분 반복).
     */
    private fun ensureChannel(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try { nm.deleteNotificationChannel(CHANNEL_OLD) } catch (_: Exception) {}
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "물때 알림", NotificationManager.IMPORTANCE_HIGH).apply {
                setSound(sound, AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build())
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 600, 400)
            }
        )
    }

    /** '끄기'·밀어 닫기·전체화면의 끄기 → 알림을 지워 반복 소리를 멈춘다. */
    fun dismiss(ctx: Context, notifId: Int) {
        (ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(notifId)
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
            TideAlarm.ACTION_DISMISS ->
                TideAlarm.dismiss(context, intent.getIntExtra(TideAlarm.EXTRA_NOTIF_ID, 0))
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED ->
                TideAlarm.scheduleNext(context)
        }
    }
}
