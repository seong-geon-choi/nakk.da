package com.sgchoisg.nakkda

import android.annotation.SuppressLint
import android.app.*
import android.content.*
import android.content.pm.ApplicationInfo
import android.content.pm.ServiceInfo
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.TriggerEvent
import android.hardware.TriggerEventListener
import android.location.Location
import android.os.*
import androidx.core.app.NotificationCompat
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import org.json.JSONArray
import java.text.SimpleDateFormat
import java.util.Locale

class LocationTrackingService : Service() {

    companion object {
        private const val CHANNEL_ID = "nakkda_tracking_channel"
        private const val NOTIFICATION_ID = 1004
        const val ACTION_STOP = "com.sgchoisg.nakkda.STOP_TRACKING"
        // 정지 판정 타이머용 알람(앱 안에서만 받음)
        private const val ACTION_STILL_CHECK = "com.sgchoisg.nakkda.STILL_CHECK"
        private const val ACTION_LOW_POWER = "com.sgchoisg.nakkda.STILL_LOW_POWER"
        const val PREFS_NAME = "nakkda_track_prefs"
        const val PREFS_PENDING_KEY = "pending_points"
        const val PREFS_STAY_KEY = "pending_stays"
        const val PREFS_ACTIVE_KEY = "tracking_active"
        private const val PREFS_INTERVAL_KEY = "tracking_interval_m" // 마지막 사용자 설정 기록 간격
        const val PREFS_QUICK_LAUNCH_MODE_KEY = "quick_launch_mode"
        const val PREFS_SHAKE_THRESHOLD_KEY = "shake_threshold_g"
        const val PREFS_SHAKE_ACTION_KEY = "shake_action"
        @JvmField val pendingLock = Any()
        private const val EXTRA_INTERVAL = "intervalMeters"
        private const val UPDATE_INTERVAL_MS = 10000L  // 이동 중 위치 갱신 주기
        private const val FASTEST_INTERVAL_MS = 2000L  // 최소 갱신 간격
        // 배터리: 속도 구간별 요청 간격(저장 간격이 넓은 순항·고속은 GPS도 덜 자주 켠다).
        //   조업/정지·저속이동 10초, 순항(150m 저장) 20초, 고속(500m 저장) 30초.
        private val TIER_INTERVAL_MS = longArrayOf(10_000L, 10_000L, 20_000L, 30_000L)
        // 배터리: 위치는 계속 잡되 최대 1분치를 모아 한 번에 전달(그동안 CPU가 잠들 수 있음).
        private const val MAX_BATCH_DELAY_MS = 60_000L
        // 정지 감지(배터리 절감): 반경 안에서 이 시간 이상 머물면 저전력 모드로 전환
        private const val STILL_ENTER_MS = 3 * 60 * 1000L   // 3분 이상 정지 시 진입
        // 순항 이상 속도에서 위치가 끊겼을 때(터널) 시간만으로 정지 판정하기까지의 시간.
        private const val STILL_ENTER_FAST_MS = 10 * 60 * 1000L
        private const val STILL_RADIUS_M = 40f              // 정지로 간주할 반경
        private const val STILL_INTERVAL_MS = 3 * 60 * 1000L // 정지 중 위치 확인 주기(저전력)
        // 위치 없이 시간만으로 정지 판정했을 때, 저전력 전환 전 이동 요청을 유지하는 시간.
        // (지하철 환승 대기 후 열차가 움직여도 움직임 센서가 반응하지 않아 역을 놓치는 문제)
        private const val STILL_CONFIRM_MS = 10 * 60 * 1000L
        // 걷다가 위치가 끊겨 정지로 판정했을 때 네트워크 위치 확인 간격(지하철 역 사이 약 1~2분).
        private const val STILL_PROBE_INTERVAL_MS = 30_000L
        // 체류 합치기: 이 거리 안에서 다시 체류하면 하나로 합친다
        // (실내 GPS 흔들림으로 반경을 잠깐 벗어나 체류가 둘로 나뉘는 문제).
        private const val STAY_MERGE_DIST_M = 100f
        // 체류가 끝난 뒤 그 자리를 벗어난 점이 저장되지 않은 채 이 시간 안에 같은 곳에서 다시
        // 체류하면 하나로 합친다(사무실·집 안에서 잠깐 움직여 체류가 쪼개지는 문제).
        private const val STAY_HOLD_MS = 30 * 60 * 1000L

        private const val DIAG_KEEP_DAYS = 7 // 디버그 진단 기록 보관 일수

        fun getQuickLaunchMode(context: Context): String =
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(PREFS_QUICK_LAUNCH_MODE_KEY, "shake") ?: "shake"

        fun getShakeThresholdG(context: Context): Float =
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getFloat(PREFS_SHAKE_THRESHOLD_KEY, 3.5f)

        fun getShakeAction(context: Context): String =
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(PREFS_SHAKE_ACTION_KEY, "voice") ?: "voice"

        fun start(context: Context, intervalMeters: Int) {
            val intent = Intent(context, LocationTrackingService::class.java)
                .apply { putExtra(EXTRA_INTERVAL, intervalMeters) }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            // 실행 중이면 모아 둔 위치를 받아 저장한 뒤 종료(마지막 최대 1분치 손실 방지).
            val svc = instance
            if (svc != null) svc.flushThenStop()
            else context.stopService(Intent(context, LocationTrackingService::class.java))
        }

        @Volatile private var instance: LocationTrackingService? = null

        /** 모아 둔(일괄 전달 대기) 위치를 즉시 받아 처리한다 — 지도 화면 진입 시 최신 경로·현재 위치용.
         *  기록 중이 아니면 바로 done. done은 메인 스레드에서 호출된다. */
        fun flush(done: () -> Unit) {
            val svc = instance
            val task = try { svc?.fusedClient?.flushLocations() } catch (_: Exception) { null }
            if (svc == null || task == null) {
                done()
                return
            }
            // 플러시된 위치 콜백(메인 루퍼)이 처리된 뒤에 done.
            task.addOnCompleteListener { svc.mainHandler.post(done) }
        }

        /** 저장 보류 중인 최신 점("위도,경도,시각") — 튄 점 판정 전이라 저장하지 않고 지도 표시에만 쓴다.
         *  메인 스레드에서 호출(보류 점도 메인 루퍼에서만 바뀐다). 없으면 null. */
        fun heldPoint(): String? {
            val svc = instance ?: return null
            val h = svc.filter.latestPending ?: return null
            return "${h.lat},${h.lng},${svc.timeFmt.format(java.util.Date(h.timeMs))}"
        }
    }

