package com.sgchoisg.nakkda

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.GestureDetector
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import com.google.android.gms.wearable.Wearable
import org.json.JSONArray
import kotlin.math.abs

/**
 * 잠금화면 위 조과 카운터 화면.
 * - 어종별 3자리 숫자판(6가지 스킨). 각 카운터를 좌/우로 쓸면 그 카운터의 스킨만 바뀐다(prefs 저장).
 * - 어종은 빈칸 제외(1개만 지정 시 1개, 둘 다면 2개). 카운트는 오늘 기록으로 시드됨.
 * - 방향: 가로=좌우 배열, 세로=상하 배열(회전 시 재생성으로 반영).
 * 기록 적재·알림 갱신은 CatchLogService(ADD/REMOVE)에 위임한다.
 */
class CatchCounterActivity : Activity() {

    private val styles = listOf("odometer", "clicker", "led", "neon", "nixie", "pill")

    private val species = ArrayList<String>()
    private val styleOf = ArrayList<String>() // 카운터별 스킨
    private val counts = ArrayList<Int>()
    private val digitCells = ArrayList<List<TextView>>()

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()
    private fun prefs() = getSharedPreferences(CatchLogService.PREFS_NAME, MODE_PRIVATE)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        // 엣지투엣지로 두고 아래에서 시스템 바 인셋만큼 패딩 → 가로모드에서도 내비바에 안 가림.
        WindowCompat.setDecorFitsSystemWindows(window, false)

        species.clear(); counts.clear(); digitCells.clear(); styleOf.clear()
        species.addAll(CatchLogService.loadSpecies(this))
        val saved = CatchLogService.loadStyles(this)
        val fileCounts = CatchLogService.loadCountsFromFile(this)
        for (i in species.indices) {
            counts.add(fileCounts[species[i]] ?: 0)
            val st = saved.getOrNull(i)
            styleOf.add(if (st != null && st in styles) st else "odometer")
        }

