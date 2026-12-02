package com.sgchoisg.nakkda

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.speech.tts.TextToSpeech
import java.util.Locale
import java.util.concurrent.Executors

/**
 * 조과 카운트 피드백(추임새·마릿수 음성·오디오 효과음·진동).
 * 카운터 세션(CatchLogService)과, 세션 없이 워치 카운트를 기록할 때(WearListenerService)가
 * 같은 소리를 내도록 한 곳에 모았다.
 * - 세션: 서비스가 [CatchFeedback]을 직접 만들고 onDestroy에서 [release].
 * - 세션 없음: [shared] — 마지막 사용 후 [IDLE_RELEASE_MS] 지나면 스스로 해제.
 */
class CatchFeedback(context: Context, private val idleReleaseMs: Long = 0L) {
    private val ctx = context.applicationContext
    private val io = Executors.newSingleThreadExecutor()
    private val handler = Handler(Looper.getMainLooper())

    // 조과 효과음용 TTS(한국어). 생성 즉시 엔진을 띄워 첫 발화 지연을 줄인다.
    private var tts: TextToSpeech? = null
    @Volatile private var ttsReady = false
    // 엔진 준비 전에 요청된 발화(준비되면 재생). 세션 없이 처음 기록할 때 첫 소리가 빠지지 않게.
    @Volatile private var pendingSpeak: String? = null
    @Volatile private var player: MediaPlayer? = null
    // 미디어 즉시 건너뛰기: 연타 시 중간 효과음은 건너뛰고 마지막 것만 재생(디바운스).
    @Volatile private var pendingSoundItem: SoundItem? = null
    private val playPendingRunnable = Runnable {
        val item = pendingSoundItem ?: return@Runnable
        pendingSoundItem = null
        try { io.execute { playItem(item) } } catch (_: Exception) {} // 해제된 뒤면 무시
    }
    private val releaseRunnable = Runnable { release() }
    // 순차 재생용 커서(+1·삭제 각각). 랜덤 순서면 쓰이지 않는다.
    private var addSeq = 0
    private var delSeq = 0
    // 마지막으로 적용한 음성 이름(바뀔 때만 setVoice 조회).
    private var appliedVoice: String? = null

    init {
        tts = TextToSpeech(ctx) { status ->
            if (status == TextToSpeech.SUCCESS) {
                try { tts?.language = Locale.KOREAN } catch (_: Exception) {}
                ttsReady = true
                pendingSpeak?.let { text -> pendingSpeak = null; speak(text, flush = true) }
            }
        }
    }

    /** +1 피드백(안내 모드에 따른 추임새/마릿수). */
    fun onAdd(species: String) = countFeedback { catchAnnounce(species) }

    /** −1 피드백(삭제 멘트). 실제로 지워진 경우에만 호출할 것. */
    fun onRemove() = countFeedback { nextItem(CatchLogService.loadDelItems(ctx), true) }

    /**
     * 카운트 피드백: 효과음과 진동은 서로 독립이다.
     * - 효과음 켜짐 + 미디어 볼륨 ≥1: TTS/오디오 — 미디어 스트림이라 들린다.
     * - 진동 켜짐: 미디어 볼륨·효과음과 무관하게 항상 짧은 진동(동시 발생 가능).
     */
    private fun countFeedback(itemIfSound: () -> SoundItem?) {
        scheduleIdleRelease()
        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val mediaVol = am?.getStreamVolume(AudioManager.STREAM_MUSIC) ?: 0
        if (CatchLogService.isSoundEnabled(ctx) && mediaVol > 0) {
            val item = itemIfSound()
            if (item != null) {
                // 재생 중인 효과음은 즉시 중단(건너뛰기 느낌). 실제 재생은 짧게 디바운스 →
                // 연타 시 중간 미디어는 건너뛰고 마지막 것만 재생된다.
                stopPlayback()
                pendingSoundItem = item
                handler.removeCallbacks(playPendingRunnable)
                handler.postDelayed(playPendingRunnable, 140L)
            }
        }
        if (CatchLogService.isVibrateEnabled(ctx)) vibrateShort()
    }

    /** 진행 중인 효과음(TTS·오디오)을 모두 중단 — 새 카운트 시작 전 flush. */
    fun stopPlayback() {
        pendingSpeak = null
        try { tts?.stop() } catch (_: Exception) {}
        val p = player
        player = null
        try { p?.stop(); p?.release() } catch (_: Exception) {}
    }

    /** TTS·플레이어를 해제한다(세션 종료·유휴 해제). */
    fun release() {
        handler.removeCallbacks(releaseRunnable)
        handler.removeCallbacks(playPendingRunnable)
        try { tts?.stop(); tts?.shutdown() } catch (_: Exception) {}
        tts = null
        ttsReady = false
        try { player?.release() } catch (_: Exception) {}
        player = null
        io.shutdown()
        synchronized(Companion) { if (sharedInstance === this) sharedInstance = null }
    }

