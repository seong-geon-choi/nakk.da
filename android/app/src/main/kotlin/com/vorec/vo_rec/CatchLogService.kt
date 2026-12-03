package com.sgchoisg.nakkda

import android.annotation.SuppressLint
import android.app.*
import android.content.*
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.net.Uri
import android.os.*
import android.view.View
import android.widget.RemoteViews
import androidx.core.app.NotificationCompat
import androidx.documentfile.provider.DocumentFile
import com.google.android.gms.location.LocationServices
import com.google.android.gms.tasks.Tasks
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.PutDataMapRequest
import com.google.android.gms.wearable.Wearable
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * 추임새/삭제 멘트 1개. 텍스트(TTS) 또는 오디오 파일 중 하나.
 * - [type] "text"면 [value]가 발화할 문구, "audio"면 [value]가 내부 저장 파일명.
 * - [label] 오디오일 때 표시용 원본 파일명.
 */
data class SoundItem(val type: String, val value: String, val label: String = "") {
    val isAudio: Boolean get() = type == TYPE_AUDIO
    companion object {
        const val TYPE_TEXT = "text"
        const val TYPE_AUDIO = "audio"
    }
}

/** 조과 명령 1건. id=워치 요청 번호(null=구버전 워치, 중복 검사 안 함), at=워치에서 누른 시각(null=지금). */
data class CatchOp(val id: String?, val op: String, val index: Int, val species: String?, val at: Long?)

/** 조과 명령 적용 결과: species=대상 어종, changed=파일이 실제로 바뀌었는지(피드백 판단용). */
data class OpResult(val op: CatchOp, val species: String?, val changed: Boolean)

/**
 * 조과(어획) 기록 서비스.
 * - 알림의 '+1' 버튼과 잠금화면 카운터가 보내는 ADD/REMOVE를 받아 **즉시 MD 파일을 수정**한다.
 *   (별도 캐시/flush 없음 — 카운트는 항상 그날 MD 파일의 '- 🎣 어종' 줄 수로 집계.)
 * - +1: 현재 위치(lastLocation) + 시각으로 조과 항목을 파일에 추가.
 * - −1: 그날 파일에서 해당 어종의 마지막 조과 항목 1건을 제거.
 * 파일 I/O는 백그라운드 스레드에서 수행한다.
 */
class CatchLogService : Service() {

