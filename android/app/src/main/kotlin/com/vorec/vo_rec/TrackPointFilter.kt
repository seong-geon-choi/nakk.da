package com.sgchoisg.nakkda

import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 이동경로 위치 한 개(안드로이드 의존 없음 — 단위 테스트·진단 기록 재생용).
 * [src]는 호출 측이 원본(android Location)을 붙여 두는 자리 — 이 클래스는 쓰지 않는다.
 */
class Fix(
    val lat: Double,
    val lng: Double,
    /** 오차(m). 모르면 0. */
    val acc: Float,
    /** GPS 속도(m/s). 없으면 null — 지하철·와이파이 위치는 속도가 없다. */
    val speed: Float?,
    /** 위치 시각(벽시계 ms) — 저장·시간 비교용. */
    val timeMs: Long,
    val src: Any? = null,
) {
    /** GPS 없이 와이파이·기지국으로 잡힌 거친 위치(지하철 역·실내). */
    val coarse: Boolean get() = acc > TrackPointFilter.COARSE_ACCURACY_M
}

/**
 * 받은 위치 중 무엇을 경로로 저장할지 정한다.
 *
 * 처리 순서(위치 한 개마다):
 *  1. [admit] 받자마자 버릴 위치 — 너무 부정확(1km+), 또는 GPS가 막 잡히는 중에 섞여 온 거친 위치.
 *  2. [process] 저장 후보 판단 — 직전 저장점에서 '저장 간격'(속도 구간별)과 '흔들림'(오차) 이상 움직였거나
 *     이동 중 크게 꺾였을 때만 후보.
 *  3. 후보는 바로 저장하지 않고 **보류**한다. 다음 후보가 오면 보류 점들이 튄 점인지 판정해 버리거나 확정한다.
 *
 * 튄 점 판정의 원칙: **거친 새 위치(오차 60m+)는 정확한 점을 버릴 수 없다.** 거친 위치는 시각·위치가
 * 몰려 오거나 치우쳐서, 이를 근거로 정확한 점을 버리면 맞는 점을 잃는다(지하철 역 누락 등).
 * 거친 점끼리는 서로 판정할 수 있다. 판정 규칙(c=새 후보):
 *  ① 되돌아옴: c가 앞선 점 a(확정점 또는 보류 점) 근처로 돌아왔으면(a→c가 그 사이 점까지 거리의 절반
 *     미만, 2분 안) 그 사이 보류 점들은 튄 점. 한 점이 튐(A→B→A), 여러 점 연속 튐, 두 위치 지그재그 모두.
 *  ② 이후 c가 정확한 위치면 마지막 보류 점 h 하나만 본다(앞선 보류 점은 확정, p=직전 확정점):
 *    · 대체: h가 거친 위치이고 c가 h의 오차 범위 안이면 h는 c를 부정확하게 가리킨 것.
 *    · 점프: h→c 속도가 불가능하거나(70m/s+), h를 건너뛴 p→c보다 훨씬 빠르면 h가 튄 점.
 *    · 꺾임: h에서 본 p와 c의 방향이 거의 같으면(c가 p 쪽으로 되돌아옴) h는 넘어간 튄 점.
 * 보류 점은 보통 1개. 거친 위치가 연달아 오면(지하철) 최대 [RUN_MAX]개까지 묶어 두었다가 판정한다.
 */
class TrackPointFilter(private val out: Output) {

    interface Output {
        /** 경로 점으로 확정 저장. */
        fun commit(f: Fix)
        /** 진단 기록(디버그 빌드). */
        fun diag(f: Fix, decision: String, threshold: Float = 0f, noise: Float = 0f, moved: Float = -1f)
        /** 튄 점 [dropped]를 버리고 [by]로 대신했다 — 정지 기준점이었으면 옮기라는 알림. */
        fun replaced(dropped: Fix, by: Fix) {}
    }

