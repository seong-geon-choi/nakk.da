package com.sgchoisg.nakkda

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 경로 점 판정 규칙별 시나리오. 좌표는 실제 사례(진단 기록)를 단순화한 것.
 * 위도 0.0001° ≈ 11m, 경도 0.0001° ≈ 9m(북위 37°).
 */
class TrackPointFilterTest {

    private class Rec : TrackPointFilter.Output {
        val committed = ArrayList<Fix>()
        val decisions = ArrayList<Pair<Long, String>>()
        override fun commit(f: Fix) { committed.add(f) }
        override fun diag(f: Fix, decision: String, threshold: Float, noise: Float, moved: Float) {
            decisions.add(f.timeMs to decision)
        }
    }

    private val t0 = 1_764_000_000_000L
    private fun fix(sec: Int, lat: Double, lng: Double, acc: Float, speed: Float? = null) =
        Fix(lat, lng, acc, speed, t0 + sec * 1000L)

    /** 받은 위치를 순서대로 넣고 마지막에 보류 점까지 확정. */
    private fun run(vararg fixes: Fix): Rec {
        val rec = Rec()
        val f = TrackPointFilter(rec)
        for (x in fixes) if (f.admit(x)) f.process(x)
        f.flush()
        return rec
    }

    private fun Rec.times() = committed.map { ((it.timeMs - t0) / 1000).toInt() }

    @Test
    fun `걷는 경로는 모두 저장`() {
        val r = run(
            fix(0, 37.55000, 127.15000, 5f, 1.2f),
            fix(20, 37.55025, 127.15000, 5f, 1.2f),
            fix(40, 37.55050, 127.15000, 5f, 1.2f),
            fix(60, 37.55075, 127.15000, 5f, 1.2f),
        )
        assertEquals(listOf(0, 20, 40, 60), r.times())
    }

    @Test
    fun `되돌아옴 - 한 점이 튀었다 돌아오면 버림`() {
        val r = run(
            fix(0, 37.55000, 127.15000, 5f, 0.5f),
            fix(20, 37.55030, 127.15000, 5f, 0.5f),
            fix(40, 37.55150, 127.15100, 8f),       // 150m 튐
            fix(50, 37.55033, 127.15002, 5f, 0.5f), // 제자리로
        )
        assertFalse(40 in r.times())
    }

    @Test
    fun `되돌아옴 - 거친 위치 두 개가 연달아 튀었다 정확한 위치가 돌아오면 둘 다 버림`() {
        // 12-01 19:13 종로: 정확한 위치 사이로 오차 300·500m 위치가 동쪽으로 480·730m 튐
        val r = run(
            fix(0, 37.57343, 127.01657, 14f),
            fix(62, 37.57364, 127.01732, 12f),
            fix(74, 37.57521, 127.02242, 300f),
            fix(93, 37.57596, 127.02510, 500f),
            fix(123, 37.57339, 127.01652, 20f),
        )
        assertFalse(74 in r.times())
        assertFalse(93 in r.times())
        assertTrue("정확한 점은 남는다", 62 in r.times())
    }

    @Test
    fun `지하철 - 거친 위치가 앞으로 이어지면 모두 저장`() {
        val r = run(
            fix(0, 37.50300, 127.12900, 20f),
            fix(600, 37.49681, 127.12446, 100f), // 경찰병원
            fix(611, 37.49236, 127.11789, 122f), // 가락시장(11초 뒤 몰려 옴)
            fix(700, 37.48640, 127.10530, 100f), // 수서
        )
        assertTrue("시각이 몰려 와도 경찰병원역은 남는다", 600 in r.times())
        assertTrue(611 in r.times())
        assertTrue(700 in r.times())
    }

    @Test
    fun `대체 - 거친 위치를 곧이어 온 정확한 위치가 오차 범위 안에서 가리키면 거친 점을 버림`() {
        val r = run(
            fix(0, 37.47800, 127.03600, 10f, 1.2f),
            fix(60, 37.47880, 127.03780, 100f),     // 실내 진입 직후 치우친 와이파이
            fix(70, 37.47865, 127.03800, 12f),      // 정확한 위치(거친 점에서 20m)
        )
        assertFalse(60 in r.times())
        assertTrue(70 in r.times())
    }