    companion object {
        const val PREFS_NAME = "nakkda_catch_prefs"
        const val PREFS_ACTIVE_KEY = "catch_active"
        const val PREFS_SPECIES_KEY = "catch_species"    // JSON array of 어종 라벨
        const val PREFS_STYLES_KEY = "catch_counter_styles" // 카운터별 숫자판 스킨
        const val PREFS_SAVEPATH_KEY = "catch_savepath"  // SAF URI 또는 일반 경로

        // 조과 효과음(TTS 음성) 사용 여부. 기본 켜짐.
        const val PREFS_SOUND_ENABLED_KEY = "catch_sound_enabled"
        // +1 때 랜덤 재생할 추임새 멘트(JSON array). 비면 DEFAULT_SOUND_PHRASES.
        const val PREFS_SOUND_PHRASES_KEY = "catch_sound_phrases"
        val DEFAULT_SOUND_PHRASES =
            listOf("한 마리!", "오이예예예애애", "좋오오오았어!", "나이쓰!", "힛트으!")
        // 삭제(−1) 때 랜덤 재생할 멘트(JSON array). 비면 DEFAULT_SOUND_DEL_PHRASES.
        const val PREFS_SOUND_DEL_PHRASES_KEY = "catch_sound_del_phrases"
        val DEFAULT_SOUND_DEL_PHRASES = listOf("취소", "뺐다", "아이고")
        // +1 안내 모드: "phrase"(추임새만) / "count"(마릿수만) / "both"(추임새+10단위). 기본 both.
        const val PREFS_SOUND_MODE_KEY = "catch_sound_mode"
        const val SOUND_MODE_DEFAULT = "both"
        // 추임새/멘트 재생 순서: "random"(랜덤) / "sequential"(순차). 기본 random.
        const val PREFS_SOUND_ORDER_KEY = "catch_sound_order"
        const val SOUND_ORDER_DEFAULT = "random"
        // TTS 톤(pitch)·속도(rate)·음성(voice 이름). 기본 1.0 / 1.0 / 엔진 기본.
        const val PREFS_SOUND_PITCH_KEY = "catch_sound_pitch"
        const val PREFS_SOUND_RATE_KEY = "catch_sound_rate"
        const val PREFS_SOUND_VOICE_KEY = "catch_sound_voice"
        // 카운트 진동 알림 사용 여부(효과음·볼륨과 독립). 기본 꺼짐.
        const val PREFS_VIBRATE_ENABLED_KEY = "catch_vibrate_enabled"

        const val ACTION_ADD = "com.sgchoisg.nakkda.ADD_CATCH"
        const val ACTION_REMOVE = "com.sgchoisg.nakkda.REMOVE_CATCH"
        // 어종 무관: 그날 가장 최근에 추가된 조과 1건을 제거.
        const val ACTION_REMOVE_LAST = "com.sgchoisg.nakkda.REMOVE_LAST_CATCH"
        // 워치 '기록 초기화': 오늘 조과(🎣) 기록 전체 삭제.
        const val ACTION_CLEAR_ALL = "com.sgchoisg.nakkda.CLEAR_ALL_CATCH"
        const val ACTION_STOP = "com.sgchoisg.nakkda.STOP_CATCH"
        // 재생 중인 추임새/TTS 효과음만 즉시 중지(세션·카운트는 그대로).
        const val ACTION_STOP_SOUND = "com.sgchoisg.nakkda.STOP_SOUND"
        const val EXTRA_SPECIES_INDEX = "speciesIndex"
        const val EXTRA_SPECIES_LIST = "speciesList"

        // 블루투스 리모컨 키 매핑: JSON { "add:0": keyCode, "rem:0": keyCode, ... }
        const val PREFS_BTMAP_KEY = "catch_btmap"
        // 어종 무관 '최근 1개 삭제' 매핑 액션 키.
        const val ACTION_REM_LAST = "rem:last"
        // 블루투스 버튼 연동 사용 여부. 최초 설치 시 기본값은 seedBtDefaults로 ON 시드.
        const val PREFS_BTMAP_ENABLED_KEY = "catch_btmap_enabled"
        // 블루투스 기본 매핑을 최초 1회만 시드했는지 표시(재시드/기존설정 덮어쓰기 방지).
        const val PREFS_BTMAP_SEEDED_KEY = "catch_btmap_seeded"
        // 집계 변동(리모컨으로 ±) 시 카운터 화면이 즉시 다시 그리도록 알리는 로컬 브로드캐스트.
        const val ACTION_COUNTS_CHANGED = "com.sgchoisg.nakkda.COUNTS_CHANGED"
        // 설정에서 연동 on/off를 바꿨을 때 실행 중인 서비스가 세션을 즉시 재동기화하도록 하는 액션.
        const val ACTION_SYNC_BT = "com.sgchoisg.nakkda.SYNC_BT"

        // 현재 총 조과 수를 워치로 내보내는 Data Layer 아이템 경로(워치 화면 실시간 표시용).
        const val PATH_WATCH_COUNT = "/nakkda/count/state"
        // 워치 그래프(시간당 조과 + 조위) 데이터 경로. 워치가 요청하면 push한다.
        const val PATH_WATCH_CHART = "/nakkda/chart/state"
        // 오늘 조위 극값(만조/간조) 저장 키: {"date":"yyyy-MM-dd","points":[{"t":"HH:mm","l":cm}]}.
        // Flutter가 세션 시작 시 push(catchPushTide) → 워치 그래프 배경용으로 보관.
        const val PREFS_TIDE_TODAY = "catch_tide_today"

        /** 블루투스 버튼 연동이 사용자에 의해 켜져 있는지(기본 꺼짐). */
        fun isBtEnabled(context: Context): Boolean =
            prefsOf(context).getBoolean(PREFS_BTMAP_ENABLED_KEY, false)

        // 낚.다 워치 앱이 연결돼 있으면 미디어 세션(블루투스 버튼 연동용)을 띄우지 않는다(기본 켜짐).
        // 미디어 세션이 '재생 중'이면 워치가 음악 조작 화면을 자동으로 띄워 카운터 앱을 가리기 때문.
        const val PREFS_MEDIA_OFF_WITH_WATCH = "catch_media_off_with_watch"
        // 워치 앱이 선언하는 기능 이름(wear res/values/wear.xml) — 구버전 워치 앱엔 없어 '연결 안 됨'으로 본다.
        const val WATCH_APP_CAPABILITY = "nakkda_watch_counter"

        fun isMediaOffWithWatch(context: Context): Boolean =
            prefsOf(context).getBoolean(PREFS_MEDIA_OFF_WITH_WATCH, true)

        /** 낚.다 워치 앱이 지금 연결돼 있는지(최대 3초 블록 — 백그라운드 스레드에서 호출). */
        fun watchAppConnected(context: Context): Boolean = try {
            val nodes = Tasks.await(
                Wearable.getCapabilityClient(context)
                    .getCapability(WATCH_APP_CAPABILITY, CapabilityClient.FILTER_REACHABLE),
                3, TimeUnit.SECONDS,
            ).nodes
            android.util.Log.i("NakkdaWear", "워치 앱 연결 확인: ${nodes.size}대")
            nodes.isNotEmpty()
        } catch (e: Exception) {
            android.util.Log.w("NakkdaWear", "워치 앱 연결 확인 실패: $e")
            false
        }

        /**
         * 블루투스 리모컨 카운트 기본값을 최초 1회만 시드한다(앱 시작 시 호출).
         * 기본: 연동 ON + 매핑 { 어종0 +1 = 이전곡, 어종1 +1 = 다음곡, 공통(최근1삭제) = 재생/정지 }.
         * 기존 사용자가 이미 연동을 설정(enabled 키 존재 또는 매핑 비어있지 않음)했으면
         * 건드리지 않고 시드 완료 표시만 하여, 업데이트 시 사용자 설정을 덮어쓰지 않는다.
         */
        fun seedBtDefaults(context: Context) {
            val p = prefsOf(context)
            if (p.getBoolean(PREFS_BTMAP_SEEDED_KEY, false)) return
            val configured = p.contains(PREFS_BTMAP_ENABLED_KEY) ||
                (p.getString(PREFS_BTMAP_KEY, "{}") ?: "{}") != "{}"
            val e = p.edit().putBoolean(PREFS_BTMAP_SEEDED_KEY, true)
            if (!configured) {
                val map = org.json.JSONObject()
                    .put("add:0", android.view.KeyEvent.KEYCODE_MEDIA_PREVIOUS)
                    .put("add:1", android.view.KeyEvent.KEYCODE_MEDIA_NEXT)
                    .put(ACTION_REM_LAST, android.view.KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)
                e.putBoolean(PREFS_BTMAP_ENABLED_KEY, true)
                    .putString(PREFS_BTMAP_KEY, map.toString())
            }
            e.apply()
        }

        /** 매핑(action→keyCode)을 읽는다. 값이 없거나 깨지면 빈 맵. */
        fun loadKeyMap(context: Context): Map<String, Int> {
            val raw = prefsOf(context).getString(PREFS_BTMAP_KEY, "{}") ?: "{}"
            return try {
                val obj = org.json.JSONObject(raw)
                val m = HashMap<String, Int>()
                for (k in obj.keys()) {
                    val v = obj.optInt(k, -1)
                    if (v >= 0) m[k] = v
                }
                m
            } catch (_: Exception) { emptyMap() }
        }

        /**
         * 재생/정지 계열 키를 하나로 정규화.
         * 많은 블루투스 이어폰이 같은 버튼을 재생 상태에 따라 PLAY(126)/PAUSE(127)로
         * 번갈아 보내므로, 이들(+PLAY_PAUSE/HEADSETHOOK)을 PLAY_PAUSE로 합쳐 매칭한다.
         * 다음곡/이전곡 등은 그대로 두어 +1/−1을 구분할 수 있게 한다.
         */
        fun canonicalKey(keyCode: Int): Int = when (keyCode) {
            android.view.KeyEvent.KEYCODE_MEDIA_PLAY,
            android.view.KeyEvent.KEYCODE_MEDIA_PAUSE,
            android.view.KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            android.view.KeyEvent.KEYCODE_HEADSETHOOK ->
                android.view.KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
            else -> keyCode
        }

        /**
         * 눌린 keyCode에 매핑된 action("add:0"/"rem:1" 등)을 역조회(정규화 비교).
         * 연동 스위치가 꺼져 있으면 매핑이 있어도 무시한다(화면 켜짐/꺼짐 공통 게이트).
         */
        fun actionForKey(context: Context, keyCode: Int): String? {
            if (!isBtEnabled(context)) return null
            val target = canonicalKey(keyCode)
            return loadKeyMap(context).entries
                .firstOrNull { canonicalKey(it.value) == target }?.key
        }

        /** 화면 꺼짐 상태에서 전역 수신 가능한 미디어 키인지. */
        fun isMediaKey(keyCode: Int): Boolean = when (keyCode) {
            android.view.KeyEvent.KEYCODE_MEDIA_PLAY,
            android.view.KeyEvent.KEYCODE_MEDIA_PAUSE,
            android.view.KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            android.view.KeyEvent.KEYCODE_MEDIA_NEXT,
            android.view.KeyEvent.KEYCODE_MEDIA_PREVIOUS,
            android.view.KeyEvent.KEYCODE_MEDIA_STOP,
            android.view.KeyEvent.KEYCODE_MEDIA_FAST_FORWARD,
            android.view.KeyEvent.KEYCODE_MEDIA_REWIND,
            android.view.KeyEvent.KEYCODE_HEADSETHOOK -> true
            else -> false
        }

        private const val CHANNEL_ID = "nakkda_catch_channel_v2"
        private const val CHANNEL_ID_OLD = "nakkda_catch_channel"
        private const val NOTIFICATION_ID = 1008

        fun prefsOf(context: Context): SharedPreferences =
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

        private fun strArray(json: String?): List<String> = try {
            val a = JSONArray(json ?: "[]")
            (0 until a.length()).map { a.getString(it) }
        } catch (_: Exception) { emptyList() }

        /** 어종 목록(빈칸 제외 → 1개만 지정 시 1개). */
        fun loadSpecies(context: Context): List<String> =
            strArray(prefsOf(context).getString(PREFS_SPECIES_KEY, "[]"))
                .map { it.trim() }.filter { it.isNotEmpty() }

        /** 현재 어종별 조과 수를 Data Layer로 워치에 push(워치 화면 실시간 표시용).
         *  세션 실행 여부와 무관하게 호출 가능(워치 진입 시 최신 설정 요청 응답 등).
         *  names[i]=어종명, counts[i]=해당 어종 오늘 조과 수(어종 순서 일치). */
        fun pushStateToWatch(context: Context): Unit = synchronized(fileLock) {
            try {
                val names = loadSpecies(context)
                val counts = loadCountsFromFile(context)
                val countList = ArrayList<Int>(names.size)
                for (n in names) countList.add(counts[n] ?: 0)
                val req = PutDataMapRequest.create(PATH_WATCH_COUNT).apply {
                    dataMap.putStringArrayList("names", ArrayList(names))
                    dataMap.putIntegerArrayList("counts", countList)
                    // 워치 요약 화면 '마지막 조과 N분 전'용(0=오늘 조과 없음).
                    dataMap.putLong("last_catch_at", lastCatchAtMillis(context))
                    // 프로토콜 2: 새 워치가 번호 붙은 명령·재전송을 쓰도록 알리고, 처리한 번호를 돌려준다.
                    // (같은 잠금 안에서 숫자와 함께 읽으므로 '처리됨'과 숫자가 항상 일치한다. 구버전 워치는 무시.)
                    dataMap.putInt("proto", WATCH_PROTO)
                    dataMap.putStringArrayList("acked", ArrayList(doneOps(context).takeLast(OPS_ACK_SEND)))
                    // 같은 값이어도 아이템이 갱신되도록 타임스탬프를 포함(동기화 트리거).
                    dataMap.putLong("ts", System.currentTimeMillis())
                }.asPutDataRequest().setUrgent()
                Wearable.getDataClient(context).putDataItem(req)
            } catch (_: Exception) {}
        }

        /** 오늘 MD 파일에서 '- 🎣' 항목이 있는 가장 늦은 블록의 헤더 시각(epoch ms). 없으면 0. */
        private fun lastCatchAtMillis(context: Context): Long {
            val txt = readMd(context) ?: return 0L
            val header = Regex("""^###\s+(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})""")
            val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US)
            var last = 0L
            for (seg in txt.split("\n---\n")) {
                var at = 0L
                var hasCatch = false
                for (line in seg.lineSequence()) {
                    val t = line.trim()
                    val m = header.find(t)
                    if (m != null) {
                        at = try { fmt.parse(m.groupValues[1])?.time ?: 0L } catch (_: Exception) { 0L }
                    } else if (t.startsWith("- 🎣 ")) {
                        hasCatch = true
                    }
                }
                if (hasCatch && at > last) last = at
            }
            return last
        }

