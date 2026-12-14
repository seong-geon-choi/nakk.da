package com.sgchoisg.nakkda

import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.util.Log
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import androidx.core.app.NotificationCompat
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService

/**
 * 워치로부터 Data Layer 메시지를 수신해 조과 카운트/효과음에 반영한다
 * (폰 UI가 떠 있지 않아도 Data Layer가 이 서비스를 깨운다).
 * - /nakkda/count/add,   payload=어종 인덱스 → 해당 어종 +1   (구버전 워치)
 * - /nakkda/count/remove, payload=어종 인덱스 → 해당 어종 −1   (구버전 워치)
 * - /nakkda/count/ops, payload=명령 묶음 JSON  → 번호 붙은 +1/−1/초기화(신버전 워치, 재전송·중복 방지)
 * - /nakkda/count/stop                        → 재생 중인 추임새/TTS 중지
 * - /nakkda/count/request                      → 현재 어종·조과 상태를 워치로 즉시 push
 * - /nakkda/chart/request                      → 그래프(시간당 조과+조위) 데이터를 워치로 push
 * - /nakkda/settings/color, payload="side,idx"  → 워치에서 바꾼 카운터 색을 폰 설정에 반영
 * - /nakkda/count/reset                        → 오늘 조과 기록 전체 삭제(워치 '기록 초기화')
 * - /nakkda/screen/save, payload=이미지 바이트   → 워치 화면을 갤러리에 저장 + 오늘 메모에 첨부
 * - /nakkda/fishing/end, payload=카운터 캡처   → 오늘 메모에 카운터 화면 + 조과 요약(수 + 그래프 이미지) 기록
 *
 * 조과 명령은 폰에서 누른 것과 같은 결과가 되도록 카운터 세션(CatchLogService)이 처리하며,
 * 세션이 꺼져 있으면 켠다. 안드로이드가 백그라운드 세션 시작을 막는 상황(앱 화면이 안 보임)이면
 * 세션 없이 같은 방식으로 기록하고 같은 효과음을 낸 뒤,
 * 탭하면 세션을 시작하는 알림을 띄운다.
 */
class WearListenerService : WearableListenerService() {