        setContentView(buildRoot())
        maybeNotifyWatchAvailable()
    }

    /**
     * 화면을 열 때 안내 토스트 1회: 숫자판 바꾸기(화면 공간을 차지하던 아래 문구 대신).
     * 워치가 연결돼 있으면 워치 안내를 같은 토스트 둘째 줄에 붙인다(토스트 두 개가 이어지지 않게).
     * 연결 확인은 시간이 걸려 토스트가 늦게 뜨므로, 지난번 확인 결과로 바로 띄우고 결과는 다음을 위해 저장.
     */
    private fun maybeNotifyWatchAvailable() {
        val watch = prefs().getBoolean(PREFS_WATCH_SEEN, false)
        showAppToast(
            if (watch) "← 좌우로 쓸어 숫자판 바꾸기 →\n⌚ 워치에서도 카운터 사용 가능"
            else "← 좌우로 쓸어 숫자판 바꾸기 →")
        try {
            Wearable.getNodeClient(this).connectedNodes.addOnSuccessListener { nodes ->
                prefs().edit().putBoolean(PREFS_WATCH_SEEN, nodes.isNotEmpty()).apply()
            }
        } catch (_: Exception) {}
    }

    /**
     * 앱의 다른 화면(Flutter showAppToast)과 같은 모양의 토스트(색만 밝게): 밝은 알약, 진한 글씨 13sp,
     * 위치는 어종 이름과 겹치지 않게(가로: 제목 줄 가운데, 세로: 제목 줄 바로 아래), 0.3초 페이드, 1.8초 표시. 시스템 토스트 대신.
     */
    private fun showAppToast(message: String) {
        val host = toastHost ?: return
        toastView?.let { host.removeView(it) }
        val tv = TextView(this).apply {
            text = message
            // 카운터 화면은 배경이 어두워 검정 토스트가 묻힌다 → 밝은 바탕·진한 글씨로 눈에 띄게.
            setTextColor(Color.parseColor("#0B1119"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            gravity = Gravity.CENTER
            setPadding(dp(16), dp(8), dp(16), dp(8))
            background = roundRect("#C0ECEFF1", dp(20)) // 밝은 회색 75% — 너무 하얗지 않게 배경이 살짝 비침
            alpha = 0f
            elevation = dp(6).toFloat()
        }
        toastView = tv
        host.post {
            val top = ViewCompat.getRootWindowInsets(host)
                ?.getInsets(WindowInsetsCompat.Type.systemBars())?.top ?: 0
            // 어종 이름과 겹치지 않게: 가로는 제목 줄(위 여백 16 + 높이 42) 가운데 빈 곳에 세로 가운데로,
            // 세로는 폭이 좁아 제목 글자와 겹치므로 제목 줄 바로 아래(4dp 띄움)에 둔다.
            val landscape = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
            tv.measure(View.MeasureSpec.makeMeasureSpec(host.width, View.MeasureSpec.AT_MOST),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
            val margin = if (landscape) top + dp(16) + (dp(42) - tv.measuredHeight) / 2
                else top + dp(16 + 42 + 4)
            host.addView(tv, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply { topMargin = margin.coerceAtLeast(top) })
            tv.animate().alpha(1f).setDuration(300).start()
            tv.postDelayed({
                tv.animate().alpha(0f).setDuration(300).withEndAction {
                    if (toastView === tv) toastView = null
                    host.removeView(tv)
                }.start()
            }, 1800)
        }
    }

    // 화면 버튼으로 보냈으나 아직 파일에 반영되는 중인 ± 연산 수.
    // 이 동안은 로컬값이 '진실'이고, 브로드캐스트가 나르는 '뒤처진 파일값'을 적용하지 않는다.
    // (기존 시간창 방식은 증가 연타의 하향 지연만 막고, 감소 연타의 상향 지연을 못 막아
    //  0→2→1→0처럼 숫자가 되튀는 문제가 있었다.)
    private var pendingOps = 0

    // −1 되돌리기(워치와 동일): 숫자는 바로 줄이고 삭제는 UNDO_MS 뒤에 보낸다. 그 안에 '되돌리기'면 취소.
    private val pendingRemoves = ArrayList<Int>()
    private val undoHandler = Handler(Looper.getMainLooper())
    private val flushRunnable = Runnable { flushRemoves() }
    private var undoView: View? = null
    // 토스트를 띄울 화면 최상위 틀과 지금 떠 있는 토스트.
    private var toastHost: FrameLayout? = null
    private var toastView: View? = null
    // 카운터별 숫자판 뷰 — 되돌리기 버튼을 두 숫자판 사이 가운데에 놓는 데 쓴다.
    private val dialViews = ArrayList<View>()
    // 세로 화면의 카운터 묶음(이름·숫자판·버튼) — 되돌리기를 위·아래 카운터 사이 빈 곳에 놓는 데 쓴다.
    private val unitViews = ArrayList<View>()

    // 집계 변경 브로드캐스트(서비스 발신). 서비스는 ADD/REMOVE 1건당 정확히 1번 보낸다.
    // 우리 연산이 전부 파일에 반영된 순간(pendingOps==0)에만 파일값으로 동기화해
    // 연타 중 중간값이 화면에 튀지 않게 한다. 외부(리모컨/알림) 변경은 바로 반영된다.
    private val countsReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (pendingOps > 0) {
                pendingOps--
                // 우리가 보낸 마지막 연산이 파일에 반영된 순간 동기화(외부 변경까지 포함).
                if (pendingOps == 0) applyFileCounts()
                return
            }
            applyFileCounts() // 외부에서 바뀐 경우
        }
    }

    /** 파일 집계를 읽어 모든 숫자판을 파일값으로 맞춘다. */
    private fun applyFileCounts() {
        val fileCounts = CatchLogService.loadCountsFromFile(this)
        for (i in species.indices) {
            // 되돌리기 대기 중인 −1은 아직 파일에 없으므로 화면에선 빼서 보여 준다.
            val waiting = pendingRemoves.count { it == i }
            counts[i] = ((fileCounts[species[i]] ?: 0) - waiting).coerceAtLeast(0)
            updateDigits(i)
        }
    }

    override fun onResume() {
        super.onResume()
        // 파일에서 최신 집계를 다시 읽어 동기화(네이티브가 즉시 MD를 수정하므로 이게 정답값).
        refreshCounts()
        val filter = IntentFilter(CatchLogService.ACTION_COUNTS_CHANGED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(countsReceiver, filter, RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(countsReceiver, filter)
        }
    }

    override fun onPause() {
        super.onPause()
        flushRemoves() // 화면을 벗어나면 미뤄 둔 −1을 바로 반영
        try { unregisterReceiver(countsReceiver) } catch (_: Exception) {}
    }

    /** 파일 집계를 다시 읽어 모든 숫자판을 갱신(재개 시 — 로컬 진실은 파일로 리셋). */
    private fun refreshCounts() {
        pendingOps = 0
        applyFileCounts()
    }

    /**
     * 화면이 떠 있을 때 매핑된 **비미디어 키**(볼륨 등)를 ±로 처리.
     * 미디어 키는 서비스의 MediaSession으로 라우팅되므로 여기서 받지 않는다(중복 방지).
     */
    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (!CatchLogService.isMediaKey(keyCode)) {
            val action = CatchLogService.actionForKey(this, keyCode)
            if (action == CatchLogService.ACTION_REM_LAST) {
                removeLastAny()
                return true
            }
            if (action != null) {
                val idx = action.substringAfter(':', "").toIntOrNull()
                if (idx != null && idx < species.size) {
                    change(idx, if (action.startsWith("add:")) +1 else -1)
                    return true
                }
            }
        }
        return super.onKeyDown(keyCode, event)
    }

    /** 회전 시 방향에 맞게 레이아웃을 다시 구성(가로=좌우/세로=상하). */
    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        pendingOps = 0
        val fileCounts = CatchLogService.loadCountsFromFile(this)
        for (i in species.indices) {
            counts[i] = ((fileCounts[species[i]] ?: 0) - pendingRemoves.count { it == i }).coerceAtLeast(0)
        }
        digitCells.clear()
        setContentView(buildRoot())
        showUndo(pendingRemoves.isNotEmpty())
    }

    // ── 스와이프로 스킨 순환(카운터별) ──────────────────────
    private fun saveStyles() {
        val arr = JSONArray(); for (s in styleOf) arr.put(s)
        prefs().edit().putString(CatchLogService.PREFS_STYLES_KEY, arr.toString()).apply()
    }

    private fun cycleStyle(index: Int, forward: Boolean) {
        val i = styles.indexOf(styleOf[index])
        styleOf[index] = styles[((i + if (forward) 1 else -1) + styles.size) % styles.size]
        saveStyles()
        recreate()
    }

    private fun unitSwipeDetector(index: Int): GestureDetector =
        GestureDetector(this, object : GestureDetector.SimpleOnGestureListener() {
            override fun onDown(e: MotionEvent) = true
            // 버튼이 아닌 카운터 영역(이름·숫자판)을 탭하면 재생 중인 추임새/TTS 중지.
            override fun onSingleTapUp(e: MotionEvent): Boolean {
                stopSound()
                return true
            }
            override fun onFling(
                e1: MotionEvent?, e2: MotionEvent, vx: Float, vy: Float
            ): Boolean {
                val dx = e2.x - (e1?.x ?: e2.x)
                if (abs(dx) > dp(50) && abs(dx) > abs(e2.y - (e1?.y ?: e2.y))) {
                    cycleStyle(index, dx < 0) // 왼쪽으로 쓸면 다음 스킨
                    return true
                }
                return false
            }
        })

    /** 재생 중인 추임새/TTS 효과음을 중지(버튼 아닌 곳 탭 시). 세션·카운트는 그대로. */
    private fun stopSound() {
        try {
            startService(Intent(this, CatchLogService::class.java).apply {
                action = CatchLogService.ACTION_STOP_SOUND
            })
        } catch (_: Exception) {}
    }

    // ── 레이아웃 ───────────────────────────────────────────
    private fun buildRoot(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.parseColor("#0B1119"))
        }
        // 빈 배경(버튼·카운터가 아닌 영역) 탭 → 재생 중인 추임새/TTS 중지.
        val bgTap = GestureDetector(this, object : GestureDetector.SimpleOnGestureListener() {
            // onDown에서 true를 반환해야 이후 UP 이벤트가 전달되어 onSingleTapUp이 호출된다.
            override fun onDown(e: MotionEvent) = true
            override fun onSingleTapUp(e: MotionEvent): Boolean { stopSound(); return true }
        })
        @Suppress("ClickableViewAccessibility")
        root.setOnTouchListener { _, e -> bgTap.onTouchEvent(e) }
        // 시스템 바(상태/내비) 인셋만큼 패딩을 더해 어떤 방향에서도 가리지 않게 한다.
        ViewCompat.setOnApplyWindowInsetsListener(root) { v, insets ->
            val b = insets.getInsets(WindowInsetsCompat.Type.systemBars())
            v.setPadding(dp(16) + b.left, dp(16) + b.top, dp(16) + b.right, dp(12) + b.bottom)
            insets
        }
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        header.addView(TextView(this).apply {
            text = "조과 기록"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 20f)
            typeface = Typeface.DEFAULT_BOLD
        }, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        // 카메라로 이동(후면·독립 모드) + 닫기 — 통일된 원형 아이콘 버튼.
        header.addView(headerIconButton(R.drawable.ic_camera) { openCamera() },
            LinearLayout.LayoutParams(dp(42), dp(42)).apply { marginEnd = dp(8) })
        header.addView(headerIconButton(R.drawable.ic_close) { finish() },
            LinearLayout.LayoutParams(dp(42), dp(42)))
        root.addView(header)

        if (species.isEmpty()) {
            root.addView(TextView(this).apply {
                text = "기록할 어종이 없습니다\n설정 > 조과 기록 어종에서 지정하세요"
                setTextColor(Color.parseColor("#B0BEC5"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
                gravity = Gravity.CENTER
                setPadding(0, dp(40), 0, 0)
            })
            return root
        }

        val landscape =
            resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        val box = LinearLayout(this).apply {
            orientation = if (landscape) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
            gravity = Gravity.CENTER
        }
        for (i in species.indices) {
            // 칸을 균등 분할하고, 카운터가 칸보다 크면(큰 글꼴·작은 화면·화면 분할) 칸에 맞게 축소.
            val lp = if (landscape)
                LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f)
            else
                LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f)
            box.addView(buildUnit(i, landscape), lp)
        }
        root.addView(box,
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))

        // −1 되돌리기: 화면 정중앙의 둥근 버튼(워치와 같은 위치). −1 직후 3초 동안만 보인다.
        val frame = FrameLayout(this)
        toastHost = frame
        frame.addView(root, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        undoView = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#EE37474F"))
                setStroke(dp(2), Color.parseColor("#88FFFFFF"))
            }
            elevation = dp(8).toFloat()
            visibility = View.GONE
            isClickable = true
            setOnClickListener {
                performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                undoRemoves()
            }
            addView(TextView(this@CatchCounterActivity).apply {
                text = "↶"
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 26f)
                typeface = Typeface.DEFAULT_BOLD
                gravity = Gravity.CENTER
                includeFontPadding = false
            })
            addView(TextView(this@CatchCounterActivity).apply {
                text = "되돌리기"
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                gravity = Gravity.CENTER
                includeFontPadding = false
            })
        }
        frame.addView(undoView, FrameLayout.LayoutParams(dp(76), dp(76), Gravity.CENTER))
        return frame
    }

    /** 어종 1개 단위: 이름 + 숫자판 + [−][+]. 이 영역을 좌/우로 쓸면 이 카운터의 스킨만 바뀜. */
    /** 카메라(후면·일반)로 이동. 카운터는 스택에 남아, 카메라를 닫으면 자연히 복귀한다. */
    private fun openCamera() {
        try {
            startActivity(android.content.Intent(this, CameraLockActivity::class.java))
        } catch (_: Exception) {}
    }

    /**
     * 카운터 1개. 세로 화면: 이름 → 숫자판 → [−][+] (넘치면 칸에 맞게 축소).
     * 가로 화면: 이름은 칸 맨 위(두 어종 이름이 같은 줄), 그 아래 남은 공간 가운데에 숫자판과
     * +(위)/−(아래) 버튼 묶음. 좌우 대칭 — 왼쪽 카운터는 버튼이 숫자판 왼쪽, 오른쪽 카운터는 오른쪽.
     * 버튼 묶음은 숫자판 기준으로 세로 가운데 정렬.
     */
    private fun buildUnit(index: Int, landscape: Boolean): View {
        val gd = unitSwipeDetector(index)
        val swipe = View.OnTouchListener { _, e -> gd.onTouchEvent(e) }
        val name = TextView(this).apply {
            text = species[index]
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f)
            gravity = Gravity.CENTER
            setPadding(0, 0, 0, dp(10))
        }
        val digitsStr = String.format("%03d", counts[index].coerceIn(0, 999))
        val cells = ArrayList<TextView>()
        val digits = buildDigits(styleOf[index], digitsStr, cells)
        while (dialViews.size <= index) dialViews.add(digits)
        dialViews[index] = digits
        while (digitCells.size <= index) digitCells.add(emptyList())
        digitCells[index] = cells

        val minus = circleButton("−", "#37475A", "#263241") { change(index, -1) }
        val plus = circleButton("+", "#D8673F", "#A6401F") { change(index, +1) }
        val controls = LinearLayout(this).apply { gravity = Gravity.CENTER }
        // 버튼은 항상 정사각(= 정원)으로 고정 — 회전 시 부모 제약에 눌려 타원이 되지 않게.
        if (!landscape) {
            controls.orientation = LinearLayout.HORIZONTAL
            controls.setPadding(0, dp(16), 0, 0)
            controls.addView(minus, LinearLayout.LayoutParams(dp(76), dp(76)))
            controls.addView(View(this), LinearLayout.LayoutParams(dp(22), dp(1)))
            controls.addView(plus, LinearLayout.LayoutParams(dp(76), dp(76)))
            val unit = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                setPadding(dp(8), dp(14), dp(8), dp(14))
                @Suppress("ClickableViewAccessibility")
                setOnTouchListener(swipe)
            }
            unit.addView(name)
            unit.addView(digits)
            unit.addView(controls)
            while (unitViews.size <= index) unitViews.add(unit)
            unitViews[index] = unit
            return FitLayout(this).apply { addView(unit) }
        }

        controls.orientation = LinearLayout.VERTICAL
        controls.addView(plus, LinearLayout.LayoutParams(dp(76), dp(76)))
        controls.addView(View(this), LinearLayout.LayoutParams(dp(1), dp(12)))
        controls.addView(minus, LinearLayout.LayoutParams(dp(76), dp(76)))
        // 왼쪽 카운터(2개 중 첫째)는 버튼을 숫자판 왼쪽에 — 화면 바깥쪽에 버튼이 오도록 좌우 대칭.
        val buttonsLeft = species.size > 1 && index == 0
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            @Suppress("ClickableViewAccessibility")
            setOnTouchListener(swipe)
        }
        val gap = LinearLayout.LayoutParams(dp(16), dp(1))
        if (buttonsLeft) {
            row.addView(controls); row.addView(View(this), gap); row.addView(digits)
        } else {
            row.addView(digits); row.addView(View(this), gap); row.addView(controls)
        }
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(8), dp(4), dp(8), dp(8))
            @Suppress("ClickableViewAccessibility")
            setOnTouchListener(swipe)
        }
        column.addView(name)
        column.addView(FitLayout(this).apply { addView(row) }, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
        // 어종 이름을 숫자판 가운데 위에 맞춘다(버튼 폭은 빼고). 배치가 끝난 뒤 숫자판의 실제 화면 위치로
        // 계산하므로 칸에 맞춰 축소된 경우에도 정확하다.
        digits.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            val d = IntArray(2).also { digits.getLocationOnScreen(it) }
            val n = IntArray(2).also { name.getLocationOnScreen(it) }
            val dialCenter = d[0] + digits.width * digits.scaleX * (row.scaleX) / 2f
            val nameCenter = n[0] - name.translationX + name.width / 2f
            name.translationX = dialCenter - nameCenter
        }
        return column
    }

    // ── 숫자판(스킨별) ─────────────────────────────────────
    private fun buildDigits(style: String, digits: String, out: ArrayList<TextView>): View {
        if (style == "clicker") return buildClicker(digits, out)
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        when (style) {
            "led" -> row.background = roundRect("#140707", dp(10)).also { row.setPadding(dp(14), dp(12), dp(14), dp(12)) }
            "neon" -> row.background = roundRect("#090D13", dp(12)).also { row.setPadding(dp(16), dp(14), dp(16), dp(14)) }
            "nixie" -> row.background = roundRect("#0D0906", dp(12)).also { row.setPadding(dp(8), dp(10), dp(8), dp(10)) }
        }
        for (c in digits) {
            val tv = makeCell(style, c.toString())
            out.add(tv)
            row.addView(tv, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT)
                .apply { marginStart = dp(3); marginEnd = dp(3) })
        }
        return row
    }

    private fun makeCell(style: String, ch: String): TextView {
        val tv = TextView(this).apply {
            text = ch
            gravity = Gravity.CENTER
            setPadding(dp(6), dp(2), dp(6), dp(2))
        }
        val condensed = Typeface.create("sans-serif-condensed", Typeface.BOLD)
        val mono = Typeface.MONOSPACE
        when (style) {
            "odometer" -> {
                tv.setTextColor(Color.parseColor("#F6F4EF"))
                tv.typeface = condensed
                tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 34f)
                tv.width = dp(44); tv.height = dp(64)
                tv.background = GradientDrawable(
                    GradientDrawable.Orientation.TOP_BOTTOM,
                    intArrayOf(Color.parseColor("#2A2A2A"), Color.parseColor("#050505"),
                        Color.parseColor("#1D1D1D"), Color.parseColor("#000000"))
                ).apply { cornerRadius = dp(5).toFloat() }
            }
            "led" -> {
                tv.setTextColor(Color.parseColor("#FF382E"))
                tv.typeface = mono
                tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 40f)
                tv.setShadowLayer(dp(10).toFloat(), 0f, 0f, Color.parseColor("#FF382E"))
            }
            "neon" -> {
                tv.setTextColor(Color.parseColor("#EAFCFF"))
                tv.typeface = mono
                tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 40f)
                tv.setShadowLayer(dp(16).toFloat(), 0f, 0f, Color.parseColor("#43E8FF"))
            }
            "nixie" -> {
                tv.setTextColor(Color.parseColor("#FF932A"))
                tv.typeface = mono
                tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 38f)
                tv.setShadowLayer(dp(14).toFloat(), 0f, 0f, Color.parseColor("#FF7A1A"))
                tv.width = dp(46); tv.height = dp(66)
                tv.background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dp(16).toFloat()
                    setColor(Color.parseColor("#1A120A"))
                    setStroke(dp(1), Color.parseColor("#4DFFB478"))
                }
            }
            "pill" -> {
                tv.setTextColor(Color.WHITE)
                tv.typeface = Typeface.create("sans-serif", Typeface.BOLD)
                tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 30f)
                tv.width = dp(48); tv.height = dp(64)
                tv.background = GradientDrawable(
                    GradientDrawable.Orientation.TL_BR,
                    intArrayOf(Color.parseColor("#C75B39"), Color.parseColor("#9C3F22"))
                ).apply { cornerRadius = dp(14).toFloat() }
            }
            else -> {
                tv.setTextColor(Color.WHITE)
                tv.typeface = mono
                tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 38f)
            }
        }
        return tv
    }

    /** 탈리 클리커: 크롬 원형 케이스 안의 작은 숫자창. */
    private fun buildClicker(digits: String, out: ArrayList<TextView>): View {
        val casing = FrameLayout(this).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                gradientType = GradientDrawable.RADIAL_GRADIENT
                gradientRadius = dp(90).toFloat()
                colors = intArrayOf(
                    Color.parseColor("#FBFBFB"), Color.parseColor("#C9CCD1"),
                    Color.parseColor("#8A9099"), Color.parseColor("#6A7078"))
            }
        }
        val window = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(dp(8), dp(6), dp(8), dp(6))
            background = roundRect("#F4F3EE", dp(7))
        }
        for (c in digits) {
            val tv = TextView(this).apply {
                text = c.toString()
                gravity = Gravity.CENTER
                setTextColor(Color.parseColor("#1A1A1A"))
                typeface = Typeface.create("sans-serif-condensed", Typeface.BOLD)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 30f)
                width = dp(26)
            }
            out.add(tv)
            window.addView(tv)
        }
        casing.addView(window, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT,
            FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        val wrap = FrameLayout(this)
        wrap.addView(casing, FrameLayout.LayoutParams(dp(150), dp(150), Gravity.CENTER))
        return wrap
    }

    private fun roundRect(color: String, radius: Int): GradientDrawable =
        GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = radius.toFloat()
            setColor(Color.parseColor(color))
        }

    // ── 동작 ───────────────────────────────────────────────
    private fun updateDigits(index: Int) {
        val cells = digitCells.getOrNull(index) ?: return
        val s = String.format("%03d", counts[index].coerceIn(0, 999))
        for (j in cells.indices) cells[j].text = s[j].toString()
    }

    private fun change(index: Int, delta: Int) {
        if (delta < 0 && counts[index] <= 0) return
        counts[index] = (counts[index] + delta).coerceIn(0, 999)
        updateDigits(index)
        if (delta < 0) {
            // −1은 바로 보내지 않고 UNDO_MS 동안 되돌리기를 기다린다.
            pendingRemoves.add(index)
            showUndo(true)
            undoHandler.removeCallbacks(flushRunnable)
            undoHandler.postDelayed(flushRunnable, UNDO_MS)
            return
        }
        // 미뤄 둔 −1을 먼저 보내야 서비스가 '이번 +1'이 아니라 원래 지우려던 기록을 지운다.
        flushRemoves()
        send(index, delta)
    }

    /** ± 명령을 서비스로 보낸다(브로드캐스트가 돌아올 때까지 로컬값 신뢰). */
    private fun send(index: Int, delta: Int) {
        val action = if (delta > 0) CatchLogService.ACTION_ADD else CatchLogService.ACTION_REMOVE
        try {
            startService(Intent(this, CatchLogService::class.java).apply {
                this.action = action
                putExtra(CatchLogService.EXTRA_SPECIES_INDEX, index)
            })
            pendingOps++ // 이 연산의 브로드캐스트가 돌아올 때까지 로컬값을 신뢰
        } catch (_: Exception) {}
    }

    /** 미뤄 둔 −1을 서비스로 보낸다(시간 만료·+1·화면 벗어남). */
    private fun flushRemoves() {
        undoHandler.removeCallbacks(flushRunnable)
        if (pendingRemoves.isEmpty()) return
        val list = ArrayList(pendingRemoves)
        pendingRemoves.clear()
        showUndo(false)
        for (i in list) send(i, -1)
    }

    /** 되돌리기: 아무것도 지우지 않고 숫자만 원래대로. */
    private fun undoRemoves() {
        undoHandler.removeCallbacks(flushRunnable)
        for (i in pendingRemoves) {
            counts[i] = (counts[i] + 1).coerceAtMost(999)
            updateDigits(i)
        }
        pendingRemoves.clear()
        showUndo(false)
    }

    private fun showUndo(show: Boolean) {
        val v = undoView ?: return
        // 회전 직후처럼 아직 배치 전이면 위치가 틀리므로 배치가 끝난 뒤 한 번 더 맞춘다.
        if (show) { placeUndo(v); v.post { placeUndo(v) } }
        v.visibility = if (show) View.VISIBLE else View.GONE
    }

    /**
     * 되돌리기 버튼을 두 숫자판 중심의 가운데에 둔다 — 가로면 두 숫자판 사이, 세로면 위·아래 카운터 사이.
     * (화면 정중앙은 가로에서 내비게이션 바·이름 줄 때문에 숫자판과 겹칠 수 있다.) 어종이 1개면 화면 가운데.
     */
    private fun placeUndo(v: View) {
        v.translationX = 0f
        v.translationY = 0f
        if (dialViews.size < 2) return
        val parent = v.parent as? View ?: return
        val p = IntArray(2).also { parent.getLocationOnScreen(it) }
        fun center(d: View): Pair<Float, Float> {
            val loc = IntArray(2).also { d.getLocationOnScreen(it) }
            val sx = (d.parent as? View)?.scaleX ?: 1f // 칸에 맞춰 축소된 경우
            return loc[0] + d.width * sx / 2f to loc[1] + d.height * sx / 2f
        }
        val (ax, ay) = center(dialViews[0])
        val (bx, by) = center(dialViews[1])
        var cy = (ay + by) / 2f
        // 세로: 숫자판 중심 사이에 두면 위 카운터의 버튼과 겹칠 수 있어,
        // 위 카운터 아래끝과 아래 카운터 위끝 사이(빈 곳)의 가운데에 둔다.
        val portrait = resources.configuration.orientation != Configuration.ORIENTATION_LANDSCAPE
        if (portrait && unitViews.size >= 2) {
            val top = IntArray(2).also { unitViews[0].getLocationOnScreen(it) }
            val bottom = IntArray(2).also { unitViews[1].getLocationOnScreen(it) }
            val endOfFirst = top[1] + unitViews[0].height * unitViews[0].scaleY
            cy = (endOfFirst + bottom[1]) / 2f
        }
        v.translationX = (ax + bx) / 2f - p[0] - parent.width / 2f
        v.translationY = cy - p[1] - parent.height / 2f
    }

    /**
     * 어종 무관 '최근 1개 삭제'(리모컨 키). 어느 카운터가 줄지 미리 알 수 없어
     * 서비스에 위임하고, 집계 변경 브로드캐스트로 화면을 갱신한다.
     */
    private fun removeLastAny() {
        try {
            startService(Intent(this, CatchLogService::class.java).apply {
                action = CatchLogService.ACTION_REMOVE_LAST
            })
        } catch (_: Exception) {}
    }

    // ── 버튼 ───────────────────────────────────────────────
    /**
     * 원형 +/− 버튼: 위→아래 그라데이션 + 흰 글리프.
     * 크기는 호출측 LayoutParams(정사각)로 고정하고, 탭 시 클릭 효과(리플·수축·햅틱)를 준다.
     */
    private fun circleButton(glyph: String, top: String, bottom: String, onClick: () -> Unit): TextView =
        TextView(this).apply {
            text = glyph
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 34f)
            typeface = Typeface.DEFAULT_BOLD
            background = GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(Color.parseColor(top), Color.parseColor(bottom))
            ).apply {
                shape = GradientDrawable.OVAL
                setStroke(dp(1), Color.parseColor("#33FFFFFF"))
            }
            // 눌림 리플(원형 마스크로 버튼 밖으로 안 번지게).
            foreground = RippleDrawable(
                ColorStateList.valueOf(Color.parseColor("#66FFFFFF")),
                null,
                GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(Color.WHITE) })
            isClickable = true
            isFocusable = true
            setOnClickListener {
                performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                onClick()
            }
            // 눌렀다 뗄 때 살짝 수축하는 '클릭' 모션(클릭 처리는 그대로 진행).
            @Suppress("ClickableViewAccessibility")
            setOnTouchListener { v, e ->
                when (e.action) {
                    MotionEvent.ACTION_DOWN ->
                        v.animate().scaleX(0.9f).scaleY(0.9f).setDuration(60).start()
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
                        v.animate().scaleX(1f).scaleY(1f).setDuration(90).start()
                }
                false
            }
        }

    /** 헤더용 원형 아이콘 버튼(닫기·카메라 통일 스타일): 어두운 원 + 흰 벡터 아이콘. */
    private fun headerIconButton(iconRes: Int, onClick: () -> Unit): ImageButton =
        ImageButton(this).apply {
            setImageResource(iconRes)
            imageTintList = ColorStateList.valueOf(Color.WHITE)
            scaleType = ImageView.ScaleType.CENTER_INSIDE
            setPadding(dp(10), dp(10), dp(10), dp(10))
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#1E2A38"))
                setStroke(dp(1), Color.parseColor("#33FFFFFF"))
            }
            foreground = RippleDrawable(
                ColorStateList.valueOf(Color.parseColor("#55FFFFFF")),
                null,
                GradientDrawable().apply {
                    shape = GradientDrawable.OVAL; setColor(Color.WHITE)
                })
            setOnClickListener { onClick() }
        }

    companion object {
        private const val UNDO_MS = 3_000L // −1 되돌리기 가능 시간(워치와 동일)
        private const val PREFS_WATCH_SEEN = "counter_watch_seen" // 지난번 화면 열 때 워치 연결 여부
    }
}

/**
 * 자식(카운터 1개)을 원래 크기로 재 보고, 칸보다 크면 비율을 유지한 채 칸에 맞게 줄여 가운데 둔다.
 * 평소엔 원래 크기(축소 없음). 큰 글꼴 설정·작은 화면·화면 분할에서 버튼이 잘리지 않게 하는 안전장치.
 */
private class FitLayout(context: Context) : FrameLayout(context) {
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = MeasureSpec.getSize(heightMeasureSpec)
        val child = getChildAt(0)
        if (child != null) {
            val free = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
            child.measure(free, free)
            val cw = child.measuredWidth
            val ch = child.measuredHeight
            val scale = minOf(1f,
                if (cw > 0 && w > 0) w.toFloat() / cw else 1f,
                if (ch > 0 && h > 0) h.toFloat() / ch else 1f)
            child.scaleX = scale
            child.scaleY = scale
        }
        setMeasuredDimension(w, h)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val child = getChildAt(0) ?: return
        val cw = child.measuredWidth
        val ch = child.measuredHeight
        val left = (width - cw) / 2
        val top = (height - ch) / 2
        child.layout(left, top, left + cw, top + ch)
        child.pivotX = cw / 2f
        child.pivotY = ch / 2f
    }
}