        /** 오늘 날짜 문자열(yyyy-MM-dd). 조위 저장/검증·그래프 집계 공용. */
        fun todayDateStr(): String = todayStr()

        /**
         * 그날 MD 파일에서 어종별 24시간 조과 히스토그램을 만든다.
         * 각 조과 블록의 "### yyyy-MM-dd HH:mm:ss" 헤더 시각(시)을 기준으로,
         * 같은 블록의 "- 🎣 어종" 1건을 해당 시(hour) 버킷에 +1 집계한다.
         * 반환: 어종명 → IntArray(24)(인덱스=시).
         */
        fun loadHourlyBySpecies(context: Context, date: String = todayStr()): Map<String, IntArray> {
            val txt = readMd(context, date) ?: return emptyMap()
            val out = HashMap<String, IntArray>()
            val headerTime = Regex("""^###\s+\d{4}-\d{2}-\d{2}\s+(\d{2}):\d{2}:\d{2}""")
            for (seg in txt.split("\n---\n")) {
                var hour = -1
                for (line in seg.lineSequence()) {
                    val t = line.trim()
                    val m = headerTime.find(t)
                    if (m != null) {
                        hour = m.groupValues[1].toIntOrNull() ?: -1
                    } else if (t.startsWith("- 🎣 ") && hour in 0..23) {
                        val sp = t.removePrefix("- 🎣 ").trim()
                        if (sp.isNotEmpty()) out.getOrPut(sp) { IntArray(24) }[hour]++
                    }
                }
            }
            return out
        }

        /** 저장된 오늘 조위 극값(날짜 일치 시에만). 없거나 다른 날짜면 null. */
        private fun readTideToday(context: Context, date: String = todayStr()): JSONObject? = try {
            val raw = prefsOf(context).getString(PREFS_TIDE_TODAY, null)
            val obj = if (raw != null) JSONObject(raw) else null
            if (obj?.optString("date") == date) obj else null
        } catch (_: Exception) { null }

        /**
         * 그날 만조/간조 (분, cm) 목록(시간순).
         * 1순위: 카운터 세션 시작 때 저장한 값(그 날짜 것만).
         * 2순위: 그날 메모 '현황' 항목의 숨김 주석 `[//]: # (tides:간조 00:32 144,만조 06:14 775,...)`
         *        — 워치만으로 기록해 세션을 시작하지 않은 날도 조위를 그릴 수 있게.
         */
        fun loadTidePoints(context: Context, date: String = todayStr()): List<Pair<Int, Int>> {
            val out = ArrayList<Pair<Int, Int>>()
            readTideToday(context, date)?.optJSONArray("points")?.let { pts ->
                for (j in 0 until pts.length()) {
                    val p = pts.optJSONObject(j) ?: continue
                    val mm = parseHHmm(p.optString("t")) ?: continue
                    out.add(mm to p.optInt("l"))
                }
            }
            if (out.isEmpty()) {
                val txt = readMd(context, date)
                val m = txt?.let {
                    Regex("""^\[//]: # \(tides:(.*)\)\s*$""", RegexOption.MULTILINE).findAll(it).lastOrNull()
                }
                m?.groupValues?.get(1)?.split(",")?.forEach { item ->
                    // "간조 00:32 144" — 수위 없는 항목(구버전)은 건너뜀.
                    val parts = item.trim().split(" ")
                    if (parts.size < 3) return@forEach
                    val mm = parseHHmm(parts[1]) ?: return@forEach
                    val lv = parts[2].toIntOrNull() ?: return@forEach
                    out.add(mm to lv)
                }
            }
            out.sortBy { it.first }
            return out
        }

        private fun parseHHmm(s: String?): Int? {
            val p = (s ?: return null).split(":")
            if (p.size != 2) return null
            val h = p[0].toIntOrNull() ?: return null
            val m = p[1].toIntOrNull() ?: return null
            return h * 60 + m
        }

        /**
         * 워치 그래프 데이터를 Data Layer로 push.
         *  - names[i]=어종명(카운터 좌/우 순서와 동일)
         *  - hours_i=IntArray(24): 어종 i의 시간당 조과
         *  - tide_min[]/tide_level[]: 오늘 만조/간조의 (분, cm) 쌍(오늘 것만, 없으면 빈 배열)
         */
        fun pushChartStateToWatch(context: Context) {
            try {
                val names = loadSpecies(context)
                val hourly = loadHourlyBySpecies(context)
                val tideMin = ArrayList<Int>()
                val tideLevel = ArrayList<Int>()
                for ((mm, lv) in loadTidePoints(context)) { tideMin.add(mm); tideLevel.add(lv) }
                val req = PutDataMapRequest.create(PATH_WATCH_CHART).apply {
                    dataMap.putStringArrayList("names", ArrayList(names))
                    for (i in names.indices) {
                        val arr = hourly[names[i]] ?: IntArray(24)
                        dataMap.putIntegerArrayList("hours_$i", ArrayList(arr.toList()))
                    }
                    dataMap.putIntegerArrayList("tide_min", tideMin)
                    dataMap.putIntegerArrayList("tide_level", tideLevel)
                    dataMap.putLong("ts", System.currentTimeMillis())
                }.asPutDataRequest().setUrgent()
                Wearable.getDataClient(context).putDataItem(req)
            } catch (_: Exception) {}
        }

