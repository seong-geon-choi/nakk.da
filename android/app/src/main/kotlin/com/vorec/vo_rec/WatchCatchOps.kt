package com.sgchoisg.nakkda

import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat

/*
 * 워치 조과 명령(+1/−1/초기화) 처리 — WearListenerService가 받은 명령을 폰의 카운터 세션 경로로 보낸다.
 * (디버그 빌드의 시험용 수신기도 같은 함수를 호출해 실제 워치 없이 동작을 확인한다.)
 */

private const val TAG = "NakkdaWear"
private const val CHANNEL_ID = "nakkda_watch_record"
private const val NOTIF_ID = 1009

/**
 * 워치 조과 명령 처리 — 폰 화면·알림에서 누른 것과 같은 결과가 되도록 카운터 세션이 처리한다.
 * 세션이 꺼져 있으면 이 명령으로 세션을 켠다. 켤 수 없는 상황이면 세션 없이 기록·효과음.
 */
internal fun Context.handleWatchOps(ops: List<CatchOp>) {
    if (ops.isEmpty()) return
    // 설정값(catch_active)이 아니라 실제로 떠 있는지로 판단 — 앱 업데이트 등으로 서비스가 죽어도
    // 설정값은 켜짐으로 남아 있을 수 있고, 그때 백그라운드 시작을 시도하면 거부·강제 종료될 수 있다.
    val active = isServiceForeground(CatchLogService::class.java.name)
    if (active || canStartSession()) {
        val intent = Intent(this, CatchLogService::class.java)
            .setAction(CatchLogService.ACTION_OPS)
            .putExtra(CatchLogService.EXTRA_OPS, CatchLogService.opsToJson(ops))
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(intent)
            else startService(intent)
            Log.i(TAG, "워치 명령 ${ops.size}건 → 카운터 세션(이미 켜짐=$active)")
            return
        } catch (e: Exception) {
            Log.w(TAG, "세션 시작 불가 → 세션 없이 기록: $e")
        }
    }
    recordWatchOpsWithoutSession(ops)
}

/** 세션 없이 기록: 같은 기록 방식(applyOps)·같은 효과음 + '탭하면 카운터 시작' 알림. 백그라운드 스레드에서 호출. */
internal fun Context.recordWatchOpsWithoutSession(ops: List<CatchOp>) {
    Log.i(TAG, "워치 명령 ${ops.size}건 → 세션 없이 기록")
    val results = CatchLogService.applyOps(this, ops)
    notifyCatchCountsChanged()
    CatchLogService.playFeedback(CatchFeedback.shared(this), results)
    if (results.any { it.changed }) postWatchRecordedNotification()
}

/**
 * 지금 카운터 세션(위치 유형 포그라운드 서비스)을 켤 수 있는지 — 앱 화면이 보일 때만.
 * 실기기(Android 17) 확인: 앱이 안 보이면 이동경로 기록(위치 포그라운드 서비스)이 돌고 있어도
 * 서비스 시작 자체는 허용되나 위치 권한이 주어지지 않아 포그라운드 전환이 거부된다
 * ("Foreground service started from background can not have location access").
 * 그래서 화면이 안 보일 때는 시도하지 않고 세션 없이 기록한다.
 */
private fun Context.canStartSession(): Boolean {
    val am = getSystemService(ActivityManager::class.java) ?: return false
    val visible = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
        try { am.appTasks.any { it.taskInfo.isVisible } } catch (_: Exception) { false }
    Log.i(TAG, "세션 시작 가능 판단: 화면 보임=$visible")
    return visible
}

/** 재생 중인 추임새/TTS 중지(세션 효과음 또는 세션 없이 낸 효과음). */
internal fun Context.stopWatchSound() {
    val active = isServiceForeground(CatchLogService::class.java.name)
    if (active) {
        try {
            startForegroundService(Intent(this, CatchLogService::class.java)
                .setAction(CatchLogService.ACTION_STOP_SOUND))
        } catch (_: Exception) {}
    }
    CatchFeedback.stopShared()
}

/** 카운터·지도 화면이 떠 있으면 즉시 갱신 + 워치로 최신 수 반영. */
internal fun Context.notifyCatchCountsChanged() {
    try {
        sendBroadcast(
            Intent(CatchLogService.ACTION_COUNTS_CHANGED).setPackage(packageName))
    } catch (_: Exception) {}
    CatchLogService.pushStateToWatch(this)
}

/** '워치에서 기록됨 — 탭하면 카운터 세션 시작' 알림(일반 알림이라 백그라운드에서도 가능). */
private fun Context.postWatchRecordedNotification() {
    val nm = getSystemService(NotificationManager::class.java) ?: return
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID, "워치 조과 기록", NotificationManager.IMPORTANCE_LOW
            ).apply { setShowBadge(false); setSound(null, null) })
    }
    val species = CatchLogService.loadSpecies(this)
    val counts = CatchLogService.loadCountsFromFile(this)
    val summary = if (species.isEmpty()) {
        "탭하여 카운터 열기"
    } else {
        species.joinToString(" · ") { "$it ${counts[it] ?: 0}" }
    }
    val openPi = PendingIntent.getActivity(
        this, 301,
        // 탭 = 카운터 세션 시작 + 카운터 화면(홈화면 바로가기와 같은 트램펄린).
        Intent(this, CounterLauncherActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
    val notif = NotificationCompat.Builder(this, CHANNEL_ID)
        .setContentTitle("워치에서 조과 기록됨 · 탭하면 카운터 시작")
        .setContentText(summary)
        .setSmallIcon(android.R.drawable.ic_menu_edit)
        .setContentIntent(openPi)
        .setAutoCancel(true)
        .setOnlyAlertOnce(true)
        .setSilent(true)
        .build()
    try { nm.notify(NOTIF_ID, notif) } catch (_: Exception) {}
}

/** 이 앱의 해당 서비스가 지금 포그라운드로 떠 있는지(자기 앱 서비스는 조회 가능). */
private fun Context.isServiceForeground(className: String): Boolean = try {
    @Suppress("DEPRECATION")
    getSystemService(ActivityManager::class.java)?.getRunningServices(50)
        ?.any { it.foreground && it.service.className == className } == true
} catch (_: Exception) { false }
