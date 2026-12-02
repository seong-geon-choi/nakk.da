package com.sgchoisg.nakkda

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * 디버그 빌드 전용 시험 수신기 — 실제 워치 없이 워치 조과 명령 처리(handleWatchOps)를 실행한다.
 * 예) adb shell am broadcast -n com.sgchoisg.nakkda/.DebugWatchOpsReceiver --es ops '[{"op":"remove","i":0}]'
 *     --ez direct true : 세션 판단 없이 '세션 없이 기록' 경로로 바로 처리
 *     --ez stop true   : 카운터 세션 종료(시험 뒤 정리)
 * (릴리스 빌드에는 포함되지 않는다: src/debug)
 */
class DebugWatchOpsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        if (intent.getBooleanExtra("stop", false)) { CatchLogService.stop(app); return }
        val ops = CatchLogService.parseOps(intent.getStringExtra("ops"))
        val direct = intent.getBooleanExtra("direct", false)
        val pending = goAsync()
        Thread {
            try {
                if (direct) app.recordWatchOpsWithoutSession(ops) else app.handleWatchOps(ops)
            } finally { pending.finish() }
        }.start()
    }
}