        /** 조과 효과음(TTS) 사용 여부. 기본 켜짐. */
        fun isSoundEnabled(context: Context): Boolean =
            prefsOf(context).getBoolean(PREFS_SOUND_ENABLED_KEY, true)

        /** +1 추임새 항목(텍스트·오디오 혼합). 비면 기본 텍스트 세트로 폴백(무음 방지). */
        fun loadAddItems(context: Context): List<SoundItem> =
            loadSoundItems(context, PREFS_SOUND_PHRASES_KEY, DEFAULT_SOUND_PHRASES)

        /** 삭제(−1) 멘트 항목(텍스트·오디오 혼합). 비면 기본 세트로 폴백. */
        fun loadDelItems(context: Context): List<SoundItem> =
            loadSoundItems(context, PREFS_SOUND_DEL_PHRASES_KEY, DEFAULT_SOUND_DEL_PHRASES)

        /**
         * 저장된 사운드 항목을 파싱한다. 하위호환:
         * 요소가 문자열이면 텍스트 추임새로(구형식), 객체면 {t,v,label}로 해석.
         */
        fun loadSoundItems(
            context: Context, key: String, defaults: List<String>): List<SoundItem> {
            val items = parseItems(prefsOf(context).getString(key, "[]"))
            return items.ifEmpty { defaults.map { SoundItem(SoundItem.TYPE_TEXT, it) } }
        }

        private fun parseItems(json: String?): List<SoundItem> = try {
            val a = JSONArray(json ?: "[]")
            val out = ArrayList<SoundItem>()
            for (i in 0 until a.length()) {
                val e = a.opt(i)
                if (e is JSONObject) {
                    val v = e.optString("v", "").trim()
                    if (v.isNotEmpty()) {
                        out.add(SoundItem(
                            e.optString("t", SoundItem.TYPE_TEXT),
                            v,
                            e.optString("label", "")))
                    }
                } else {
                    val s = e?.toString()?.trim() ?: ""
                    if (s.isNotEmpty()) out.add(SoundItem(SoundItem.TYPE_TEXT, s))
                }
            }
            out
        } catch (_: Exception) { emptyList() }

        // ── 오디오 추임새 파일 저장(앱 내부: filesDir/catch_sounds) ──
        private fun soundsDir(context: Context): File {
            val d = File(context.filesDir, "catch_sounds")
            if (!d.exists()) d.mkdirs()
            return d
        }

        fun soundFile(context: Context, name: String): File = File(soundsDir(context), name)

        /** 백업용: 저장된 오디오 추임새 파일명 목록. */
        fun listSoundFiles(context: Context): List<String> =
            soundsDir(context).listFiles()?.filter { it.isFile }?.map { it.name } ?: emptyList()

        /** 백업용: 저장 오디오 파일 바이트(없으면 null). */
        fun readSoundBytes(context: Context, name: String): ByteArray? =
            try { soundFile(context, name).takeIf { it.exists() }?.readBytes() } catch (_: Exception) { null }

        /** 복원용: 오디오 바이트를 저장 파일명으로 기록(이미 있으면 유지). */
        fun writeSoundBytes(context: Context, name: String, bytes: ByteArray) {
            try {
                val f = soundFile(context, name)
                if (!f.exists()) f.writeBytes(bytes)
            } catch (_: Exception) {}
        }

        /** [srcPath]의 오디오를 내부 저장소로 복사하고 저장 파일명을 돌려준다(실패 시 null). */
        fun importSoundFile(context: Context, srcPath: String, origName: String?): String? =
            try {
                val ext = (origName ?: srcPath).substringAfterLast('.', "").lowercase()
                val suffix = if (ext.isNotEmpty() && ext.length <= 5) ".$ext" else ""
                val name = "snd_${System.currentTimeMillis()}$suffix"
                File(srcPath).inputStream().use { input ->
                    soundFile(context, name).outputStream().use { input.copyTo(it) }
                }
                name
            } catch (_: Exception) { null }

        fun deleteSoundFile(context: Context, name: String) {
            try { soundFile(context, name).delete() } catch (_: Exception) {}
        }

        /** 목록에서 참조되지 않는 오디오 파일을 정리(목록 저장 후 호출). */
        fun pruneSoundFiles(context: Context) {
            try {
                val used = (loadAddItems(context) + loadDelItems(context))
                    .filter { it.isAudio }.map { it.value }.toSet()
                soundsDir(context).listFiles()?.forEach { if (it.name !in used) it.delete() }
            } catch (_: Exception) {}
        }

        /** 복사된 오디오 파일 전체 삭제(초기화 시). */
        fun clearAllSoundFiles(context: Context) {
            try { soundsDir(context).listFiles()?.forEach { it.delete() } } catch (_: Exception) {}
        }

        /**
         * [srcPath] 파일과 **내용이 같은**(크기+바이트) 저장 파일명을 [names] 중에서 찾는다.
         * 같은 미디어 중복 등록 방지용. 없으면 null.
         */
        fun findDuplicateSound(context: Context, srcPath: String, names: List<String>): String? {
            return try {
                val src = File(srcPath)
                if (!src.exists()) return null
                val srcLen = src.length()
                val srcBytes by lazy { src.readBytes() }
                names.firstOrNull { n ->
                    val f = soundFile(context, n)
                    f.exists() && f.length() == srcLen && f.readBytes().contentEquals(srcBytes)
                }
            } catch (_: Exception) { null }
        }

        /** +1 안내 모드. */
        fun soundMode(context: Context): String =
            prefsOf(context).getString(PREFS_SOUND_MODE_KEY, SOUND_MODE_DEFAULT)
                ?: SOUND_MODE_DEFAULT

        /** 추임새/멘트 재생 순서(random/sequential). */
        fun soundOrder(context: Context): String =
            prefsOf(context).getString(PREFS_SOUND_ORDER_KEY, SOUND_ORDER_DEFAULT)
                ?: SOUND_ORDER_DEFAULT

        /** TTS 톤(0.5~2.0, 기본 1.0). */
        fun soundPitch(context: Context): Float =
            prefsOf(context).getFloat(PREFS_SOUND_PITCH_KEY, 1.0f).coerceIn(0.5f, 2.0f)

        /** TTS 속도(0.5~2.0, 기본 1.0). */
        fun soundRate(context: Context): Float =
            prefsOf(context).getFloat(PREFS_SOUND_RATE_KEY, 1.0f).coerceIn(0.5f, 2.0f)

        /** 선택한 음성 이름(빈 문자열이면 엔진 기본). */
        fun soundVoice(context: Context): String =
            prefsOf(context).getString(PREFS_SOUND_VOICE_KEY, "") ?: ""

        /** 카운트 진동 알림 사용 여부(효과음·볼륨과 독립). 기본 꺼짐(필요 시 켬). */
        fun isVibrateEnabled(context: Context): Boolean =
            prefsOf(context).getBoolean(PREFS_VIBRATE_ENABLED_KEY, false)