    companion object {
        const val COARSE_ACCURACY_M = 60f
        /** 이보다 부정확한 위치는 받자마자 버린다. */
        const val MAX_ACCURACY_M = 1000f
        /** 흔들림 = 두 오차 합 × 이 배수(정확한 위치끼리). */
        const val NOISE_FACTOR = 1.5f
        /** 흔들림·정지 반경 상한 — 오차 300~400m 위치 때문에 역 하나(700m+) 이동이 버려지지 않게. */
        const val NOISE_CAP_M = 200f

        // 속도 구간(0 조업·정지 / 1 저속이동 / 2 순항 / 3 고속)과 구간별 저장 간격.
        const val SPEED_FISHING_MAX_MPS = 2.0f
        const val SPEED_SLOW_MAX_MPS = 5.6f
        const val SPEED_FAST_MIN_MPS = 11.0f
        private val SPEED_BOUNDS = floatArrayOf(SPEED_FISHING_MAX_MPS, SPEED_SLOW_MAX_MPS, SPEED_FAST_MIN_MPS)
        private const val THRESHOLD_SLOW_M = 50f
        private const val THRESHOLD_CRUISE_M = 150f
        private const val THRESHOLD_FAST_M = 500f
        private const val SPEED_HYSTERESIS_MPS = 1.0f
        private const val SPEED_EMA_ALPHA = 0.4f

        // 꺾임(코너) 보존: 이동 중 진행 방향이 크게 바뀌면 거리 미달이어도 저장.
        private const val CORNER_ANGLE_DEG = 30f
        private const val CORNER_MIN_MOVE_M = 20f
        private const val BEARING_MIN_MOVE_M = 8f

        // GPS(속도값 있는 정확한 위치)를 최근 받았으면 섞여 오는 거친 위치는 버린다(주행 중 지그재그).
        private const val GNSS_GOOD_ACCURACY_M = 25f
        private const val GNSS_RECENT_MS = 60_000L

        // 튄 점 판정
        private const val BOUNCE_WINDOW_MS = 2 * 60 * 1000L // 보류 점~새 점이 이 시간 안일 때만
        private const val BOUNCE_RATIO = 0.5f
        const val RUN_MAX = 3 // 연달아 오는 거친 보류 점 최대 개수
        private const val MAX_PLAUSIBLE_SPEED_MPS = 70f // 약 250km/h
        private const val JUMP_MIN_SPEED_MPS = 30f // 약 108km/h
        private const val JUMP_SPEED_RATIO = 5f
        private const val SPIKE_MIN_LEG_M = 30f
        private const val SPIKE_ANGLE_DEG = 30f
        private const val COARSE_JUDGE_FACTOR = 3f // 거친 새 위치가 판정할 수 있는 튐 = 그 오차의 3배 초과

        /** 두 오차(m)를 감안한 흔들림 거리 — 정확한 위치끼리. 정지 반경에도 쓴다. */
        fun noise(accA: Float, accB: Float): Float =
            minOf(NOISE_FACTOR * (accA + accB), NOISE_CAP_M)

        /** 두 위치 사이 거리(m, 구면 근사 — 수 km 이내 오차는 무시할 수준). */
        fun distance(a: Fix, b: Fix): Float {
            val r = 6_371_008.8
            val la1 = Math.toRadians(a.lat)
            val la2 = Math.toRadians(b.lat)
            val dLa = la2 - la1
            val dLo = Math.toRadians(b.lng - a.lng)
            val h = sin(dLa / 2) * sin(dLa / 2) + cos(la1) * cos(la2) * sin(dLo / 2) * sin(dLo / 2)
            return (2 * r * asin(sqrt(h.coerceIn(0.0, 1.0)))).toFloat()
        }

        /** a에서 b로의 방위(도, −180~180). */
        fun bearing(a: Fix, b: Fix): Float {
            val la1 = Math.toRadians(a.lat)
            val la2 = Math.toRadians(b.lat)
            val dLo = Math.toRadians(b.lng - a.lng)
            val y = sin(dLo) * cos(la2)
            val x = cos(la1) * sin(la2) - sin(la1) * cos(la2) * cos(dLo)
            return Math.toDegrees(atan2(y, x)).toFloat()
        }

        /** 두 방위의 최소 사잇각(0~180). */
        fun bearingDiff(a: Float, b: Float): Float {
            val d = Math.abs(a - b) % 360f
            return if (d > 180f) 360f - d else d
        }
    }

    /** 정지·조업 중 저장 간격(사용자 설정). */
    var minDistanceMeters = 20f

