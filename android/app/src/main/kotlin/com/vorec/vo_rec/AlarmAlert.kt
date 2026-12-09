package com.sgchoisg.nakkda

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat

/**
 * 알람형 알림 공용 함수 — 출퇴근 도착 알람·물때 알림이 같이 쓴다.
 * 잠금화면 위 전체화면([AlarmActivity]) + '끄기' 버튼 + 알림을 밀어 닫으면 중지.
 * '끄기'·밀어 닫기·화면의 끄기 버튼·1분 자동 종료는 모두 [stopIntent]를 보낸다.
 */
object AlarmAlert {
    const val EXTRA_TITLE = "alarm_title"
    const val EXTRA_MESSAGE = "alarm_message"
    const val EXTRA_STOP = "alarm_stop"
    const val DURATION_MS = 60_000L // 1분 뒤 자동 종료

    /**
     * @param insistent true면 채널 알림음·진동을 끌 때까지 반복(서비스 없이 시스템이 재생 —
     *   물때 알림처럼 알람 리시버에서 바로 울릴 때). 소리를 서비스가 직접 내면 false.
     */
    fun post(
        ctx: Context,
        channelId: String,
        notifId: Int,
        title: String,
        text: String,
        screenTitle: String,
        screenMessage: String,
        stopIntent: PendingIntent,
        insistent: Boolean,
    ) {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val screen = Intent(ctx, AlarmActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            .putExtra(EXTRA_TITLE, screenTitle)
            .putExtra(EXTRA_MESSAGE, screenMessage)
            .putExtra(EXTRA_STOP, stopIntent)
        val screenPi = PendingIntent.getActivity(ctx, notifId, screen, flags)
        val builder = NotificationCompat.Builder(ctx, channelId)
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle(title)
            .setContentText(text)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setAutoCancel(false)
            .setFullScreenIntent(screenPi, true)
            .setContentIntent(screenPi)
            .setDeleteIntent(stopIntent) // 밀어 닫아도 알람 중지
            .addAction(0, "끄기", stopIntent)
        if (insistent) builder.setTimeoutAfter(DURATION_MS) // 알림이 사라지면 반복 소리도 멈춘다
        val n = builder.build()
        if (insistent) n.flags = n.flags or Notification.FLAG_INSISTENT
        try {
            (ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(notifId, n)
        } catch (_: SecurityException) {
            // 알림 권한이 없으면 표시하지 않는다.
        }
    }
}