    @Test
    fun `꺾임 - 오래 머문 뒤 첫 GPS가 넘어갔다 되돌아오면 버림`() {
        // 12-01 07:41 집을 나서며 북쪽으로 120m 넘어간 첫 GPS
        val r = run(
            fix(0, 37.55755, 127.15398, 17f),
            fix(3000, 37.55850, 127.15473, 21f, 0f),
            fix(3009, 37.55809, 127.15432, 7f, 2.3f),
        )
        assertFalse(3000 in r.times())
        assertTrue(3009 in r.times())
    }

    @Test
    fun `거친 새 위치로는 정확한 점을 버리지 않음`() {
        val r = run(
            fix(0, 37.50000, 127.10000, 10f),
            fix(30, 37.50050, 127.10000, 10f),
            fix(40, 37.50005, 127.10000, 300f), // 거친 위치가 출발점 근처로
        )
        assertTrue(30 in r.times())
    }

    @Test
    fun `지하철 안에서 정확해 보이는 위치가 km 단위로 뒤로 튀면 거친 다음 위치로도 버림`() {
        // 지하철 이동 중 오차 300m 위치 사이에 '오차 20m' 위치가 2.7km 뒤 역으로 튐(좌표는 단순화)
        val r = run(
            fix(0, 37.50000, 127.10000, 15f),
            fix(100, 37.49450, 127.08800, 300f),   // 다음 역 근처(약 1.2km 진행)
            fix(171, 37.51400, 127.11200, 20f),    // 2.7km 뒤로 튐
            fix(270, 37.49350, 127.06600, 300f),   // 계속 진행(약 2km 더)
        )
        assertFalse(171 in r.times())
        assertTrue(270 in r.times())
    }

    @Test
    fun `거친 위치끼리의 지그재그는 흔들림으로 봄`() {
        // 12-01 18:50 옥수역: 오차 133·100m 위치가 141m 뒤로
        val r = run(
            fix(0, 37.54061, 127.01795, 23f),
            fix(105, 37.54393, 127.01831, 133f),
            fix(115, 37.54313, 127.01705, 100f),
            fix(195, 37.54789, 127.01601, 12f),
        )
        assertFalse(115 in r.times())
    }

    @Test
    fun `거친 위치 두 곳이 번갈아 오면 지그재그를 버림`() {
        // 12-02 08:30 수서역: 오차 100~300m 위치 두 곳이 250m 간격으로 번갈아 옴
        val r = run(
            fix(0, 37.48644, 127.10525, 300f),
            fix(25, 37.48763, 127.10278, 110f),
            fix(40, 37.48673, 127.10525, 300f),
            fix(55, 37.48759, 127.10265, 104f),
            fix(70, 37.48673, 127.10525, 300f),
            fix(100, 37.48723, 127.10152, 12f),
        )
        val zig = listOf(25, 40, 55, 70).count { it in r.times() }
        assertTrue("번갈아 온 점은 많아야 하나만 남는다(실제 $zig)", zig <= 1)
    }

    @Test
    fun `너무 부정확한 위치는 받자마자 버림`() {
        val rec = Rec()
        val f = TrackPointFilter(rec)
        assertFalse(f.admit(fix(0, 37.5, 127.0, 1500f)))
        assertEquals("drop_accuracy", rec.decisions.last().second)
    }

    @Test
    fun `GPS를 받는 중 섞인 거친 위치는 버림`() {
        val rec = Rec()
        val f = TrackPointFilter(rec)
        assertTrue(f.admit(fix(0, 37.5, 127.0, 8f, 10f)))
        assertFalse(f.admit(fix(20, 37.5, 127.0, 150f)))
        assertTrue("1분 지나면 받는다", f.admit(fix(90, 37.5, 127.0, 150f)))
    }

    @Test
    fun `오차가 큰 거친 위치는 자기 오차보다 덜 움직이면 저장하지 않음`() {
        // 12-14·12-16 출근길: 속도 없는 GPS 사이에 오차 400~600m 위치가 200~300m 옆으로 튐
        val r = run(
            fix(0, 37.55000, 127.15000, 15f),
            fix(30, 37.55250, 127.15000, 500f),  // 약 280m 옆, 오차 500m
            fix(60, 37.55030, 127.15050, 12f),
        )
        assertFalse(30 in r.times())
    }

    @Test
    fun `오차가 큰 거친 위치라도 오차보다 멀리 가면 저장(지하철 역 이동)`() {
        val r = run(
            fix(0, 37.55000, 127.15000, 300f),
            fix(120, 37.55700, 127.15000, 400f), // 약 780m 이동, 오차 400m
            fix(240, 37.56400, 127.15000, 300f),
        )
        assertTrue(120 in r.times())
    }
}