    /** 현재 속도 구간: 0 조업·정지, 1 저속이동, 2 순항, 3 고속. */
    var speedTier = 0
        private set

    private var smoothedSpeed = 0f
    private var lastFix: Fix? = null        // 직전에 받은 위치(속도·방위 계산용)
    private var lastSaved: Fix? = null      // 마지막 후보(보류 중 포함) — 다음 저장 간격의 기준
    private var committed: Fix? = null      // 마지막 확정 점
    private val pending = ArrayList<Fix>()  // 보류 점(오래된 것부터)
    private var travelBearing: Float? = null
    private var savedBearing: Float? = null
    private var lastGnssMs = 0L

    /** 보류 중인 최신 점 — 지도에 경로 끝을 바로 그리기 위한 표시 전용. */
    val latestPending: Fix? get() = pending.lastOrNull()

    /** 1단계: 받자마자 버릴 위치면 false(진단 기록 남김). */
    fun admit(f: Fix): Boolean {
        if (f.acc > MAX_ACCURACY_M) {
            out.diag(f, "drop_accuracy")
            return false
        }
        if (f.speed != null && f.acc > 0f && f.acc <= GNSS_GOOD_ACCURACY_M) lastGnssMs = f.timeMs
        if (f.coarse && lastGnssMs > 0L && f.timeMs - lastGnssMs <= GNSS_RECENT_MS) {
            out.diag(f, "skip_coarse_gps")
            return false
        }
        return true
    }

    /** 2·3단계: 저장 후보인지 보고, 후보면 보류 점 판정 후 보류. */
    fun process(f: Fix) {
        // 속도 구간은 직전 위치로 계산하므로 lastFix 갱신 전에. 거친 위치는 사용자 간격으로 저장.
        val threshold = if (f.coarse) minDistanceMeters.also { updateSpeed(f) } else updateSpeed(f)
        val lf = lastFix
        if (lf != null && distance(lf, f) >= BEARING_MIN_MOVE_M) travelBearing = bearing(lf, f)
        lastFix = f

        val last = lastSaved
        val moved = if (last != null) distance(last, f) else Float.MAX_VALUE
        val noise = moveNoise(last, f)
        val distanceHit = moved >= threshold && moved >= noise
        val tb = travelBearing
        val sb = savedBearing
        val cornerHit = !distanceHit && speedTier >= 1 &&
            moved >= maxOf(CORNER_MIN_MOVE_M, noise) &&
            tb != null && sb != null && bearingDiff(tb, sb) >= CORNER_ANGLE_DEG
        out.diag(f, when {
            distanceHit -> "save"
            cornerHit -> "save_corner"
            moved < threshold -> "skip_distance"
            else -> "skip_noise"
        }, threshold, noise, moved)
        if (distanceHit || cornerHit) accept(f, threshold)
    }

    /** 보류 점을 모두 확정(정지 진입·기록 종료 — 마지막 위치를 잃지 않게). */
    fun flush() {
        for (p in pending) commitPoint(p)
        pending.clear()
    }

    /** 정지 진입 시 속도·방위 상태 초기화(복귀 첫 구간을 새로 평가). */
    fun resetMotion() {
        smoothedSpeed = 0f
        speedTier = 0
        travelBearing = null
        savedBearing = null
    }

    // ── 내부 ─────────────────────────────────────────────

    /**
     * 직전 후보 대비 '흔들림' 거리 — 이보다 덜 움직였으면 저장하지 않는다.
     *  - 새 위치가 거칠면: 두 오차의 합(1배). 두 거친 위치가 반대로 치우치면 이만큼 떨어져 보인다.
     *  - 직전 후보만 거칠면: 새(정확한) 위치 오차만 — 튄 거친 점 다음 제자리로 돌아온 정확한 점이
     *    버려지지 않아야 튄 점 판정이 동작한다.
     *  - 둘 다 정확하면: 오차 합 × 1.5.
     */
    private fun moveNoise(last: Fix?, f: Fix): Float = when {
        // 거친 위치는 적어도 자기 오차만큼은 움직여야 이동으로 본다(오차 400~600m 위치가 200m 상한에 걸려 튀는 것 방지).
        f.coarse -> maxOf(f.acc, minOf((last?.acc ?: 0f) + f.acc, NOISE_CAP_M))
        last != null && last.coarse -> noise(0f, f.acc)
        else -> noise(last?.acc ?: 0f, f.acc)
    }