    private fun scheduleIdleRelease() {
        if (idleReleaseMs <= 0) return
        handler.removeCallbacks(releaseRunnable)
        handler.postDelayed(releaseRunnable, idleReleaseMs)
    }

    /** 추임새 1개 재생: 텍스트는 TTS, 오디오는 내부 저장 파일을 미디어 스트림으로. */
    private fun playItem(item: SoundItem) {
        stopPlayback()
        if (item.isAudio) playAudio(item.value) else speak(item.value, flush = true)
    }

    /** 내부 저장 오디오 파일을 재생(미디어 스트림 → 음악과 공존·미디어 볼륨 기준). */
    private fun playAudio(fileName: String) {
        val f = CatchLogService.soundFile(ctx, fileName)
        if (!f.exists()) return
        try {
            val mp = MediaPlayer()
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build())
            mp.setDataSource(f.absolutePath)
            mp.setOnCompletionListener {
                try { it.release() } catch (_: Exception) {}
                if (player === it) player = null
            }
            mp.setOnErrorListener { p, _, _ ->
                try { p.release() } catch (_: Exception) {}
                if (player === p) player = null
                true
            }
            mp.prepare() // 로컬 짧은 클립이라 즉시 준비(io 스레드에서 호출됨).
            player = mp
            mp.start()
        } catch (_: Exception) {}
    }

    /** 짧은 진동(약 40ms). */
    private fun vibrateShort() {
        try {
            val vib = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                ctx.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }
            vib.vibrate(
                VibrationEffect.createOneShot(40, VibrationEffect.DEFAULT_AMPLITUDE))
        } catch (_: Exception) {}
    }

    /** 설정 순서(순차/랜덤)에 맞춰 목록에서 다음 항목을 고른다. */
    private fun nextItem(items: List<SoundItem>, isDel: Boolean): SoundItem? {
        if (items.isEmpty()) return null
        if (CatchLogService.soundOrder(ctx) != "sequential") return items.randomOrNull()
        val idx = ((if (isDel) delSeq else addSeq) % items.size + items.size) % items.size
        if (isDel) delSeq = idx + 1 else addSeq = idx + 1
        return items[idx]
    }

    /** +1 안내 항목을 모드에 맞게 생성. 마릿수 안내는 항상 텍스트(TTS). */
    private fun catchAnnounce(species: String): SoundItem? = when (CatchLogService.soundMode(ctx)) {
        "phrase" -> nextItem(CatchLogService.loadAddItems(ctx), false)
        "count" -> SoundItem(SoundItem.TYPE_TEXT, "$species ${CatchLogService.loadCount(ctx, species)}마리")
        else -> { // both: 10·20…500마리는 마릿수, 그 외는 추임새
            val n = CatchLogService.loadCount(ctx, species)
            if (n in 1..500 && n % 10 == 0) SoundItem(SoundItem.TYPE_TEXT, "$species ${n}마리")
            else nextItem(CatchLogService.loadAddItems(ctx), false)
        }
    }

    /** TTS 발화. flush=true면 기존 큐를 끊고 즉시, false면 뒤에 이어서. 엔진 준비 전이면 준비 후 재생. */
    private fun speak(text: String, flush: Boolean) {
        if (!ttsReady) { pendingSpeak = text; return }
        val t = tts ?: return
        try {
            t.setPitch(CatchLogService.soundPitch(ctx))
            t.setSpeechRate(CatchLogService.soundRate(ctx))
            val vname = CatchLogService.soundVoice(ctx)
            if (vname != appliedVoice) {
                appliedVoice = vname
                val v = if (vname.isEmpty()) t.defaultVoice
                        else t.voices?.firstOrNull { it.name == vname }
                if (v != null) t.voice = v
            }
        } catch (_: Exception) {}
        val mode = if (flush) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD
        try {
            t.speak(text, mode, null, "nakkda_catch_${System.currentTimeMillis()}")
        } catch (_: Exception) {}
    }

    companion object {
        /** 세션 없이 쓸 때: 마지막 사용 후 이 시간이 지나면 TTS 연결을 해제. */
        private const val IDLE_RELEASE_MS = 60_000L
        private var sharedInstance: CatchFeedback? = null

        /** 세션 없이(워치 기록) 쓰는 공용 인스턴스 — 유휴 시 자동 해제, 다음 사용 때 다시 만든다. */
        /** 세션 없이 낸 효과음이 재생 중이면 중지(인스턴스가 없으면 만들지 않음). */
        @Synchronized
        fun stopShared() { sharedInstance?.stopPlayback() }

        @Synchronized
        fun shared(context: Context): CatchFeedback =
            sharedInstance ?: CatchFeedback(context, IDLE_RELEASE_MS).also { sharedInstance = it }
    }
}