    override fun onMessageReceived(event: MessageEvent) {
        when (event.path) {
            PATH_COUNT_ADD -> handleWatchOps(listOf(legacyOp(CatchLogService.OP_ADD, parseIndex(event.data))))
            PATH_COUNT_REMOVE -> handleWatchOps(listOf(legacyOp(CatchLogService.OP_REMOVE, parseIndex(event.data))))
            PATH_COUNT_OPS -> handleWatchOps(CatchLogService.parseOps(String(event.data)))
            PATH_STOP_SOUND -> stopWatchSound()
            PATH_STATE_REQUEST -> {
                CatchLogService.pushStateToWatch(this)
                // 워치 앱 진입 때 설정도 다시 보내, 폰 기본값 변경(앱 업데이트)이 워치에 반영되게.
                WatchSettings.push(this)
                // 폰 카메라가 이미 떠 있으면(블랙박스 등 녹화 중) 상태도 알려, 워치가 실행 확인을 다시 묻지 않게.
                requestCameraState()
            }
            PATH_CHART_REQUEST -> CatchLogService.pushChartStateToWatch(this)
            // 이미 떠 있으면(녹화 중일 수 있음) 새로 열지 않는다 — 새로 열면 녹화가 끊긴다.
            // 대신 미리보기를 다시 켜고 현재 상태를 알린다.
            PATH_CAMERA_OPEN -> if (CameraLockActivity.current != null) {
                sendBroadcast(Intent(ACTION_CAMERA_PREVIEW).setPackage(packageName).putExtra("on", true))
                requestCameraState()
            } else {
                launchCamera()
            }
            PATH_CAMERA_CLOSE ->
                sendBroadcast(Intent(ACTION_CLOSE_CAMERA).setPackage(packageName))
            // 워치 화면 켜짐/꺼짐에 따라 미리보기 전송 재개/중지(payload 1/0).
            PATH_CAMERA_PREVIEW -> sendBroadcast(
                Intent(ACTION_CAMERA_PREVIEW).setPackage(packageName)
                    .putExtra("on", event.data.firstOrNull() != 0.toByte()))
            PATH_CAMERA_SHOOT -> sendBroadcast(
                Intent(ACTION_CAMERA_SHOOT).setPackage(packageName)
                    .putExtra("delay", parseIndex(event.data)))
            PATH_CAMERA_FLIP ->
                sendBroadcast(Intent(ACTION_CAMERA_FLIP).setPackage(packageName))
            // 사진/동영상 모드 전환(payload 1=동영상, 0=사진).
            PATH_CAMERA_MODE -> sendBroadcast(
                Intent(ACTION_CAMERA_MODE).setPackage(packageName)
                    .putExtra("video", event.data.firstOrNull() == 1.toByte())
                    .putExtra("blackbox", event.data.firstOrNull() == 2.toByte())) // 동영상↔블랙박스 전환
            // 녹화 시작("start,지연초")/정지("stop").
            PATH_CAMERA_RECORD -> {
                val parts = String(event.data).split(",")
                // 카메라가 닫혀 있는데 녹화 시작이 오면(워치 빠른 녹화) 동영상으로 열고 바로 녹화.
                if (parts.getOrNull(0) == "start" && CameraLockActivity.current == null) {
                    launchCamera(autoRecord = true)
                    return
                }
                sendBroadcast(
                    Intent(ACTION_CAMERA_RECORD).setPackage(packageName)
                        .putExtra("start", parts.getOrNull(0) == "start")
                        .putExtra("end", parts.getOrNull(0) == "end") // 블랙박스 끝내기(저장 안 함)
                        .putExtra("delay", parts.getOrNull(1)?.toIntOrNull() ?: 0))
            }
            PATH_SETTINGS_COLOR -> WatchSettings.setColorFromWatch(this, event.data)
            PATH_COUNT_RESET -> handleWatchOps(listOf(legacyOp(CatchLogService.OP_RESET, -1)))
            PATH_SCREEN_SAVE -> saveWatchScreen(event.data)
            PATH_FISHING_END -> CatchSummary.write(this, CatchSummary.today(), event.data)
        }
    }

    /**
     * 워치 요청으로 폰 카메라(셀카)를 포그라운드로 연다 — 흔들기 카메라와 동일 메커니즘.
     * 오버레이 권한이 있으면 바로 실행, 없으면 전면 인텐트 알림으로 폴백.
     */
    /** 떠 있는 폰 카메라에 현재 상태를 워치로 다시 보내게 한다(없으면 아무것도 안 함). */
    private fun requestCameraState() {
        if (CameraLockActivity.current == null) return
        sendBroadcast(Intent(ACTION_CAMERA_REPORT).setPackage(packageName))
    }

    private fun launchCamera(autoRecord: Boolean = false) {
        val intent = Intent(this, CameraLockActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            .putExtra("selfie", true)
            .putExtra("autoRecord", autoRecord)
        if (Settings.canDrawOverlays(this)) {
            try { startActivity(intent); return } catch (_: Exception) {}
        }
        val pi = PendingIntent.getActivity(
            this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val nm = getSystemService(NotificationManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(
                    CAMERA_CHANNEL_ID, "워치 카메라 실행", NotificationManager.IMPORTANCE_HIGH))
        }
        val notif = NotificationCompat.Builder(this, CAMERA_CHANNEL_ID)
            .setContentTitle("카메라 실행")
            .setContentText("워치에서 카메라를 엽니다")
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_EVENT)
            .setAutoCancel(true)
            .setFullScreenIntent(pi, true)
            .setContentIntent(pi)
            .build()
        nm.notify(CAMERA_NOTIF_ID, notif)
    }

    private fun parseIndex(data: ByteArray?): Int =
        data?.let { String(it).trim().toIntOrNull() } ?: 0