    /** 속도 구간 갱신 후 그 구간의 저장 간격(m). 거친 위치는 속도를 부풀리므로 속도를 갱신하지 않는다. */
    private fun updateSpeed(f: Fix): Float {
        val lf = lastFix
        val raw = when {
            f.coarse -> smoothedSpeed
            f.speed != null -> f.speed
            lf != null && !lf.coarse -> {
                val dt = (f.timeMs - lf.timeMs) / 1000f
                if (dt > 0.5f) distance(lf, f) / dt else smoothedSpeed
            }
            else -> 0f
        }.coerceAtLeast(0f)
        smoothedSpeed = SPEED_EMA_ALPHA * raw + (1f - SPEED_EMA_ALPHA) * smoothedSpeed
        val v = smoothedSpeed
        while (speedTier < SPEED_BOUNDS.size && v >= SPEED_BOUNDS[speedTier] + SPEED_HYSTERESIS_MPS) speedTier++
        while (speedTier > 0 && v < SPEED_BOUNDS[speedTier - 1] - SPEED_HYSTERESIS_MPS) speedTier--
        return when (speedTier) {
            0 -> minDistanceMeters
            1 -> THRESHOLD_SLOW_M
            2 -> THRESHOLD_CRUISE_M
            else -> THRESHOLD_FAST_M
        }
    }

    /** 저장 후보 c: 보류 점들을 판정(버리거나 확정)한 뒤 c를 보류한다. */
    private fun accept(c: Fix, threshold: Float) {
        // ① 되돌아옴: c가 앞선 점(확정점 또는 보류 점)으로 돌아왔으면 그 사이 보류 점은 튄 점.
        val back = dropExcursion(c)
        if (back != null) {
            // 돌아온 곳 기준으로 다시 본다 — 제자리면 c도 저장하지 않는다.
            lastSaved = back
            val moved = distance(back, c)
            if (moved < threshold || moved < moveNoise(back, c)) return
        }
        // ② 거친 위치가 이어지는 중이면 판정을 미루고 묶는다(지하철 역 연속 — 뒤에 올 위치로 판정).
        val h = pending.lastOrNull()
        if (h != null && h.coarse && c.coarse && pending.size < RUN_MAX &&
            c.timeMs - pending.first().timeMs <= BOUNCE_WINDOW_MS
        ) {
            hold(c)
            return
        }
        // ③ 정확한 c면 마지막 보류 점 하나를 대체·점프·꺾임으로 판정, 그 앞은 확정.
        //    거친 c라도 튄 거리가 c의 오차보다 훨씬 크면(km 단위로 튐) 판정에 쓴다.
        if ((!c.coarse || outweighs(c)) && judgeLast(c)) {
            val p = committed
            lastSaved = p
            if (p != null) {
                val moved = distance(p, c)
                if (moved < threshold || moved < moveNoise(p, c)) return
            }
        } else flush()
        hold(c)
    }

    /**
     * 되돌아옴: 최근 점부터 거슬러 올라가며, c가 그 점 a 근처로 돌아왔고 a와 c 사이 보류 점들이
     * 멀리 나갔다 온 것이면(2분 안) 그 사이 점들을 버린다. 버렸으면 a를, 아니면 null.
     * 거친 c는 정확한 점을 버리지 못한다(거친 점끼리만 — 역에서 두 와이파이 위치가 번갈아 오는 지그재그).
     */
    private fun dropExcursion(c: Fix): Fix? {
        val chain = ArrayList<Fix>(pending.size + 1)
        committed?.let { chain.add(it) }
        val base = chain.size // pending[i] == chain[base + i]
        chain.addAll(pending)
        for (k in chain.size - 2 downTo 0) {
            val between = chain.subList(k + 1, chain.size)
            if (c.coarse && between.any { !it.coarse }) break
            if (!returnsTo(chain[k], between, c)) continue
            val firstDropped = k + 1 - base
            val dropped = pending.subList(firstDropped, pending.size)
            for (d in dropped) {
                out.diag(d, "drop_bounce")
                out.replaced(d, c)
            }
            dropped.clear()
            return chain[k]
        }
        return null
    }