    private var fusedClient: FusedLocationProviderClient? = null
    // 경로 점 판정(저장 간격·흔들림·튄 점) — 안드로이드 의존 없는 별도 클래스.
    private val filter = TrackPointFilter(object : TrackPointFilter.Output {
        override fun commit(f: Fix) = commitPoint(f)
        override fun diag(f: Fix, decision: String, threshold: Float, noise: Float, moved: Float) =
            diagFix(f, decision, threshold, noise, moved)
        override fun replaced(dropped: Fix, by: Fix) {
            // 튄 점이 정지 기준점이었으면 새 점으로 옮긴다(체류가 튄 자리에 기록되지 않게).
            if (anchorLocation != null && anchorLocation === dropped.src) anchorLocation = by.src as? Location
        }
    })

    // 정지 감지 상태
    private var isStill = false
    private var stillUnconfirmed = false // 시간만으로 정지 판정 — 아직 이동 요청 유지 중
    // 걷다가 위치가 끊겨 정지 판정 — 네트워크 위치 확인 중. 승강장에서 기다리는 동안 제자리 위치가 와도
    // 저전력으로 바꾸지 않는다(곧 열차가 출발하면 역을 놓침). STILL_CONFIRM_MS 뒤 저전력.
    private var stillProbing = false
    private val switchToLowPower = Runnable { if (isStill) requestStillLowPower() }

