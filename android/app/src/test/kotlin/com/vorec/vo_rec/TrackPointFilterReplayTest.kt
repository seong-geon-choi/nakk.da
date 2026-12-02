package com.sgchoisg.nakkda

import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.text.SimpleDateFormat
import java.util.Locale

/**
 * 진단 기록(track_diag_*.csv) 재생 — 받은 위치를 그대로 다시 넣어 저장될 점을 파일로 낸다.
 * 개인 위치가 담긴 기록이라 저장소에 두지 않는다: 환경변수 TRACK_DIAG_DIR(입력 폴더)·
 * TRACK_DIAG_OUT(출력 폴더)이 있을 때만 실행한다.
 */
class TrackPointFilterReplayTest {

    // 같은 위치를 다시 적은 줄(나중 판정의 재기록)·체류 중 반경 안 위치(서비스가 판정기에 넘기지 않음)는 뺀다.
    private val skip = setOf(
        "drop_bounce", "drop_bounce_run", "drop_coarse",
        "drop_stay_moving", "trim_stay_moving", "skip_still",
    )

    @Test
    fun replay() {
        val inDir = System.getenv("TRACK_DIAG_DIR")
        val outDir = System.getenv("TRACK_DIAG_OUT")
        assumeTrue(inDir != null && outDir != null)
        val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US)
        File(outDir!!).mkdirs()
        for (csv in File(inDir!!).listFiles { f -> f.name.endsWith(".csv") }!!.sorted()) {
            val saved = StringBuilder("time,lat,lng\n")
            val drops = StringBuilder("time,decision\n")
            val filter = TrackPointFilter(object : TrackPointFilter.Output {
                override fun commit(f: Fix) {
                    saved.append(fmt.format(f.timeMs)).append(',').append(f.lat).append(',').append(f.lng).append('\n')
                }
                override fun diag(f: Fix, decision: String, threshold: Float, noise: Float, moved: Float) {
                    if (decision.startsWith("drop")) drops.append(fmt.format(f.timeMs)).append(',').append(decision).append('\n')
                }
            })
            csv.readLines().drop(1).forEach { line ->
                val c = line.split(',')
                if (c.size < 8 || c[7] in skip) return@forEach
                val acc = c[3].toFloatOrNull() ?: -1f
                val f = Fix(
                    lat = c[1].toDouble(), lng = c[2].toDouble(),
                    acc = if (acc < 0f) 0f else acc,
                    speed = c[4].toFloatOrNull(),
                    timeMs = fmt.parse(c[0])!!.time,
                )
                if (filter.admit(f)) filter.process(f)
            }
            filter.flush()
            File(outDir, csv.nameWithoutExtension + ".saved.csv").writeText(saved.toString())
            File(outDir, csv.nameWithoutExtension + ".drops.csv").writeText(drops.toString())
        }
    }
}