    /**
     * 정확한 c로 마지막 보류 점 h를 판정(그 앞 보류 점은 확정). 튄 점이면 버리고 true.
     */
    private fun judgeLast(c: Fix): Boolean {
        if (pending.isEmpty()) return false
        while (pending.size > 1) commitPoint(pending.removeAt(0))
        val p = committed ?: return false
        val h = pending[0]
        val reason = when {
            isSuperseded(h, c) -> "drop_coarse"
            isJump(p, h, c) -> "drop_bounce"
            isSpike(p, h, c) -> "drop_bounce"
            else -> return false
        }
        out.diag(h, reason)
        out.replaced(h, c)
        pending.clear()
        return true
    }

    private fun hold(c: Fix) {
        pending.add(c)
        lastSaved = c
        savedBearing = travelBearing ?: savedBearing
    }

    private fun commitPoint(f: Fix) {
        out.commit(f)
        committed = f
    }

    /**
     * 거친 c가 마지막 보류 점 h를 판정해도 되는가: h가 앞 점 p와 c 모두에서 c 오차의 [COARSE_JUDGE_FACTOR]배
     * 넘게 떨어져 있으면, c의 부정확함으로는 설명되지 않는 튐이다. 지하철 안에서 와이파이 위치가 몇 km 뒤
     * 역을 '정확한 위치(오차 20m)'로 가리킨 경우(12-07 출근길: 오차 300m 위치 사이에 2.7km 뒤로 튐).
     * 역 근처 수백 m 어긋남은 이 조건에 걸리지 않아 '거친 위치는 정확한 점을 버리지 않는다' 원칙이 유지된다.
     */
    private fun outweighs(c: Fix): Boolean {
        val h = pending.lastOrNull() ?: return false
        val p = (if (pending.size > 1) pending[pending.size - 2] else committed) ?: return false
        return minOf(distance(p, h), distance(h, c)) > COARSE_JUDGE_FACTOR * c.acc
    }

    /** 되돌아옴: 보류 점들로 갔다가 c가 p 근처로 돌아왔다(2분 안). */
    private fun returnsTo(p: Fix, run: List<Fix>, c: Fix): Boolean {
        if (c.timeMs - run.first().timeMs > BOUNCE_WINDOW_MS) return false
        val away = run.minOf { minOf(distance(p, it), distance(it, c)) }
        return distance(p, c) < BOUNCE_RATIO * away
    }

    /** 대체: 거친 h를 곧이어 온 정확한 c가 h의 오차 범위 안에서 가리킨다(실내 진입 직후 치우친 와이파이). */
    private fun isSuperseded(h: Fix, c: Fix): Boolean =
        h.coarse && c.timeMs - h.timeMs <= BOUNCE_WINDOW_MS && distance(h, c) <= h.acc

    /** 점프: h→c가 불가능한 속도이거나, h를 건너뛴 p→c보다 훨씬 빠르다. */
    private fun isJump(p: Fix, h: Fix, c: Fix): Boolean {
        val dtH = (c.timeMs - h.timeMs) / 1000f
        val dtP = (c.timeMs - p.timeMs) / 1000f
        if (dtH <= 0f || dtP <= 0f) return false
        val vHC = distance(h, c) / dtH
        val vPC = distance(p, c) / dtP
        if (vPC > MAX_PLAUSIBLE_SPEED_MPS) return false
        return vHC > MAX_PLAUSIBLE_SPEED_MPS || (vHC > JUMP_MIN_SPEED_MPS && vHC > JUMP_SPEED_RATIO * vPC)
    }

    /** 꺾임: h에서 본 p와 c의 방향이 거의 같다 — c가 p 쪽으로 되돌아왔다(오래 머문 뒤 첫 GPS 튐). */
    private fun isSpike(p: Fix, h: Fix, c: Fix): Boolean {
        if (c.timeMs - h.timeMs > BOUNCE_WINDOW_MS) return false
        val ph = distance(p, h)
        val hc = distance(h, c)
        if (ph < SPIKE_MIN_LEG_M || hc < SPIKE_MIN_LEG_M || distance(p, c) >= ph) return false
        return bearingDiff(bearing(h, p), bearing(h, c)) <= SPIKE_ANGLE_DEG
    }
}