    // Handler 타이머는 화면이 꺼져 휴대폰이 잠들면 시간이 멈춘다 — 실내에서 위치가 안 오면 깨울 일이 없어
    // 3분 정지 판정이 20~30분으로 늘고 그동안 GPS가 계속 켜져 있었다. 같은 시각에 잠들어 있어도 깨우는
    // 알람을 함께 건다(정확 알람 권한 없이 — 몇 분 늦을 수는 있음). 먼저 오는 쪽이 실행한다.
    private val alarmManager by lazy { getSystemService(Context.ALARM_SERVICE) as AlarmManager }
    private fun timerIntent(action: String): PendingIntent = PendingIntent.getBroadcast(
        this, action.hashCode(), Intent(action).setPackage(packageName),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    private fun postTimer(r: Runnable, action: String, delayMs: Long) {
        mainHandler.removeCallbacks(r)
        mainHandler.postDelayed(r, delayMs)
        try {
            alarmManager.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,
                SystemClock.elapsedRealtime() + delayMs, timerIntent(action))
        } catch (_: Exception) {}
    }
    private fun cancelTimer(r: Runnable, action: String) {
        mainHandler.removeCallbacks(r)
        try { alarmManager.cancel(timerIntent(action)) } catch (_: Exception) {}
    }
    private val timerReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val r = when (intent?.action) {
                ACTION_STILL_CHECK -> stillCheck
                ACTION_LOW_POWER -> switchToLowPower
                else -> return
            }
            mainHandler.removeCallbacks(r)
            r.run()
        }
    }

    /** 끝났지만 아직 기록하지 않은 체류 — 곧이어 근처에서 다시 체류하면 합친다. */
    private class PendingStay(val loc: Location, val startMs: Long, val endMs: Long, val lastFixMs: Long) {
        var checked = false // 체류 직후 첫 위치로 '끊긴 채 이동' 여부를 확인했는지
    }
    private var pendingStay: PendingStay? = null
    private var stayLocation: Location? = null // 합쳐진 체류의 좌표(첫 체류 기준점)
    private val flushPendingStayRunnable = Runnable { flushPendingStay() }
    private var anchorLocation: Location? = null  // 정지 판정 기준점
    private var anchorSinceMs = 0L                 // 기준점에 머물기 시작한 시각(elapsedRealtime)
    private var anchorSinceWallMs = 0L             // 같은 시각(wall clock) — 체류 시작 시각으로 기록
    private var stillStartWallMs = 0L              // 체류 시작 시각(wall clock, 체류지점 기록용)
    // 기준점 반경 안에서 마지막으로 위치가 잡힌 시각(wall clock) — 체류의 실제 근거.
    // 지하로 들어가 위치가 끊기면 이 시각 이후는 '머문 것'인지 '이동한 것'인지 알 수 없다.
    private var anchorLastFixWallMs = 0L
    private var sensorManager: SensorManager? = null
    private var significantMotion: Sensor? = null
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }

    // 기준점에 STILL_ENTER_MS 동안 새 위치가 안 와도 정지로 판정한다.
    // 이동 중 요청은 최소 이동거리(minDistanceMeters) 필터가 있어 가만히 있으면 픽스가 오지 않으므로,
    // 픽스가 올 때만 판정하면 떠나는 순간에야 정지로 들어가 체류 시간이 0분이 된다.
    // 순항 이상으로 달리던 중이면 터널처럼 위치만 끊긴 것일 수 있어 STILL_ENTER_FAST_MS까지 기다린다.
    private val stillCheck: Runnable = Runnable {
        val enterIfStill = Runnable {
            if (!isStill && anchorLocation != null) {
                val need = if (filter.speedTier >= 2) STILL_ENTER_FAST_MS else STILL_ENTER_MS
                val elapsed = SystemClock.elapsedRealtime() - anchorSinceMs
                if (elapsed >= need) enterStill(confirmed = false)
                else if (elapsed >= STILL_ENTER_MS) postTimer(stillCheck, ACTION_STILL_CHECK, need - elapsed)
            }
        }
        val flush = try { fusedClient?.flushLocations() } catch (_: Exception) { null }
        if (flush == null) enterIfStill.run()
        else flush.addOnCompleteListener { mainHandler.post(enterIfStill) }
    }

    // 저전력 모드 중 유의미한 움직임이 감지되면 즉시 이동 모드로 복귀(권한 불필요).
    private val motionListener = object : TriggerEventListener() {
        override fun onTrigger(event: TriggerEvent?) {
            mainHandler.post { exitStill() }
        }
    }

    private val locationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            // 일괄 전달(MAX_BATCH_DELAY_MS)이면 여러 위치가 시간순으로 온다 — 모두 처리.
            for (location in result.locations) onLocation(location)
            // 속도 구간이 바뀌었으면 요청 간격도 바꾼다.
            if (!isStill && requestedTier != filter.speedTier) requestMoving()
        }
    }

    private fun onLocation(location: Location) {
        val f = location.toFix()
        // 받자마자 버릴 위치(너무 부정확, GPS 수신 중 섞인 거친 위치)
        if (!filter.admit(f)) return
        checkPendingStay(location)
        // 체류 중 반경 안의 위치는 흔들림 — 경로에 저장하지 않는다(체류 아이콘이 그 장소를 나타냄).
        // 반경을 벗어나면 아래 정상 처리 후 evaluateStillness에서 체류를 끝낸다.
        if (isStill) {
            val anchor = anchorLocation
            if (anchor != null) {
                val d = anchor.distanceTo(location)
                val radius = stillRadius(anchor, location)
                if (d <= radius) {
                    anchorLastFixWallMs = location.time
                    diag(location, "skip_still", radius, radius, d)
                    evaluateStillness(location)
                    return
                }
            }
        }
        filter.process(f)
        evaluateStillness(location)
    }

    private fun Location.toFix() = Fix(
        lat = latitude,
        lng = longitude,
        acc = if (hasAccuracy()) accuracy else 0f,
        speed = if (hasSpeed()) speed else null,
        timeMs = time,
        src = this,
    )

    /** GPS 없이 와이파이·기지국으로 잡힌 거친 위치인지(지하철 역·실내). */
    private fun isCoarse(l: Location): Boolean = accOf(l) > TrackPointFilter.COARSE_ACCURACY_M

    /** 두 위치의 오차를 감안한 흔들림 거리(m) — 정지 판정 반경에 쓴다. */
    private fun noiseMeters(a: Location, b: Location): Float = TrackPointFilter.noise(accOf(a), accOf(b))

    /** 경로 점 확정 저장. 체류 자리를 벗어난 점이면 보류 중인 체류를 기록한다(더 합칠 일 없음). */
    private fun commitPoint(f: Fix) {
        savePoint(f.lat, f.lng, f.timeMs)
        val p = pendingStay ?: return
        val l = f.src as? Location ?: return
        if (p.loc.distanceTo(l) > STAY_MERGE_DIST_M + maxOf(accOf(p.loc), accOf(l))) flushPendingStay()
    }

    // 연속 픽스로 정지/이동을 판정하고 모드를 전환한다.
    private fun evaluateStillness(location: Location) {
        if (isStill) {
            // 저전력 폴링 중에도 반경을 벗어나면 이동 모드로 복귀
            val anchor = anchorLocation
            if (anchor == null || anchor.distanceTo(location) > stillRadius(anchor, location)) {
                exitStill()
                checkPendingStay(location)
            } else if (stillUnconfirmed && !stillProbing) requestStillLowPower() // 제자리 확인 → 저전력
            return
        }
        val anchor = anchorLocation
        // 기준점이 거친 위치(지하철 역 등, 오차 100m+)인데 정확한 위치가 오면 기준점을 옮긴다 —
        // 거친 기준점의 넓은 반경 안에서 걸어 다닌 것을 '머문 것'으로 보지 않게.
        if (anchor == null || (isCoarse(anchor) && !isCoarse(location)) ||
            anchor.distanceTo(location) > stillRadius(anchor, location)
        ) {
            anchorLocation = location
            anchorSinceMs = location.elapsedRealtimeNanos / 1_000_000L
            anchorSinceWallMs = location.time
            anchorLastFixWallMs = location.time
            postTimer(stillCheck, ACTION_STILL_CHECK,
                (STILL_ENTER_MS - (SystemClock.elapsedRealtime() - anchorSinceMs)).coerceAtLeast(0L))
            return
        }
        anchorLastFixWallMs = location.time
        if (location.elapsedRealtimeNanos / 1_000_000L - anchorSinceMs >= STILL_ENTER_MS) enterStill(confirmed = true)
    }

    private fun accOf(l: Location): Float = if (l.hasAccuracy()) l.accuracy else 0f

    /** 정지 판정 반경 — 실내처럼 위치 오차가 크면 그만큼 넓혀 흔들림을 이동으로 보지 않는다. */
    private fun stillRadius(anchor: Location, location: Location): Float =
        maxOf(STILL_RADIUS_M, noiseMeters(anchor, location))

    /** confirmed=false: 위치 없이 시간만으로 판정 — 체류 기록은 시작하되 이동 요청을 최대
     *  STILL_CONFIRM_MS 동안 유지한다(그 사이 제자리 위치가 오면 바로 저전력). */
    @SuppressLint("MissingPermission")
    private fun enterStill(confirmed: Boolean) {
        if (isStill) return
        isStill = true
        filter.flush() // 머무는 곳의 마지막 점을 확정
        cancelTimer(stillCheck, ACTION_STILL_CHECK)
        // 체류 시작 = 기준점에 도착한 시각(정지 판정까지 기다린 3분 포함).
        stillStartWallMs = if (anchorSinceWallMs > 0L) anchorSinceWallMs else System.currentTimeMillis()
        // 직전 체류가 방금 끝났고 가까우면 이어서 하나의 체류로.
        val p = pendingStay
        val a = anchorLocation
        // 거리 기준에 두 위치 중 큰 오차를 더한다 — 체류 직후 거친 위치가 기준점이 되어 옆에 따로 생기지 않게.
        // 보류 중인 체류는 그 뒤로 멀리 이동한 점이 저장되면 바로 기록되므로(commit),
        // 아직 남아 있다면 그 사이 자리를 벗어나지 않은 것 — 간격이 길어도 합친다(STAY_HOLD_MS 이내).
        if (p != null && a != null &&
            p.loc.distanceTo(a) <= STAY_MERGE_DIST_M + maxOf(accOf(p.loc), accOf(a))
        ) {
            mainHandler.removeCallbacks(flushPendingStayRunnable)
            pendingStay = null
            stillStartWallMs = p.startMs
            stayLocation = p.loc
        } else flushPendingStay()
        // 탈것(저속이동 이상)으로 오다 멈춘 경우만 확인 대기(지하철 환승). 걷다가 실내에서 멈추면
        // 위치가 안 와서 매번 시간 판정이 되므로, 대기하면 깰 때마다 GPS가 10분 더 켜져 배터리 소모.
        val wasRiding = filter.speedTier >= 1
        // 정지 진입 — 속도 구간·방위를 리셋(복귀 첫 구간을 새로 평가).
        filter.resetMotion()
        if (confirmed) requestStillLowPower()
        else {
            // 위치 없이 시간만으로 판정 — 지하(지하철)로 들어간 것일 수 있어 바로 3분 간격으로 늘리지 않는다.
            // 탈것으로 오던 중이면 이동 요청을 그대로, 걷다가 멈췄으면 GPS 없는 네트워크 위치만 짧은 간격으로
            // 확인한다(실내면 곧 제자리 위치가 와서 저전력으로 바뀌고, 지하철이면 역마다 위치를 받는다).
            if (!wasRiding) { stillProbing = true; requestStillProbe() }
            stillUnconfirmed = true
            postTimer(switchToLowPower, ACTION_LOW_POWER, STILL_CONFIRM_MS)
        }
        // 움직임 감지 센서로 즉시 복귀(일회성 트리거)
        significantMotion?.let { sensorManager?.requestTriggerSensor(motionListener, it) }
    }

    /** 정지 확인용: GPS 없이 네트워크 위치를 짧은 간격으로(STILL_PROBE_INTERVAL_MS). */
    @SuppressLint("MissingPermission")
    private fun requestStillProbe() {
        val request = LocationRequest.Builder(Priority.PRIORITY_BALANCED_POWER_ACCURACY, STILL_PROBE_INTERVAL_MS)
            .setWaitForAccurateLocation(false)
            .build()
        try {
            fusedClient?.requestLocationUpdates(request, locationCallback, Looper.getMainLooper())
        } catch (_: SecurityException) {}
    }

    /** 저전력·장주기 요청으로 교체. */
    @SuppressLint("MissingPermission")
    private fun requestStillLowPower() {
        stillUnconfirmed = false
        stillProbing = false
        cancelTimer(switchToLowPower, ACTION_LOW_POWER)
        val request = LocationRequest.Builder(Priority.PRIORITY_BALANCED_POWER_ACCURACY, STILL_INTERVAL_MS)
            .setMinUpdateDistanceMeters(STILL_RADIUS_M)
            .setWaitForAccurateLocation(false)
            .build()
        try {
            fusedClient?.requestLocationUpdates(request, locationCallback, Looper.getMainLooper())
        } catch (_: SecurityException) {}
    }

    @SuppressLint("MissingPermission")
    private fun exitStill() {
        if (!isStill) return
        finalizeStay()
        isStill = false
        stillUnconfirmed = false
        stillProbing = false
        cancelTimer(switchToLowPower, ACTION_LOW_POWER)
        significantMotion?.let { sensorManager?.cancelTriggerSensor(motionListener, it) }
        anchorLocation = null
        try {
            fusedClient?.requestLocationUpdates(movingRequest(), locationCallback, Looper.getMainLooper())
        } catch (_: SecurityException) {}
    }

    // 체류(정지) 구간을 종료 시점에 기록한다: 기준점 좌표 + 시작~종료 시각.
    // 바로 기록하지 않고 보류 — 합칠 수 있는 시간(간격 + 정지 판정 3분)이 지나면 기록.
    private fun finalizeStay() {
        val anchor = anchorLocation ?: return
        if (stillStartWallMs <= 0L) return
        flushPendingStay()
        pendingStay = PendingStay(stayLocation ?: anchor, stillStartWallMs, System.currentTimeMillis(),
            maxOf(anchorLastFixWallMs, stillStartWallMs))
        stayLocation = null
        stillStartWallMs = 0L
        mainHandler.postDelayed(flushPendingStayRunnable, STAY_HOLD_MS)
    }

    /**
     * 체류 직후 첫 위치로 '위치가 끊긴 채 이동한 것'인지 확인한다(지하철·지하 통로).
     * 체류 시작부터 이 위치까지의 평균 속도가 걷기보다 빠르면, 마지막으로 그 자리에서 위치가
     * 잡힌 시각까지만 체류로 인정하고, 그게 정지 판정 시간(3분)보다 짧으면 체류를 버린다.
     */
    private fun checkPendingStay(l: Location) {
        val p = pendingStay ?: return
        if (p.checked) return
        p.checked = true
        val sec = (l.time - p.startMs) / 1000f
        if (sec <= 0f || p.loc.distanceTo(l) / sec < TrackPointFilter.SPEED_FISHING_MAX_MPS) return
        if (p.lastFixMs - p.startMs < STILL_ENTER_MS) {
            mainHandler.removeCallbacks(flushPendingStayRunnable)
            pendingStay = null
            diag(l, "drop_stay_moving")
        } else {
            pendingStay = PendingStay(p.loc, p.startMs, p.lastFixMs, p.lastFixMs).also { it.checked = true }
            diag(l, "trim_stay_moving")
        }
    }

    private fun flushPendingStay() {
        mainHandler.removeCallbacks(flushPendingStayRunnable)
        val p = pendingStay ?: return
        pendingStay = null
        saveStay(p.loc.latitude, p.loc.longitude, p.startMs, p.endMs)
    }

    private var requestedTier = -1 // 지금 요청 중인 이동 요청의 속도 구간

    private fun movingRequest(): LocationRequest {
        requestedTier = filter.speedTier
        val interval = TIER_INTERVAL_MS.getOrElse(filter.speedTier) { UPDATE_INTERVAL_MS }
        return LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, interval)
            .setMinUpdateIntervalMillis(FASTEST_INTERVAL_MS)
            .setMinUpdateDistanceMeters(filter.minDistanceMeters)
            .setMaxUpdateDelayMillis(MAX_BATCH_DELAY_MS)
            .setWaitForAccurateLocation(false)
            .build()
    }

    /** 현재 속도 구간에 맞는 이동 요청으로 (다시) 등록. 같은 콜백이면 기존 요청을 대체한다. */
    @SuppressLint("MissingPermission")
    private fun requestMoving() {
        try {
            fusedClient?.requestLocationUpdates(movingRequest(), locationCallback, Looper.getMainLooper())
        } catch (_: SecurityException) {}
    }

    // 날짜가 바뀌어도 기록은 계속한다(사용자가 직접 끌 때만 종료). 지난 날의 조과 요약만 넣고
    // 기준 날짜를 오늘로 넘긴다 — 경로 점은 시각별로 그날 파일에 나뉘어 저장된다.
    private val dateChangedReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val prev = trackDate
            val now = CatchSummary.today()
            if (prev == now) return
            trackDate = now
            val ctx = applicationContext
            Thread { try { CatchSummary.write(ctx, prev) } catch (_: Exception) {} }.start()
        }
    }

    // 종료 대기 중(모아 둔 위치 받는 중). 그 사이 다시 시작하면 false로 돌려 종료를 취소한다.
    private var stopping = false
    private val stopNow = Runnable { if (stopping) stopSelf() }

    /** 모아 둔(일괄 전달 대기) 위치를 먼저 받아 처리한 뒤 종료. 응답이 없으면 3초 뒤 그냥 종료. */
    private fun flushThenStop() {
        if (stopping) return
        stopping = true
        mainHandler.postDelayed(stopNow, 3_000L)
        val task = try { fusedClient?.flushLocations() } catch (_: Exception) { null }
        if (task == null) {
            mainHandler.removeCallbacks(stopNow)
            stopSelf()
            return
        }
        task.addOnCompleteListener {
            mainHandler.post {
                mainHandler.removeCallbacks(stopNow)
                if (stopping) stopSelf()
            }
        }
    }

    // 기록 기준 날짜 — 종료(또는 날짜가 바뀔 때) 그날 메모에 조과 요약을 넣기 위해 보관.
    private var trackDate = CatchSummary.today()

    override fun onCreate() {
        super.onCreate()
        instance = this
        sensorManager = getSystemService(SENSOR_SERVICE) as? SensorManager
        significantMotion = sensorManager?.getDefaultSensor(Sensor.TYPE_SIGNIFICANT_MOTION)
        createNotificationChannel()
        try {
            val notif = buildNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            } else {
                startForeground(NOTIFICATION_ID, notif)
            }
        } catch (e: SecurityException) {
            stopSelf()
            return
        }
        getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit().putBoolean(PREFS_ACTIVE_KEY, true).apply()
        // 업데이트 후 '기록이 멈췄습니다' 알림이 남아 있으면 지운다(기록 재개됨).
        (getSystemService(NOTIFICATION_SERVICE) as NotificationManager)
            .cancel(TrackingResumeReceiver.NOTIFICATION_ID)
        pruneDiag()

        val filter = IntentFilter(Intent.ACTION_DATE_CHANGED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(dateChangedReceiver, filter, RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(dateChangedReceiver, filter)
        }
        val timerFilter = IntentFilter().apply { addAction(ACTION_STILL_CHECK); addAction(ACTION_LOW_POWER) }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(timerReceiver, timerFilter, RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(timerReceiver, timerFilter)
        }
    }

    @SuppressLint("MissingPermission")
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            flushThenStop()
            return START_NOT_STICKY
        }
        // 종료 대기 중에 다시 시작되면 종료를 취소한다.
        if (stopping) {
            stopping = false
            mainHandler.removeCallbacks(stopNow)
        }
        // 시스템이 서비스를 다시 살리면(START_STICKY) intent가 비어 온다 — 기본값이 아니라
        // 마지막으로 받은 사용자 설정 간격을 쓴다(밤사이 간격이 100m로 바뀌어 경로가 성겨지던 문제).
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val intervalMeters = if (intent?.hasExtra(EXTRA_INTERVAL) == true) {
            intent.getIntExtra(EXTRA_INTERVAL, 20).also { prefs.edit().putInt(PREFS_INTERVAL_KEY, it).apply() }
        } else prefs.getInt(PREFS_INTERVAL_KEY, 20)
        filter.minDistanceMeters = intervalMeters.toFloat()

        // 이미 기록 중이면(앱을 새로 열 때 다시 시작 명령이 옴) 체류·이동 상태를 유지하고 설정만 반영한다.
        // 초기화하면 진행 중인 체류가 기록되지 않고 사라진다.
        if (fusedClient != null) {
            if (!isStill) requestMoving()
            return START_STICKY
        }

        // FusedLocationProvider: GPS+WiFi+기지국을 융합.
        // setWaitForAccurateLocation(false) → GPS 신호를 기다리지 않고 네트워크 위치도 즉시 수신
        // (지하철 등 GPS 음영에서도 WiFi/기지국 기반 위치 기록 가능)
        fusedClient = LocationServices.getFusedLocationProviderClient(this)
        isStill = false
        stillUnconfirmed = false
        stillProbing = false
        cancelTimer(switchToLowPower, ACTION_LOW_POWER)
        anchorLocation = null
        try {
            fusedClient?.requestLocationUpdates(movingRequest(), locationCallback, Looper.getMainLooper())
        } catch (_: SecurityException) {
            stopSelf()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        cancelTimer(stillCheck, ACTION_STILL_CHECK)
        cancelTimer(switchToLowPower, ACTION_LOW_POWER)
        if (isStill) { try { finalizeStay() } catch (_: Exception) {} }
        try { flushPendingStay() } catch (_: Exception) {}
        try { filter.flush() } catch (_: Exception) {}
        try { fusedClient?.removeLocationUpdates(locationCallback) } catch (_: Exception) {}
        try { significantMotion?.let { sensorManager?.cancelTriggerSensor(motionListener, it) } } catch (_: Exception) {}
        try { unregisterReceiver(dateChangedReceiver) } catch (_: Exception) {}
        try { unregisterReceiver(timerReceiver) } catch (_: Exception) {}
        getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit().putBoolean(PREFS_ACTIVE_KEY, false).apply()
        // 경로 기록 종료 = 낚시 종료로 보고 그날 메모에 조과 요약 기록(조과 0이면 생략).
        val ctx = applicationContext
        val date = trackDate
        Thread { try { CatchSummary.write(ctx, date) } catch (_: Exception) {} }.start()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?) = null

    private val timeFmt = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.getDefault())

    // ── 경로 진단 기록(디버그 빌드에서 경로 저장 중에만) ──────────────────
    // 받은 위치마다 한 줄: 시각,위도,경도,오차,속도,속도구간,거친위치,판정,임계,흔들림,이동거리.
    // 파일: <외부 앱 폴더>/track_diag/track_diag_yyyyMMdd.csv (7일 지난 파일은 시작 시 삭제).
    private val diagEnabled by lazy { (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0 }
    private val diagDir by lazy { getExternalFilesDir("track_diag") }
    private val diagDayFmt = SimpleDateFormat("yyyyMMdd", Locale.US)

    private fun diag(l: Location, decision: String, threshold: Float = 0f, noise: Float = 0f, moved: Float = -1f) =
        diagFix(l.toFix(), decision, threshold, noise, moved)

    private fun diagFix(f: Fix, decision: String, threshold: Float = 0f, noise: Float = 0f, moved: Float = -1f) {
        if (!diagEnabled) return
        try {
            val dir = diagDir ?: return
            val file = java.io.File(dir, "track_diag_${diagDayFmt.format(java.util.Date())}.csv")
            val header = !file.exists()
            file.appendText(buildString {
                if (header) append("time,lat,lng,acc,speed,tier,coarse,decision,threshold,noise,moved\n")
                append(timeFmt.format(java.util.Date(f.timeMs))).append(',')
                append(f.lat).append(',').append(f.lng).append(',')
                append(if (f.acc > 0f) f.acc.toInt() else -1).append(',')
                append(f.speed?.let { "%.1f".format(Locale.US, it) } ?: "").append(',')
                append(filter.speedTier).append(',').append(f.coarse).append(',').append(decision).append(',')
                append(threshold.toInt()).append(',').append(noise.toInt()).append(',')
                append(if (moved == Float.MAX_VALUE || moved < 0f) "" else moved.toInt().toString())
                append('\n')
            })
        } catch (_: Exception) {}
    }

    private fun pruneDiag() {
        if (!diagEnabled) return
        try {
            val cutoff = System.currentTimeMillis() - DIAG_KEEP_DAYS * 24 * 60 * 60 * 1000L
            diagDir?.listFiles()?.forEach { if (it.lastModified() < cutoff) it.delete() }
        } catch (_: Exception) {}
    }

    private fun savePoint(lat: Double, lng: Double, timeMs: Long) {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        synchronized(pendingLock) {
            val arr = try {
                JSONArray(prefs.getString(PREFS_PENDING_KEY, "[]"))
            } catch (_: Exception) {
                JSONArray()
            }
            arr.put("$lat,$lng,${timeFmt.format(java.util.Date(timeMs))}")
            prefs.edit().putString(PREFS_PENDING_KEY, arr.toString()).commit()
        }
    }

    private fun saveStay(lat: Double, lng: Double, startMs: Long, endMs: Long) {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        synchronized(pendingLock) {
            val arr = try {
                JSONArray(prefs.getString(PREFS_STAY_KEY, "[]"))
            } catch (_: Exception) {
                JSONArray()
            }
            arr.put("$lat,$lng,${timeFmt.format(java.util.Date(startMs))},${timeFmt.format(java.util.Date(endMs))}")
            prefs.edit().putString(PREFS_STAY_KEY, arr.toString()).commit()
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID, "위치 트래킹", NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "이동 경로 기록 중"
                setShowBadge(false)
            }
            (getSystemService(NOTIFICATION_SERVICE) as NotificationManager)
                .createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val stopPi = PendingIntent.getService(
            this, 1,
            Intent(this, LocationTrackingService::class.java).apply { action = ACTION_STOP },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("이동 경로 기록 중")
            .setContentText("위치 정보를 기록하고 있습니다")
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setOngoing(true).setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(android.R.drawable.ic_delete, "중지", stopPi)
            .build()
    }
}