        /** 카운터별 스킨 목록(저장된 것). 부족분은 호출측에서 기본값으로 채운다. */
        fun loadStyles(context: Context): List<String> =
            strArray(prefsOf(context).getString(PREFS_STYLES_KEY, "[]"))

        // ── MD 파일 입출력(SAF/일반 경로 공용) ──────────────────
        private fun savePath(context: Context): String =
            prefsOf(context).getString(PREFS_SAVEPATH_KEY, "") ?: ""

        private fun isSaf(p: String) = p.startsWith("content://")
        private fun todayStr() = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())
        private fun filename(date: String = todayStr()) = "$date.md"
        internal fun fileHeader(date: String = todayStr()) = "# $date\n"
        private fun fmtCoord(v: Double) = String.format(Locale.US, "%.4f", v)

        /** Dart MdSerializer.serializeEntry와 동일 형식의 조과 항목(🎣). */
        private fun catchEntry(species: String, lat: Double?, lng: Double?, at: Long? = null): String {
            val ts = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date(at ?: System.currentTimeMillis()))
            val header = if (lat != null && lng != null)
                "### $ts | 🛰 ${fmtCoord(lat)}, ${fmtCoord(lng)}" else "### $ts"
            return "\n---\n\n$header\n- 🎣 $species\n"
        }

        private fun safTree(context: Context, uri: String): DocumentFile? =
            try { DocumentFile.fromTreeUri(context, Uri.parse(uri)) } catch (_: Exception) { null }

        internal fun readMd(context: Context, date: String = todayStr()): String? {
            val sp = savePath(context)
            if (sp.isEmpty()) return null
            return try {
                if (isSaf(sp)) {
                    val f = safTree(context, sp)?.findFile(filename(date)) ?: return null
                    context.contentResolver.openInputStream(f.uri)
                        ?.use { it.bufferedReader(Charsets.UTF_8).readText() }
                } else {
                    val f = File("$sp/${filename(date)}")
                    if (f.exists()) f.readText(Charsets.UTF_8) else null
                }
            } catch (_: Exception) { null }
        }

        internal fun writeMd(context: Context, content: String, date: String = todayStr()) {
            val sp = savePath(context)
            if (sp.isEmpty()) return
            try {
                if (isSaf(sp)) {
                    val tree = safTree(context, sp) ?: return
                    val f = tree.findFile(filename(date))
                        ?: tree.createFile("text/markdown", filename(date)) ?: return
                    context.contentResolver.openOutputStream(f.uri, "wt")
                        ?.use { it.write(content.toByteArray(Charsets.UTF_8)) }
                } else {
                    File("$sp/${filename(date)}").writeText(content, Charsets.UTF_8)
                }
            } catch (_: Exception) {}
        }

        /**
         * 마지막으로 알려진 위치(lastLocation, 캐시값 — 대개 즉시)를 **동기로** 얻는다.
         * 권한 없음/실패/타임아웃이면 null. 백그라운드 스레드에서 호출할 것(최대 2초 블록).
         * 조과 기록의 모든 경로(세션/무세션)가 동일하게 좌표를 담도록 공용으로 쓴다.
         */
        @SuppressLint("MissingPermission")
        fun lastLocationBlocking(context: Context): Pair<Double, Double>? = try {
            val loc = Tasks.await(
                LocationServices.getFusedLocationProviderClient(context).lastLocation,
                2, TimeUnit.SECONDS)
            loc?.let { it.latitude to it.longitude }
        } catch (_: Exception) {
            null
        }

        /**
         * 조과 항목 추가(파일 없으면 헤더부터 생성).
         * [at]=워치에서 누른 시각(재전송으로 늦게 도착한 기록): 그 날짜 파일의 시간 순서 자리에 넣는다.
         */
        fun appendCatchToFile(context: Context, species: String, lat: Double?, lng: Double?, at: Long? = null): Unit =
            synchronized(fileLock) {
                if (at == null) {
                    val existing = readMd(context) ?: fileHeader()
                    writeMd(context, existing + catchEntry(species, lat, lng))
                } else {
                    val date = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(at))
                    val existing = readMd(context, date) ?: fileHeader(date)
                    val entry = catchEntry(species, lat, lng, at)
                    val segs = existing.split("\n---\n").toMutableList()
                    // 누른 시각보다 늦은 첫 항목 앞에 끼운다(없으면 맨 끝). 헤더 형식은 '### yyyy-MM-dd HH:mm:ss'.
                    val ts = entry.substringAfter("### ").take(19)
                    val pos = (1 until segs.size).firstOrNull { i ->
                        val h = segs[i].trimStart().removePrefix("### ").take(19)
                        segs[i].trimStart().startsWith("### ") && h > ts
                    }
                    if (pos == null) writeMd(context, existing + entry, date)
                    else {
                        segs.add(pos, entry.removePrefix("\n---\n"))
                        writeMd(context, segs.joinToString("\n---\n"), date)
                    }
                }
            }

        /** 그날 파일에서 해당 어종의 마지막 조과 항목 1건 제거. */
        fun removeLastCatchFromFile(context: Context, species: String): Unit = synchronized(fileLock) {
            val txt = readMd(context) ?: return@synchronized
            val segs = txt.split("\n---\n").toMutableList()
            var removeAt = -1
            for (i in 1 until segs.size) {
                if (segs[i].lineSequence().any { it.trim() == "- 🎣 $species" }) removeAt = i
            }
            if (removeAt >= 0) {
                dropCatchLine(segs, removeAt) { it.trim() == "- 🎣 $species" }
                writeMd(context, segs.joinToString("\n---\n"))
            }
        }

        /**
         * segs[i] 항목에서 조과 줄 1개를 지운다. 사용자가 덧붙인 사진·글이 남아 있으면
         * 그 내용은 보존하고, 헤더와 조과 줄뿐이던 항목이면 항목째 지운다(카운터 초기화와 같은 보호).
         */
        private fun dropCatchLine(segs: MutableList<String>, i: Int, match: (String) -> Boolean) {
            val lines = segs[i].lines().toMutableList()
            val at = lines.indexOfFirst(match)
            if (at >= 0) lines.removeAt(at)
            if (hasUserContent(lines)) segs[i] = lines.joinToString("\n")
            else {
                segs[i - 1] = withHiddenLines(segs[i - 1], lines)
                segs.removeAt(i)
            }
        }

        /** 헤더·숨김 주석(이동경로·체류 등 경로 기록이 덧붙인 줄)을 뺀 사용자 내용이 있는지. */
        private fun hasUserContent(lines: List<String>): Boolean = lines.any { l ->
            val t = l.trim()
            t.isNotEmpty() && !t.startsWith("### ") && !t.startsWith("[//]: #")
        }

        /** 항목을 통째로 지울 때 그 안의 숨김 주석 줄(경로 기록)은 앞 항목 끝으로 옮겨 보존한다. */
        private fun withHiddenLines(prev: String, lines: List<String>): String {
            val hidden = lines.filter { it.trim().startsWith("[//]: #") }
            if (hidden.isEmpty()) return prev
            return prev.trimEnd('\n') + "\n" + hidden.joinToString("\n") + "\n"
        }

        /** 어종 무관: 그날 파일에서 가장 최근 조과 항목 1건(🎣 포함 블록) 제거. */
        fun removeLastAnyCatchFromFile(context: Context): Unit = synchronized(fileLock) {
            val txt = readMd(context) ?: return@synchronized
            val segs = txt.split("\n---\n").toMutableList()
            var removeAt = -1
            for (i in 1 until segs.size) {
                if (segs[i].lineSequence().any { it.trim().startsWith("- 🎣 ") }) removeAt = i
            }
            if (removeAt >= 0) {
                dropCatchLine(segs, removeAt) { it.trim().startsWith("- 🎣 ") }
                writeMd(context, segs.joinToString("\n---\n"))
            }
        }

        /**
         * 그날(기본 오늘) 파일의 조과 기록(- 🎣 줄)을 전부 삭제. 조과 줄만 있던 항목은 통째로 지우고,
         * 사용자가 사진·글을 덧붙인 항목은 🎣 줄만 지워 나머지 내용은 보존한다.
         */
        fun clearAllCatchesFromFile(context: Context, date: String = todayStr()): Unit = synchronized(fileLock) {
            val txt = readMd(context, date) ?: return@synchronized
            val segs = txt.split("\n---\n")
            val out = ArrayList<String>(segs.size)
            out.add(segs[0])
            for (i in 1 until segs.size) {
                val seg = segs[i]
                if (seg.lineSequence().none { it.trim().startsWith("- 🎣 ") }) {
                    out.add(seg)
                    continue
                }
                val kept = seg.lines().filterNot { it.trim().startsWith("- 🎣 ") }
                if (hasUserContent(kept)) out.add(kept.joinToString("\n"))
                else out[out.size - 1] = withHiddenLines(out.last(), kept)
            }
            if (out != segs) writeMd(context, out.joinToString("\n---\n"), date)
            // 조과를 모두 지웠으니 그날의 조과 요약·카운터 캡처도 함께 정리.
            CatchSummary.clear(context, date)
        }

        /** 오늘 파일에 사진 항목(![](경로))을 추가 — Dart MdSerializer와 같은 형식. */
        fun appendPhotoToFile(context: Context, path: String, lat: Double?, lng: Double?): Unit = synchronized(fileLock) {
            val ts = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())
            val header = if (lat != null && lng != null)
                "### $ts | 🛰 ${fmtCoord(lat)}, ${fmtCoord(lng)}" else "### $ts"
            val existing = readMd(context) ?: fileHeader()
            writeMd(context, existing + "\n---\n\n$header\n![]($path)\n")
        }

        /** 그날 파일의 어종별 조과 수(- 🎣 어종 줄 집계). */
        fun loadCountsFromFile(context: Context): Map<String, Int> {
            val txt = readMd(context) ?: return emptyMap()
            val m = HashMap<String, Int>()
            for (line in txt.lineSequence()) {
                val t = line.trim()
                if (t.startsWith("- 🎣 ")) {
                    val sp = t.removePrefix("- 🎣 ").trim()
                    if (sp.isNotEmpty()) m[sp] = (m[sp] ?: 0) + 1
                }
            }
            return m
        }

        fun loadCount(context: Context, species: String): Int =
            loadCountsFromFile(context)[species] ?: 0

        // ── 워치 조과 명령(프로토콜 2: 요청 번호·누른 시각·재전송) ─────────────
        // 구버전 워치는 /nakkda/count/add 등 단건 경로를 그대로 쓰고(번호 없음 → 중복 검사 안 함),
        // 새 워치는 폰 상태에 proto≥2가 보이면 번호 붙은 명령 묶음(/nakkda/count/ops)을 보낸다.
        /** 워치에 알리는 폰 프로토콜 버전. */
        const val WATCH_PROTO = 2
        const val ACTION_OPS = "com.sgchoisg.nakkda.CATCH_OPS"
        const val EXTRA_OPS = "ops"
        const val OP_ADD = "add"
        const val OP_REMOVE = "remove"
        const val OP_RESET = "reset"
        private const val PREFS_OPS_DONE_KEY = "watch_ops_done"
        private const val OPS_DONE_KEEP = 300  // 중복 검사용으로 기억할 처리 번호 수
        private const val OPS_ACK_SEND = 200   // 워치에 수신 확인으로 보낼 최근 번호 수
        // 누른 지 이 시간 안에 처리된 +1에만 폰의 현재 좌표를 붙인다(늦게 도착한 기록에 엉뚱한 좌표 방지).
        private const val OP_LOCATION_MAX_AGE_MS = 10 * 60_000L

        /** 조과 파일 수정·워치 상태 전송을 직렬화하는 잠금(세션 io 스레드와 워치 수신 스레드가 동시에 쓰지 않게). */
        val fileLock = Any()

        fun opsToJson(ops: List<CatchOp>): String {
            val a = JSONArray()
            for (o in ops) {
                val j = JSONObject().put("op", o.op).put("i", o.index)
                if (o.id != null) j.put("id", o.id)
                if (o.species != null) j.put("sp", o.species)
                if (o.at != null) j.put("t", o.at)
                a.put(j)
            }
            return a.toString()
        }

        /** 워치 명령 묶음(JSON 배열) 해석. 모르는 명령·깨진 항목은 건너뛴다(신버전 워치 대비). */
        fun parseOps(json: String?): List<CatchOp> = try {
            val a = JSONArray(json ?: "[]")
            (0 until a.length()).mapNotNull { k ->
                val j = a.optJSONObject(k) ?: return@mapNotNull null
                val op = j.optString("op")
                if (op != OP_ADD && op != OP_REMOVE && op != OP_RESET) return@mapNotNull null
                CatchOp(
                    id = j.optString("id").ifEmpty { null },
                    op = op,
                    index = j.optInt("i", -1),
                    species = j.optString("sp").ifEmpty { null },
                    at = if (j.has("t")) j.optLong("t") else null,
                )
            }
        } catch (_: Exception) { emptyList() }

        private fun doneOps(context: Context): List<String> =
            strArray(prefsOf(context).getString(PREFS_OPS_DONE_KEY, "[]"))

        private fun markOpDone(context: Context, id: String) {
            val list = doneOps(context).toMutableList()
            list.add(id)
            val keep = list.takeLast(OPS_DONE_KEEP)
            prefsOf(context).edit().putString(PREFS_OPS_DONE_KEY, JSONArray(keep).toString()).commit()
        }

        /**
         * 명령들을 순서대로 오늘(또는 누른 날짜) 파일에 반영한다. 이미 처리한 번호는 건너뛴다(재전송 중복 방지).
         * 폰 화면·알림·워치 어디서 온 조과든 같은 기록이 되도록 하는 공용 경로. 백그라운드 스레드에서 호출.
         */
        fun applyOps(context: Context, ops: List<CatchOp>): List<OpResult> {
            val now = System.currentTimeMillis()
            val needLoc = ops.any { it.op == OP_ADD && (it.at == null || now - it.at <= OP_LOCATION_MAX_AGE_MS) }
            val loc = if (needLoc) lastLocationBlocking(context) else null
            val species = loadSpecies(context)
            val out = ArrayList<OpResult>()
            for (o in ops) {
                synchronized(fileLock) {
                    if (o.id == null || o.id !in doneOps(context)) {
                        // 어종은 이름 우선(워치 대기 중 폰에서 어종 순서가 바뀌어도 맞게), 없으면 순번.
                        val sp = o.species?.takeIf { it in species } ?: species.getOrNull(o.index)
                        val changed = when (o.op) {
                            OP_ADD -> if (sp == null) false else {
                                val l = if (o.at == null || now - o.at <= OP_LOCATION_MAX_AGE_MS) loc else null
                                appendCatchToFile(context, sp, l?.first, l?.second, o.at)
                                true
                            }
                            OP_REMOVE -> if (sp == null || loadCount(context, sp) <= 0) false else {
                                removeLastCatchFromFile(context, sp); true
                            }
                            else -> { // reset
                                val had = loadCountsFromFile(context).values.any { it > 0 }
                                clearAllCatchesFromFile(context)
                                had
                            }
                        }
                        if (o.id != null) markOpDone(context, o.id)
                        out.add(OpResult(o, sp, changed))
                    }
                }
            }
            return out
        }

        /** 처리 결과의 마지막 변경 1건만 피드백(재전송으로 여러 건이 한꺼번에 와도 한 번만 소리). */
        fun playFeedback(fb: CatchFeedback, results: List<OpResult>) {
            val last = results.lastOrNull { it.changed } ?: return
            when (last.op.op) {
                OP_ADD -> last.species?.let { fb.onAdd(it) }
                OP_REMOVE -> fb.onRemove()
            }
        }

        fun start(context: Context, speciesJson: String) {
            val intent = Intent(context, CatchLogService::class.java)
                .apply { putExtra(EXTRA_SPECIES_LIST, speciesJson) }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, CatchLogService::class.java))
        }
    }

    private val io = Executors.newSingleThreadExecutor()

    // 조과 효과음·진동(세션 없는 워치 기록과 같은 소리). onCreate에서 생성, onDestroy에서 해제.
    private lateinit var feedback: CatchFeedback
    // onCreate에서 포그라운드 시작이 거부됐는지(이때 온 워치 명령은 세션 없는 경로로 처리).
    private var foregroundDenied = false
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile private var destroyed = false
    // 세션 중 워치 앱이 연결/해제되면 미디어 세션을 다시 맞춘다('워치 앱 연결 시 끄기').
    private val capabilityListener = CapabilityClient.OnCapabilityChangedListener { syncMediaButton() }

    // 블루투스 리모컨/이어폰 미디어 버튼 수신용 무음 세션.
    private var mediaButton: MediaButtonSession? = null

    // 알림 post 시각을 세션 동안 고정 — +1 갱신 때마다 현재 시각으로 찍히면
    // 알림창에서 맨 위로 재정렬되므로, 한 번 정해 유지해 위치를 보존한다.
    private val notifWhen = System.currentTimeMillis()

    // 날짜가 바뀌면(자정) 경로 기록처럼 세션을 종료한다.
    private val dateChangedReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            setActive(false)
            stopSelf()
        }
    }

    private fun prefs(): SharedPreferences = prefsOf(this)
    private fun setActive(active: Boolean) =
        prefs().edit().putBoolean(PREFS_ACTIVE_KEY, active).apply()
    private fun speciesList(): List<String> = loadSpecies(this)

    override fun onCreate() {
        super.onCreate()
        feedback = CatchFeedback(this)
        createNotificationChannel()
        // 서비스가 떠 있으면(=알림이 보이면) 활성으로 간주 → 메모화면 FAB 상태와 일치.
        setActive(true)
        try {
            // 초기 알림은 파일을 읽지 않는 가벼운 형태로 띄우고(메인 스레드 I/O 회피),
            // 곧바로 백그라운드에서 카운트를 읽어 갱신한다.
            val notif = buildNotification(null)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            } else {
                startForeground(NOTIFICATION_ID, notif)
            }
        } catch (e: SecurityException) {
            // 안드로이드가 포그라운드 시작을 거부(백그라운드 위치 제한 등) → 세션 없이 처리하고 종료.
            foregroundDenied = true
            setActive(false)
            stopSelf()
        }
        // 자정(날짜 변경) 시 자동 종료 — 경로 기록 서비스와 동일.
        val filter = IntentFilter(Intent.ACTION_DATE_CHANGED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(dateChangedReceiver, filter, RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(dateChangedReceiver, filter)
        }
        // 리모컨 미디어 버튼 수신(화면 꺼짐 포함).
        syncMediaButton()
        try {
            Wearable.getCapabilityClient(this).addListener(capabilityListener, WATCH_APP_CAPABILITY)
        } catch (_: Exception) {}
    }

    /**
     * 연동 사용 여부 + 매핑 존재 여부에 맞춰 무음 미디어 세션을 켜고 끈다.
     * 스위치가 꺼져 있거나 매핑이 하나도 없으면 세션을 띄우지 않는다 —
     * 리모컨을 안 쓰는 사용자의 이어폰 음악 버튼 제어권을 뺏지 않기 위함.
     */
    private fun syncMediaButton() {
        // 미디어 버튼만 연동(볼륨 후킹·다른 미디어 우선 기능 제거).
        val want = isBtEnabled(this) && loadKeyMap(this).isNotEmpty()
        if (!want || !isMediaOffWithWatch(this)) { applyMediaButton(want); return }
        // '워치 앱 연결 시 끄기'가 켜져 있으면 워치 연결을 확인한 뒤 결정(조회는 백그라운드).
        try {
            io.execute {
                val watch = watchAppConnected(this)
                android.util.Log.i("NakkdaWear", "미디어 세션: 워치 앱 연결=$watch → ${if (watch) "끔" else "켬"}")
                mainHandler.post { if (!destroyed) applyMediaButton(!watch) }
            }
        } catch (_: Exception) {}
    }

    private fun applyMediaButton(has: Boolean) {
        if (has && mediaButton == null) {
            mediaButton = MediaButtonSession(this, "nakkda_catch") { keyCode ->
                onRemoteKey(keyCode)
            }.also { it.start() }
        } else if (!has && mediaButton != null) {
            mediaButton?.stop()
            mediaButton = null
        }
    }

    /** 리모컨 키 → 매핑된 액션 실행(화면 꺼짐/백그라운드 경로). */
    private fun onRemoteKey(keyCode: Int) {
        val action = actionForKey(this, keyCode) ?: return
        if (action == ACTION_REM_LAST) { removeLastAnyCatch(); return }
        val idx = action.substringAfter(':', "").toIntOrNull() ?: return
        when {
            action.startsWith("add:") -> addCatch(idx)
            action.startsWith("rem:") -> removeCatch(idx)
        }
    }

    private fun sendCountsChanged() {
        try {
            sendBroadcast(Intent(ACTION_COUNTS_CHANGED).setPackage(packageName))
        } catch (_: Exception) {}
        pushCountToWatch()
    }

    /** 현재 어종별 조과 수를 Data Layer로 워치에 push(워치 화면 실시간 표시용). io 스레드에서 호출. */
    private fun pushCountToWatch() = pushStateToWatch(this)

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                setActive(false)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_ADD -> {
                addCatch(intent.getIntExtra(EXTRA_SPECIES_INDEX, -1))
                return START_STICKY
            }
            ACTION_REMOVE -> {
                removeCatch(intent.getIntExtra(EXTRA_SPECIES_INDEX, -1))
                return START_STICKY
            }
            ACTION_REMOVE_LAST -> {
                removeLastAnyCatch()
                return START_STICKY
            }
            ACTION_CLEAR_ALL -> {
                io.execute {
                    clearAllCatchesFromFile(this)
                    sendCountsChanged()
                    updateNotification()
                }
                return START_STICKY
            }
            ACTION_OPS -> {
                // 워치 조과 명령(구버전 단건·신버전 번호 묶음 공통). 세션이 꺼져 있었으면 이 명령으로 켜진 것.
                val ops = parseOps(intent.getStringExtra(EXTRA_OPS))
                val run = Runnable {
                    val results = applyOps(this, ops)
                    // 결과 숫자와 수신 확인(처리 번호)을 워치로 — 전부 중복이어도 보내 워치 대기열을 비우게 한다.
                    sendCountsChanged()
                    updateNotification()
                    playFeedback(feedback, results)
                }
                if (foregroundDenied) {
                    // 세션을 켜지 못했다 → 명령은 잃지 않도록 세션 없는 경로로 기록.
                    val app = applicationContext
                    Thread { app.recordWatchOpsWithoutSession(ops) }.start()
                    return START_NOT_STICKY
                }
                try { io.execute(run) } catch (_: Exception) {
                    val app = applicationContext
                    Thread { app.recordWatchOpsWithoutSession(ops) }.start()
                }
                return START_STICKY
            }
            ACTION_STOP_SOUND -> {
                feedback.stopPlayback() // 재생 중인 추임새/TTS만 중지
                return START_STICKY
            }
            ACTION_SYNC_BT -> {
                // 설정에서 연동 on/off가 바뀌면 세션을 즉시 반영(어종 목록은 건드리지 않음).
                syncMediaButton()
                return START_STICKY
            }
            else -> {
                val speciesJson = intent?.getStringExtra(EXTRA_SPECIES_LIST) ?: "[]"
                prefs().edit()
                    .putString(PREFS_SPECIES_KEY, speciesJson)
                    .putBoolean(PREFS_ACTIVE_KEY, true)
                    .apply()
                syncMediaButton()
                io.execute { updateNotification(); pushCountToWatch() }
                return START_STICKY
            }
        }
    }

    override fun onDestroy() {
        destroyed = true
        try { Wearable.getCapabilityClient(this).removeListener(capabilityListener) } catch (_: Exception) {}
        setActive(false)
        try { unregisterReceiver(dateChangedReceiver) } catch (_: Exception) {}
        mediaButton?.stop()
        mediaButton = null
        feedback.release()
        io.shutdown()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    /** +1: 현재 위치를 얻어 파일에 조과 항목을 추가하고 알림 갱신(모두 백그라운드). */
    private fun addCatch(index: Int) {
        val species = speciesList().getOrNull(index) ?: return
        io.execute {
            // 세션/무세션 경로가 동일하게 좌표를 담도록 공용 함수로 조회(io 스레드에서 동기).
            val loc = lastLocationBlocking(this)
            appendCatchToFile(this, species, loc?.first, loc?.second)
            // 조과 수를 먼저 반영(워치·알림 즉시 갱신) → 미디어는 그 다음에 재생.
            sendCountsChanged()
            updateNotification()
            // 음성 문구는 안내 모드에 따름(진동은 CatchFeedback 내부에서 별도 처리).
            feedback.onAdd(species)
        }
    }

    /** −1: 파일에서 해당 어종 마지막 항목 제거 + 알림 갱신(백그라운드). */
    private fun removeCatch(index: Int) {
        val species = speciesList().getOrNull(index) ?: return
        io.execute {
            val had = loadCount(this, species) > 0
            removeLastCatchFromFile(this, species)
            // 조과 수를 먼저 반영 → 미디어는 그 다음.
            sendCountsChanged()
            updateNotification()
            // 실제로 지워진 경우에만 삭제 피드백(멘트/오디오 / 진동).
            if (had) feedback.onRemove()
        }
    }

    /** 어종 무관: 가장 최근 조과 1건 제거 + 알림 갱신(백그라운드). */
    private fun removeLastAnyCatch() {
        io.execute {
            val had = loadCountsFromFile(this).values.any { it > 0 }
            removeLastAnyCatchFromFile(this)
            // 조과 수를 먼저 반영 → 미디어는 그 다음.
            sendCountsChanged()
            updateNotification()
            if (had) feedback.onRemove()
        }
    }

    // ── 알림 ───────────────────────────────────────────────
    /** 어종별 현재 집계(어종 인덱스 순). 파일 읽기이므로 백그라운드에서만 호출. */
    private fun currentCounts(): List<Int> {
        val counts = loadCountsFromFile(this)
        return speciesList().map { counts[it] ?: 0 }
    }

    private fun updateNotification() {
        val counts = currentCounts()
        (getSystemService(NOTIFICATION_SERVICE) as NotificationManager)
            .notify(NOTIFICATION_ID, buildNotification(counts))
        updateMediaDisplay(counts)
    }

    /** 미디어 카드(워치 등)에 현재 어종별 조과 수를 표시한다(세션이 미디어 세션일 때만). */
    private fun updateMediaDisplay(counts: List<Int>) {
        val mb = mediaButton ?: return
        val species = speciesList()
        val title = if (species.isEmpty()) {
            "조과 기록"
        } else {
            species.indices.joinToString(" · ") {
                "${species[it]} ${counts.getOrElse(it) { 0 }}"
            }
        }
        mb.updateMetadata(title, "낚.다")
    }

    /** counts=null이면 집계 미상(초기 알림) — 버튼에 수를 표시하지 않는다. */
    private fun buildRemote(counts: List<Int>?): RemoteViews {
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val species = speciesList()
        val rv = RemoteViews(packageName, R.layout.catch_notification)
        val btnIds = intArrayOf(R.id.catch_btn0, R.id.catch_btn1)
        for (i in btnIds.indices) {
            if (i < species.size) {
                rv.setViewVisibility(btnIds[i], View.VISIBLE)
                // 버튼에 "어종 +1"과 현재 누적 수를 함께 표시(본문 카운트줄 제거).
                val label = if (counts != null)
                    "${species[i]} +1\n${counts.getOrElse(i) { 0 }}마리"
                else "${species[i]} +1"
                rv.setTextViewText(btnIds[i], label)
                val addPi = PendingIntent.getService(
                    this, 100 + i,
                    Intent(this, CatchLogService::class.java).apply {
                        action = ACTION_ADD
                        putExtra(EXTRA_SPECIES_INDEX, i)
                    },
                    piFlags
                )
                rv.setOnClickPendingIntent(btnIds[i], addPi)
            } else {
                rv.setViewVisibility(btnIds[i], View.GONE)
            }
        }
        return rv
    }

    private fun buildNotification(counts: List<Int>?): Notification {
        val stopPi = PendingIntent.getService(
            this, 201,
            Intent(this, CatchLogService::class.java).apply { action = ACTION_STOP },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val openPi = PendingIntent.getActivity(
            this, 202,
            Intent(this, CatchCounterActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("조과 기록 중")
            .setSmallIcon(android.R.drawable.ic_menu_edit)
            .setOngoing(false).setSilent(true)
            .setOnlyAlertOnce(true)
            .setWhen(notifWhen).setShowWhen(false) // post 시각 고정 → 재정렬 방지
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setStyle(NotificationCompat.DecoratedCustomViewStyle())
            // 접힘·펼침 모두 동일: 버튼에 누적 수까지 표시하므로 펼칠 필요가 없다.
            .setCustomContentView(buildRemote(counts))
            .setCustomBigContentView(buildRemote(counts))
            .setContentIntent(openPi) // 본문 탭 → 큰 카운터 화면
            .setDeleteIntent(stopPi) // 스와이프로 닫으면 세션 중지
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            try { nm.deleteNotificationChannel(CHANNEL_ID_OLD) } catch (_: Exception) {}
            val channel = NotificationChannel(
                CHANNEL_ID, "조과 기록", NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "어획 기록 세션"
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
            }
            nm.createNotificationChannel(channel)
        }
    }
}