    /** 구버전 워치의 단건 명령(번호·누른 시각 없음 → 중복 검사 없이 지금 시각으로). */
    private fun legacyOp(op: String, index: Int) =
        CatchOp(id = null, op = op, index = index, species = null, at = null)


    /**
     * 워치 화면 캡처를 갤러리(DCIM/nakkda)에 저장하고, 그 경로를 오늘 메모에 사진 항목으로 추가.
     * (onMessageReceived는 백그라운드 스레드라 파일·위치 조회를 동기로 해도 된다.)
     */
    private fun saveWatchScreen(bytes: ByteArray?) {
        if (bytes == null || bytes.isEmpty()) return
        val isPng = bytes.size > 4 && bytes[0] == 0x89.toByte() && bytes[1] == 'P'.code.toByte()
        val mime = if (isPng) "image/png" else "image/jpeg"
        val ext = if (isPng) ".png" else ".jpg"
        val ts = SimpleDateFormat("yyyyMMdd_HHmmss_SSS", Locale.US).format(Date())
        val path = CatchSummary.saveImageToGallery(this, bytes, mime, "NAKKDA_WATCH_$ts$ext") ?: return
        val loc = CatchLogService.lastLocationBlocking(this)
        CatchLogService.appendPhotoToFile(this, path, loc?.first, loc?.second)
        // 지도 등 열린 화면이 오늘 파일을 다시 읽도록 갱신 신호.
        notifyCatchCountsChanged()
    }

    companion object {
        private const val PATH_COUNT_ADD = "/nakkda/count/add"
        private const val PATH_COUNT_REMOVE = "/nakkda/count/remove"
        private const val PATH_COUNT_OPS = "/nakkda/count/ops"
        private const val PATH_STOP_SOUND = "/nakkda/count/stop"
        private const val PATH_STATE_REQUEST = "/nakkda/count/request"
        private const val PATH_CHART_REQUEST = "/nakkda/chart/request"
        private const val PATH_CAMERA_OPEN = "/nakkda/camera/open"
        private const val PATH_CAMERA_CLOSE = "/nakkda/camera/close"
        private const val PATH_CAMERA_SHOOT = "/nakkda/camera/shoot"
        private const val PATH_CAMERA_FLIP = "/nakkda/camera/flip"
        private const val PATH_CAMERA_PREVIEW = "/nakkda/camera/preview"
        private const val PATH_CAMERA_MODE = "/nakkda/camera/mode"
        private const val PATH_CAMERA_RECORD = "/nakkda/camera/record"
        private const val PATH_SETTINGS_COLOR = "/nakkda/settings/color"
        private const val PATH_COUNT_RESET = "/nakkda/count/reset"
        private const val PATH_SCREEN_SAVE = "/nakkda/screen/save"
        private const val PATH_FISHING_END = "/nakkda/fishing/end"
        private const val CAMERA_CHANNEL_ID = "nakkda_watch_camera"
        private const val CAMERA_NOTIF_ID = 1010
        // CameraLockActivity가 수신하는 브로드캐스트(워치 카메라 조작).
        const val ACTION_CLOSE_CAMERA = "com.sgchoisg.nakkda.CLOSE_CAMERA"
        const val ACTION_CAMERA_SHOOT = "com.sgchoisg.nakkda.CAMERA_SHOOT"
        const val ACTION_CAMERA_FLIP = "com.sgchoisg.nakkda.CAMERA_FLIP"
        const val ACTION_CAMERA_PREVIEW = "com.sgchoisg.nakkda.CAMERA_PREVIEW"
        const val ACTION_CAMERA_MODE = "com.sgchoisg.nakkda.CAMERA_MODE"
        const val ACTION_CAMERA_RECORD = "com.sgchoisg.nakkda.CAMERA_RECORD"
        const val ACTION_CAMERA_REPORT = "com.sgchoisg.nakkda.CAMERA_REPORT"
    }
}
