package com.sgchoisg.nakkda

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

/**
 * 앱 업데이트나 재부팅(시스템 재시작 포함)으로 프로세스가 종료되면 이동경로 기록 서비스는 자동으로 다시 시작되지 않는다
 * (사용 중 위치 권한만 쓰므로 백그라운드에서 다시 켜도 위치를 받을 수 없음).
 * 기록 중이었으면 알림으로 알리고, 누르면 앱이 열리며 기록이 다시 시작된다(앱 시작 시 정합화).
 */
class TrackingResumeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // 업데이트 또는 재부팅(시스템만 재시작돼도 BOOT_COMPLETED가 옴)으로 기록 서비스가 종료된 경우.
        val reboot = intent.action == Intent.ACTION_BOOT_COMPLETED
        if (!reboot && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        // 강제 종료라 onDestroy가 불리지 않아 '기록 중' 표시가 남아 있다.
        val active = context.getSharedPreferences(LocationTrackingService.PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(LocationTrackingService.PREFS_ACTIVE_KEY, false)
        if (!active) return

        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "이동경로 기록 중지 알림", NotificationManager.IMPORTANCE_HIGH)
            )
        }
        val open = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle("이동경로 기록이 멈췄습니다")
            .setContentText(
                if (reboot) "휴대폰이 다시 시작되어 기록이 중지됐어요. 눌러서 다시 시작하세요."
                else "앱이 업데이트되어 기록이 중지됐어요. 눌러서 다시 시작하세요.")
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        try {
            nm.notify(NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // 알림 권한이 없으면 표시하지 않는다.
        }
    }

    companion object {
        private const val CHANNEL_ID = "nakkda_tracking_resume_channel"
        const val NOTIFICATION_ID = 1019
    }
}
