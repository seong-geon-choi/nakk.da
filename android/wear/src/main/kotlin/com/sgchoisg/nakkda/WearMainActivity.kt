package com.sgchoisg.nakkda

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.VibrationEffect
import org.json.JSONArray
import org.json.JSONObject
import android.os.Vibrator
import android.os.VibratorManager
import android.view.PixelCopy
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.app.NotificationCompat
import androidx.wear.ongoing.OngoingActivity
import androidx.wear.ongoing.Status
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerDefaults
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.ExperimentalAnimationApi
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.foundation.Image
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.input.rotary.onRotaryScrollEvent
import androidx.compose.ui.layout.boundsInParent
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import com.google.android.gms.wearable.DataClient
import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataMap
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.MessageClient
import com.google.android.gms.wearable.Wearable
import androidx.wear.ambient.AmbientLifecycleObserver
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.ByteArrayOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.cos

/** 좌/우 영역 배경색 팔레트(16색). 영역을 길게 누르면 그리드 피커에서 선택. */
private val PALETTE = listOf(
    Color(0xFF1565C0), // 0 파랑
    Color(0xFF1E88E5), // 1 하늘
    Color(0xFF00838F), // 2 청록
    Color(0xFF00897B), // 3 틸
    Color(0xFF2E7D32), // 4 초록
    Color(0xFF7CB342), // 5 연두
    Color(0xFFF9A825), // 6 노랑
    Color(0xFFEF6C00), // 7 주황
    Color(0xFFD84315), // 8 진주황
    Color(0xFFC62828), // 9 빨강
    Color(0xFFAD1457), // 10 분홍
    Color(0xFF6A1B9A), // 11 보라
    Color(0xFF4527A0), // 12 진보라
    Color(0xFF455A64), // 13 청회색
    Color(0xFF37474F), // 14 진회색
    Color(0xFF263238), // 15 먹색
)

/** 워치 색상 피커에 보이는 12색(PALETTE 인덱스). 원형 화면에 48dp 칸(WO-V2)으로 넣으려 16→12.
 *  폰과 색 번호를 맞추려 PALETTE(16색)는 그대로 — 폰에서 고른 다른 색도 그대로 표시된다. */
private val PICKER_IDX = listOf(0, 2, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14)

/**
 * 조과 카운터 워치 — 어종별 좌/우 분할 표시 + 탭 카운트.
 * - 각 영역 위쪽 탭=+1, 아래쪽 탭=−1 (해당 어종). 길게 누르면 그 영역 색상 순환.
 * - 화면 정중앙 탭 → 폰의 재생 중 추임새/TTS 중지.
 * - 어종 1개면 화면 전체를 하나의 카운터로 구성.
 * 데이터: 폰이 /nakkda/count/state 로 names[]·counts[] push → 실시간 표시.
 */
class WearMainActivity : ComponentActivity() {

    private val messageClient by lazy { Wearable.getMessageClient(this) }
    private val dataClient by lazy { Wearable.getDataClient(this) }
    private lateinit var prefs: SharedPreferences

    private var names by mutableStateOf<List<String>>(emptyList())
    private var counts by mutableStateOf<List<Int>>(emptyList())
    private var colorIdx by mutableStateOf(intArrayOf(0, 4))
    // 그래프 페이지용(시간당 조과 + 조위) — 폰이 /nakkda/chart/state로 push.
    private var chartNames by mutableStateOf<List<String>>(emptyList())
    private var chartHours by mutableStateOf<List<IntArray>>(emptyList())
    private var tideMins by mutableStateOf<List<Int>>(emptyList())
    private var tideLevels by mutableStateOf<List<Int>>(emptyList())
    // 카메라 페이지에서 '실행'을 눌러 폰 카메라를 연 상태(셔터 UI 노출). 페이지 이탈 시 false.
    private var cameraLaunched by mutableStateOf(false)
    // 앰비언트(화면 꺼짐) 상태 — true면 저전력 AoD만 표시하고 앱은 활성으로 유지(워치페이스로
    // 안 돌아감). 화면이 다시 켜지면 그대로 카운터 화면이 유지된다.
    private var ambient by mutableStateOf(false)
    // 유사 AOD 표시 상태 — true면 어두운 오버레이(AmbientOverlay)로 카운트만 희미하게.
    private var dimmed by mutableStateOf(false)
    // 폰에서 관리하는 워치 설정(/nakkda/settings). 값은 prefs에 저장돼 오프라인에도 유지.
    private var brightOn = DEF_BRIGHT_ON      // 켜짐 밝기 %(0=시스템 밝기 따름)
    private var dimLevel = DEF_DIM_LEVEL      // 어두울 때 밝기 %
    private var dimIdleSec = DEF_DIM_IDLE_SEC // 어둡게 되기까지 초(0=어둡게 안 함)
    private var keepOn = false                // 화면 항상 켜두기(기본 끔 — 배터리)
    private var vibrate = false               // 카운트 시 진동
    // 요약 화면(AmbientOverlay) 시계·마지막 조과 경과 시간 표시.
    private var showClock by mutableStateOf(true)
    private var showElapsed by mutableStateOf(true)
    // 절전 색상: 카운터 배경을 어둡게(OLED는 밝은 면적만큼 전력 소모).
    private var ecoColors by mutableStateOf(false)
    // 마지막 조과 시각(epoch ms, 0=없음/모름). 폰이 오늘 메모 기준으로 push, +1은 즉시 반영.
    private var lastCatchAt by mutableStateOf(0L)
    // 요약 화면 표시용 현재 시각 — 1분마다(앰비언트에선 onUpdateAmbient로) 갱신.
    private var clockNow by mutableStateOf(System.currentTimeMillis())

    private val ambientObserver by lazy {
        AmbientLifecycleObserver(
            this,
            object : AmbientLifecycleObserver.AmbientLifecycleCallback {
                override fun onEnterAmbient(
                    ambientDetails: AmbientLifecycleObserver.AmbientDetails
                ) {
                    ambient = true
                }

                override fun onExitAmbient() {
                    ambient = false
                }

                // 앰비언트 중엔 코루틴 타이머가 멈출 수 있어 시스템의 1분 갱신 신호로 시계를 맞춘다.
                override fun onUpdateAmbient() {
                    clockNow = System.currentTimeMillis()
                }
            },
        )
    }
    // 플립 애니메이션 여부 — 연타(짧은 간격)면 스냅(false), 단독 조작이면 플립(true).
    private var animateFlip by mutableStateOf(false)
    // 색상 그리드 피커가 열린 영역(null=닫힘, 0=좌, 1=우).
    private var pickerSide by mutableStateOf<Int?>(null)
    // 중앙 길게 누르기 메뉴(카운터 캡처 / 카운터 초기화 / 낚시 종료) + 초기화 확인 단계.
    private var menuOpen by mutableStateOf(false)
    private var confirmReset by mutableStateOf(false)
    // 메뉴에 '카운터 초기화'를 보일지(카운터=보임, 그래프=캡처만).
    private var menuAllowReset by mutableStateOf(true)
    // 짧은 안내 문구(저장·초기화 결과). 잠시 뒤 자동으로 사라짐.
    private var toast by mutableStateOf<String?>(null)
    // −1 되돌리기: 3초 동안 삭제를 미뤄 두는 어종 인덱스들(실수 −1이면 원래 기록·시각 보존).
    private var pendingRemoves by mutableStateOf(listOf<Int>())
    private val removeRunnable = Runnable { flushRemoves() }
    // 다른 페이지로 이동 요청(예: 폰 카메라 닫힘 → 카운터). Compose에서 처리 후 null로.
    private var pageRequest by mutableStateOf<Int?>(null)
    // 폰 카메라 미리보기 최신 프레임(폰이 초당 약 4장 JPEG로 보냄). null=아직 없음.
    private var previewFrame by mutableStateOf<ImageBitmap?>(null)
    // 폰 카메라 상태(폰이 /nakkda/camera/state로 알림): 동영상 모드·녹화 중·모드 전환 중.
    private var camVideo by mutableStateOf(false)
    private var camRecording by mutableStateOf(false)
    private var camBusy by mutableStateOf(false)
    private var camBlackbox by mutableStateOf(false) // 폰 동영상 모드가 블랙박스(녹화 중 탭=저장)
    private var recStartAt by mutableStateOf(0L) // 녹화 시작(elapsedRealtime) — 경과 시간 표시용
    // 카메라 설정(폰 워치 설정): 미리보기 표시·화면 켜짐 유지(초)·녹화 중 벗어날 때(0=정지·저장, 1=계속).
    private var camPreview by mutableStateOf(true)
    private var camKeepSec = 120
    private var recLeave = 0
    // 손목 제스처로 녹화 시작/정지(폰 설정 rec_gesture: 0=끔, 1=두 번 비틀기, 2=두 번 털기).
    private val wristGesture by lazy { WristGesture(this) { onWristGesture() } }
    private var curPage = 1 // 현재 페이지(제스처 녹화 정지 시 카메라 페이지인지 판단)
    // 카메라 미리보기 중 화면 켜둠 상한(조작 없으면 2분 뒤 해제 → 화면 꺼지면 미리보기도 멈춤).
    private val cameraIdleRunnable = Runnable { applyKeepOn() }
    private val messageListener = MessageClient.OnMessageReceivedListener { ev ->
        when (ev.path) {
            PATH_CAMERA_FRAME -> {
                val bmp = try { BitmapFactory.decodeByteArray(ev.data, 0, ev.data.size) } catch (_: Exception) { null }
                if (bmp != null) runOnUiThread { if (cameraLaunched) previewFrame = bmp.asImageBitmap() }
            }
            PATH_CAMERA_STATE -> {
                val f = String(ev.data).split(",")
                runOnUiThread {
                    // 폰 카메라가 떠 있다는 뜻 — 페이지 이동·앱 재진입으로 잊었어도 '실행할까요?'를
                    // 다시 묻지 않는다(다시 실행하면 녹화가 끊길 수 있음). 막 닫기를 보낸 직후는 제외.
                    if (!cameraLaunched &&
                        SystemClock.elapsedRealtime() - camCloseSentAt > 5_000L) {
                        cameraLaunched = true
                    }
                    val rec = f.getOrNull(1) == "1"
                    if (rec && !camRecording) recStartAt = SystemClock.elapsedRealtime()
                    // 화면을 보지 않아도(파이팅 중) 녹화 시작·정지를 알 수 있게 진동.
                    if (rec != camRecording) vibrateRec(rec)
                    camVideo = f.getOrNull(0) == "1"
                    camRecording = rec
                    camBusy = f.getOrNull(2) == "1"
                    camBlackbox = f.getOrNull(3) == "1"
                }
            }
            // 블랙박스 저장 완료(녹화는 계속) — 짧게 세 번.
            PATH_CAMERA_SAVED -> runOnUiThread {
                buzz(VibrationEffect.createWaveform(longArrayOf(0, 60, 80, 60, 80, 60), -1))
            }
            // 폰에서 카메라를 닫음(뒤로가기·카운터로 등) → 카운터(홈) 화면으로 돌아감.
            PATH_CAMERA_CLOSED -> runOnUiThread {
                resetCamState()
                if (cameraLaunched) {
                    cameraLaunched = false
                    previewFrame = null
                    pageRequest = 1
                    showToast("폰 카메라 닫힘")
                }
            }
        }
    }
    // 낚시 종료: 카운터 화면 캡처 대기(캡처 이미지를 요약과 함께 폰에 보냄).
    private var endCapturePending by mutableStateOf(false)
    private val toastRunnable = Runnable { toast = null }
    // 즉시 전송용 연결 노드 캐시(매 탭마다 조회하지 않도록).
    private var cachedNodes: List<String> = emptyList()
    // 마지막 로컬 조작 시각 — 직후엔 폰 push로 숫자를 덮지 않아 깜빡임을 막는다.
    private var lastBumpAt = 0L
    // 권위값 적용 디바운스: 밀려오는 중간 push들을 흘리고 조용해진 뒤 최종값만 1회 반영.
    private val reconcileHandler = Handler(Looper.getMainLooper())
    private var pendingCounts: List<Int>? = null
    private val reconcileRunnable = Runnable { tryReconcile() }
    // ── 폰 프로토콜 2: 번호 붙은 명령 대기열(연결이 끊겨도 잃지 않고, 폰 수신 확인 때까지 재전송) ──
    // 폰이 상태에 proto≥2를 실어 보내면 사용. 구버전 폰(1)이면 예전처럼 단건 경로로 보낸다.
    private var phoneProto = 1
    private val opQueue = ArrayList<WatchOp>()
    private val retryRunnable = Runnable { sendQueue(all = true) }

    // 유사 AOD: 화면은 계속 켜두되(FLAG_KEEP_SCREEN_ON) 일정 시간 조작이 없으면 창
    // 밝기만 낮추고, 터치·카운트 동작 시 원래 밝기로 복귀(시스템 Ambient 미지원 대체).
    private val dimHandler = Handler(Looper.getMainLooper())
    private val dimRunnable = Runnable { dimmed = true; applyDim(true) }

    private val dataListener = DataClient.OnDataChangedListener { buffer ->
        for (event in buffer) {
            if (event.type != DataEvent.TYPE_CHANGED) continue
            when (event.dataItem.uri.path) {
                PATH_STATE -> applyData(DataMapItem.fromDataItem(event.dataItem).dataMap)
                PATH_CHART -> applyChart(DataMapItem.fromDataItem(event.dataItem).dataMap)
                PATH_SETTINGS -> applySettings(DataMapItem.fromDataItem(event.dataItem).dataMap)
            }
        }
        buffer.release()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // 시작 시 검정 배경 + 48dp 원형 아이콘 스플래시(Wear 품질기준 WO-V15). super.onCreate 이전 호출.
        installSplashScreen()
        super.onCreate(savedInstanceState)
        // 화면이 꺼져도 앱을 활성으로 유지(앰비언트) — 다시 켜면 카운터 화면이 그대로 유지된다.
        lifecycle.addObserver(ambientObserver)
        // 기본은 시스템 화면 시간 초과에 맡긴다(배터리 — 화면 켜둠은 시간당 약 30% 소모).
        // AOD가 켜져 있으면 앰비언트 요약 화면, 꺼져 있으면 화면이 꺼지고, 워치페이스로 돌아가도
        // '진행 중' 아이콘(Ongoing Activity)을 눌러 바로 돌아온다.
        // 폰 설정 '화면 항상 켜두기'를 켜면 화면을 켜두고 유휴 시 창 밝기만 낮추는 '유사 AOD'로 동작.
        prefs = getSharedPreferences("wear_counter", Context.MODE_PRIVATE)
        loadSettings()
        phoneProto = prefs.getInt("phone_proto", 1)
        loadQueue()
        applyKeepOn()
        startOngoing()
        // 뒤로 버튼(물리 버튼·스와이프)으로 앱을 벗어나면 폰 카메라도 닫는다. 기본 뒤로 동작은 그대로.
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                closePhoneCamera()
                isEnabled = false
                onBackPressedDispatcher.onBackPressed()
                isEnabled = true
            }
        })
        val startPage = prefs.getInt("start_page", 1).coerceIn(0, 2)
        // 디버그 빌드 전용: tools/wear_capture.py가 폰 없이 화면을 캡처하도록 예시 데이터를 넣는다.
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0 &&
            intent.getBooleanExtra("demo", false)) loadDemo(intent)
        setContent {
            MaterialTheme {
                Box(Modifier.fillMaxSize().background(Color.Black)) {
                    // 0=조과 그래프(왼쪽), 1=카운터(시작·가운데), 2=카메라(오른쪽).
                    val pagerState = rememberPagerState(initialPage = startPage, pageCount = { 3 })
                    val scope = rememberCoroutineScope()
                    HorizontalPager(
                        state = pagerState,
                        modifier = Modifier.fillMaxSize(),
                        // 짧게 밀어도(화면 폭 25%) 다음 페이지로 넘어가게(기본 50%).
                        flingBehavior = PagerDefaults.flingBehavior(
                            state = pagerState, snapPositionalThreshold = 0.25f),
                    ) { page ->
                        when (page) {
                            // 그래프 화면 길게 누르기 → 저장 메뉴(손가락에 가려 즉시 저장 결과가 안 보여 한 단계 둠).
                            0 -> Box(
                                Modifier.fillMaxSize().pointerInput(Unit) {
                                    detectTapGestures(onLongPress = {
                                        menuAllowReset = false
                                        confirmReset = false
                                        menuOpen = true
                                    })
                                },
                            ) {
                                ChartScreen(
                                    names = chartNames,
                                    hours = chartHours,
                                    tideMins = tideMins,
                                    tideLevels = tideLevels,
                                    colorIdx = colorIdx,
                                )
                            }
                            1 -> Box(Modifier.fillMaxSize()) {
                                CounterScreen(
                                    names = names,
                                    counts = counts,
                                    colorIdx = colorIdx,
                                    eco = ecoColors,
                                    animate = animateFlip,
                                    onPlus = { i -> plus(i) },
                                    onMinus = { i -> minus(i) },
                                    onStop = { sendStop() },
                                    onMenu = {
                                        menuAllowReset = true
                                        confirmReset = false
                                        menuOpen = true
                                    },
                                    onPickColor = { side -> pickerSide = side },
                                )
                                val side = pickerSide
                                if (side != null) {
                                    ColorPicker(
                                        current = colorIdx.getOrElse(side) { 0 },
                                        onRotary = { dir -> moveCursor(dir) },
                                        onPick = { idx ->
                                            previewColor(side, idx)
                                            persistColor(side)
                                            pickerSide = null
                                        },
                                        onDismiss = {
                                            persistColor(side)
                                            pickerSide = null
                                        },
                                    )
                                }
                            }
                            else -> CameraScreen(
                                launched = cameraLaunched,
                                frame = previewFrame,
                                video = camVideo,
                                recording = camRecording,
                                blackbox = camBlackbox,
                                busy = camBusy,
                                recStartAt = recStartAt,
                                previewOn = camPreview,
                                onLaunch = {
                                    resetCamState()
                                    cameraLaunched = true
                                    sendCameraOpen()
                                },
                                onCancel = { scope.launch { pagerState.animateScrollToPage(1) } },
                                onShoot = { delaySec ->
                                    when {
                                        camBusy -> {}
                                        camRecording -> sendToPhone(PATH_CAMERA_RECORD, "stop".toByteArray())
                                        camVideo -> sendToPhone(PATH_CAMERA_RECORD, "start,$delaySec".toByteArray())
                                        else -> sendCameraShoot(delaySec)
                                    }
                                },
                                onFlip = { if (!camRecording && !camBusy) sendCameraFlip() },
                                onEnd = { if (!camBusy) sendToPhone(PATH_CAMERA_RECORD, "end".toByteArray()) },
                                onMode = { video ->
                                    if (!camRecording && !camBusy) {
                                        if (video != camVideo) {
                                            camBusy = true // 폰이 상태를 알려 오면 해제
                                            sendToPhone(PATH_CAMERA_MODE, byteArrayOf(if (video) 1 else 0))
                                        } else if (video) {
                                            // 동영상 탭을 다시 누르면 동영상 ↔ 블랙박스 전환.
                                            camBusy = true
                                            sendToPhone(PATH_CAMERA_MODE, byteArrayOf(2))
                                        }
                                    }
                                },
                            )
                        }
                    }
                    PageDots(3, pagerState.currentPage, Modifier.align(Alignment.BottomCenter))
                    // −1 되돌리기: 화면 가운데 원형 되돌리기(↻) 버튼(3초 동안).
                    if (pendingRemoves.isNotEmpty()) {
                        UndoButton(
                            Modifier.align(Alignment.Center),
                            onClick = { undoRemoves() },
                        )
                    }
                    if (menuOpen) {
                        ActionMenu(
                            allowReset = menuAllowReset,
                            confirmReset = confirmReset,
                            onSave = { saveScreen() },
                            onAskReset = { confirmReset = true },
                            onEndFishing = { endFishing() },
                            onConfirmReset = { resetCounts() },
                            onDismiss = { menuOpen = false; confirmReset = false },
                        )
                    }
                    toast?.let { msg ->
                        Text(
                            msg,
                            color = Color.White,
                            fontSize = 13.sp,
                            textAlign = TextAlign.Center,
                            modifier = Modifier
                                .align(Alignment.Center)
                                .background(Color(0xE6000000), RoundedCornerShape(14.dp))
                                .padding(horizontal = 14.dp, vertical = 8.dp),
                        )
                    }
                    // 앰비언트(화면 꺼짐): 밝은 UI 대신 저전력 AoD를 덮어 표시(앱은 유지).
                    if (ambient || dimmed) {
                        AmbientOverlay(
                            names = names,
                            counts = counts,
                            now = clockNow,
                            showClock = showClock,
                            lastCatchAt = if (showElapsed) lastCatchAt else 0L,
                        )
                        // 표시되는 동안 분이 바뀔 때마다 갱신(표시 시작 시 즉시 1회).
                        LaunchedEffect(Unit) {
                            while (true) {
                                clockNow = System.currentTimeMillis()
                                delay(60_000L - clockNow % 60_000L)
                            }
                        }
                    }
                    LaunchedEffect(endCapturePending) {
                        if (!endCapturePending) return@LaunchedEffect
                        wakeBright()
                        if (pagerState.currentPage != 1) pagerState.scrollToPage(1)
                        delay(350) // 메뉴가 사라진 카운터 화면이 그려질 때까지
                        endCapturePending = false
                        captureScreen(
                            path = PATH_FISHING_END,
                            okMsg = "조과 요약을 메모에 저장",
                            // 캡처 실패해도 요약(그래프)은 저장.
                            onFail = {
                                sendToPhone(PATH_FISHING_END)
                                showToast("조과 요약을 메모에 저장")
                            },
                        )
                    }
                    // 카메라 페이지에서 폰 카메라 실행 중엔 미리보기를 보도록 화면을 켜둔다(최대 2분 무조작).
                    val cameraActive = cameraLaunched && pagerState.currentPage == 2
                    LaunchedEffect(cameraActive) {
                        if (cameraActive) {
                            keepOnForCamera()
                        } else {
                            dimHandler.removeCallbacks(cameraIdleRunnable)
                            applyKeepOn()
                            previewFrame = null
                        }
                    }
                    // 카메라 페이지가 아닌 곳(카운터 등)에서 제스처로 녹화 중이면 위쪽에 표시.
                    if (camRecording && pagerState.currentPage != 2) {
                        Box(
                            Modifier.fillMaxSize().padding(top = 6.dp),
                            contentAlignment = Alignment.TopCenter,
                        ) { RecordingBadge(recStartAt, camBlackbox) }
                    }
                    LaunchedEffect(pageRequest) {
                        val target = pageRequest ?: return@LaunchedEffect
                        // 키(pageRequest)를 먼저 비우면 이 효과가 취소돼 스크롤이 안 된다 → 이동 후 비움.
                        pagerState.animateScrollToPage(target)
                        pageRequest = null
                    }
                    LaunchedEffect(pagerState) {
                        var prev = pagerState.currentPage
                        snapshotFlow { pagerState.currentPage }.collect { page ->
                            // 그래프 페이지로 넘어오면 폰에 최신 데이터 요청.
                            if (page == 0) requestChart()
                            // 카메라 페이지(2)에서 빠져나오면 폰 카메라 화면을 닫는다.
                            if (prev == 2 && page != 2) closePhoneCamera()
                            prev = page
                            curPage = page
                        }
                    }
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        wakeBright() // 화면 밝게 + 유휴(어둡게) 타이머 시작
        wristGesture.start()
        dataClient.addListener(dataListener)
        messageClient.addListener(messageListener)
        // 화면이 다시 켜졌고 폰 카메라가 열려 있으면 미리보기 재개.
        if (cameraLaunched && camPreview) {
            // 꺼지기 전 마지막 프레임을 지워 '연결 끊김'으로 오인 표시되지 않게.
            previewFrame = null
            sendToPhone(PATH_CAMERA_PREVIEW, byteArrayOf(1))
        }
        // 연결 노드 캐시 갱신(전송 지연 축소) + 진입 시 폰에 최신 어종·조과 상태 요청.
        // (폰에서 어종을 바꾼 뒤 앱을 안 열어 캐시된 state가 낡았을 수 있으므로 한 번 당겨온다.)
        Wearable.getNodeClient(this).connectedNodes.addOnSuccessListener { ns ->
            cachedNodes = ns.map { it.id }
            for (id in cachedNodes) {
                messageClient.sendMessage(id, PATH_REQUEST, ByteArray(0))
                messageClient.sendMessage(id, PATH_CHART_REQUEST, ByteArray(0))
            }
            // 앱이 꺼져 있던 동안 못 보낸 명령이 있으면 다시 보낸다.
            sendQueue(all = true)
        }
        // 진입 시 최신값 즉시 반영.
        dataClient.dataItems.addOnSuccessListener { items ->
            var phoneKnowsColors = false
            for (item in items) {
                when (item.uri.path) {
                    PATH_STATE -> applyData(DataMapItem.fromDataItem(item).dataMap)
                    PATH_CHART -> applyChart(DataMapItem.fromDataItem(item).dataMap)
                    PATH_SETTINGS -> {
                        val m = DataMapItem.fromDataItem(item).dataMap
                        phoneKnowsColors = m.containsKey("color_0")
                        applySettings(m)
                    }
                }
            }
            items.release()
            // 폰이 아직 색을 모르면 워치의 현재 색을 알려 폰 설정 화면과 맞춘다
            // (안 그러면 폰에서 다른 설정을 바꿀 때 워치 색이 기본값으로 덮인다).
            if (!phoneKnowsColors) { sendColor(0); sendColor(1) }
        }
    }

    override fun onPause() {
        super.onPause()
        flushRemoves() // 화면이 꺼지거나 앱을 벗어나면 미뤄 둔 −1을 바로 반영
        wristGesture.stop()
        dataClient.removeListener(dataListener)
        reconcileHandler.removeCallbacks(reconcileRunnable)
        reconcileHandler.removeCallbacks(retryRunnable) // 대기열은 저장돼 있어 다음 진입 때 재전송
        dimHandler.removeCallbacks(dimRunnable)
        messageClient.removeListener(messageListener)
        // 화면이 꺼지면(앱 비가시) 폰 미리보기 전송 중지 — 배터리·블루투스 절약.
        if (cameraLaunched) sendToPhone(PATH_CAMERA_PREVIEW, byteArrayOf(0))
    }

    // 모든 터치·키 입력에서 호출됨 — 밝기 복원 + 유휴 타이머 재시작.
    override fun onUserInteraction() {
        super.onUserInteraction()
        wakeBright()
        if (cameraLaunched) keepOnForCamera()
    }

    /** 카메라 미리보기 중 화면 켜둠 — 조작할 때마다 2분 연장, 이후 원래 설정으로. */
    private fun keepOnForCamera() {
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        dimHandler.removeCallbacks(cameraIdleRunnable)
        dimHandler.postDelayed(cameraIdleRunnable, camKeepSec * 1000L)
    }

    /** 창 밝기를 낮추거나(어둡게) 기본값으로 되돌린다(창 단위라 시스템 설정은 불변). */
    private fun applyDim(dim: Boolean) {
        val target = when {
            dim -> perceivedToLinear(dimLevel)
            brightOn > 0 -> perceivedToLinear(brightOn)
            else -> WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
        }
        val lp = window.attributes
        if (lp.screenBrightness != target) {
            lp.screenBrightness = target
            window.attributes = lp
        }
    }

    /**
     * 설정 %(체감 밝기)를 창 밝기(백라이트 선형값)로 변환 — 시스템 밝기 슬라이더와 같은 HLG 감마 곡선.
     * 선형으로 넣으면 30~100%가 모두 '꽤 밝음'으로 보여 차이를 느끼기 어렵다(예: 50% → 약 0.08).
     */
    private fun perceivedToLinear(pct: Int): Float {
        val v = pct / 100f
        val r = if (v <= 0.5f) (v / 0.5f) * (v / 0.5f)
        else kotlin.math.exp((v - 0.55991073f) / 0.17883277f) + 0.28466892f
        return (r / 12f).coerceIn(0.004f, 1f)
    }

    /** 밝기를 원래대로 복원하고 유휴 타이머를 재시작(dimIdleSec 후 다시 어둡게).
     *  화면 항상 켜두기가 꺼져 있거나 시간이 0이면 어둡게 하지 않는다(시스템 시간 초과에 맡김). */
    private fun wakeBright() {
        dimmed = false
        applyDim(false)
        dimHandler.removeCallbacks(dimRunnable)
        if (keepOn && dimIdleSec > 0) dimHandler.postDelayed(dimRunnable, dimIdleSec * 1000L)
    }

    /** prefs에서 워치 설정을 읽어 필드에 반영. */
    private fun loadSettings() {
        brightOn = prefs.getInt("bright_on", DEF_BRIGHT_ON).coerceIn(0, 100)
        dimLevel = prefs.getInt("dim_level", DEF_DIM_LEVEL).coerceIn(1, 100)
        dimIdleSec = prefs.getInt("dim_idle_sec", DEF_DIM_IDLE_SEC).coerceAtLeast(0)
        keepOn = prefs.getBoolean("keep_on", false)
        ecoColors = prefs.getBoolean("eco_colors", false)
        vibrate = prefs.getBoolean("vibrate", false)
        showClock = prefs.getBoolean("show_clock", true)
        showElapsed = prefs.getBoolean("show_elapsed", true)
        colorIdx = intArrayOf(prefs.getInt("color_0", 0), prefs.getInt("color_1", 4))
        camPreview = prefs.getBoolean("cam_preview", true)
        camKeepSec = prefs.getInt("cam_keep_sec", 120).coerceIn(10, 3600)
        recLeave = prefs.getInt("rec_leave", 0)
        // 블랙박스 모드에서는 손목 제스처를 쓰지 않는다(일반 녹화 전용).
        wristGesture.mode = if (prefs.getInt("video_mode", 0) == 1) WristGesture.MODE_OFF
            else prefs.getInt("rec_gesture", WristGesture.MODE_TWIST)
    }

    private fun applyKeepOn() {
        if (keepOn) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    /** 폰이 보낸 설정(/nakkda/settings)을 저장하고 즉시 적용. 없는 키는 기존값 유지. */
    private fun applySettings(map: DataMap) {
        val e = prefs.edit()
        for (k in listOf("bright_on", "dim_level", "dim_idle_sec", "start_page", "color_0", "color_1",
                "cam_keep_sec", "rec_leave", "rec_gesture", "video_mode", "bb_min")) {
            if (map.containsKey(k)) e.putInt(k, map.getInt(k))
        }
        for (k in listOf("keep_on", "vibrate", "show_clock", "show_elapsed", "eco_colors", "cam_preview")) {
            if (map.containsKey(k)) e.putBoolean(k, map.getBoolean(k))
        }
        e.apply()
        runOnUiThread {
            loadSettings()
            applyKeepOn()
            // 요약 화면(어둠/앰비언트) 중이면 깨우지 않고 그대로 설정만 반영.
            // 단, 바뀐 설정이 어둡게 하기를 끈 경우엔 어둠 상태를 유지할 수 없어 밝힌다.
            when {
                ambient -> {}
                dimmed && keepOn && dimIdleSec > 0 -> applyDim(true)
                else -> wakeBright()
            }
        }
    }

    /** 카운트 시 진동(설정 켜짐일 때만). +1은 짧게 한 번, −1은 두 번. */
    private fun vibrateCount(plus: Boolean) {
        if (!vibrate) return
        val v: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Vibrator::class.java)
        }
        val effect = if (plus) {
            VibrationEffect.createOneShot(40, VibrationEffect.DEFAULT_AMPLITUDE)
        } else {
            VibrationEffect.createWaveform(longArrayOf(0, 40, 90, 40), -1)
        }
        try { v?.vibrate(effect) } catch (_: Exception) {}
    }

    /** 녹화 시작(길게 한 번)·정지(짧게 두 번) 진동 — 카운트 진동 설정과 무관하게 항상. */
    private fun vibrateRec(start: Boolean) = buzz(
        if (start) VibrationEffect.createOneShot(300, VibrationEffect.DEFAULT_AMPLITUDE)
        else VibrationEffect.createWaveform(longArrayOf(0, 80, 120, 80), -1))

    private fun buzz(effect: VibrationEffect) {
        val v: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Vibrator::class.java)
        }
        try { v?.vibrate(effect) } catch (_: Exception) {}
    }

    /**
     * 손목 제스처: 녹화 중이면 정지, 아니면 폰 카메라를 동영상으로 열어 바로 녹화(지금 페이지 유지).
     * 폰 카메라가 닫혀 있으면 폰이 녹화 시작 요청을 받고 카메라를 '자동 녹화'로 연다.
     * 카메라 페이지 밖(카운터 등)에서 정지하면 저장 후 폰 카메라도 닫는다.
     */
    private fun onWristGesture() {
        wakeBright()
        if (camBusy) return
        if (camRecording) {
            if (curPage == 2) {
                sendToPhone(PATH_CAMERA_RECORD, "stop".toByteArray())
            } else {
                // 닫기 = 폰이 녹화 정지·저장 후 카메라 닫음. 닫힘 알림엔 진동이 없어 여기서 알림.
                vibrateRec(false)
                sendCameraClose()
                cameraLaunched = false
                resetCamState()
            }
            return
        }
        // 감지 즉시 짧게 진동(녹화가 실제로 시작되면 길게 한 번 더).
        buzz(VibrationEffect.createOneShot(30, VibrationEffect.DEFAULT_AMPLITUDE))
        if (!cameraLaunched) {
            resetCamState()
            cameraLaunched = true
        }
        camBusy = true // 폰이 상태를 알려 오면 해제(응답이 없으면 10초 뒤 해제)
        dimHandler.removeCallbacks(busyTimeout)
        dimHandler.postDelayed(busyTimeout, 10_000L)
        sendToPhone(PATH_CAMERA_RECORD, "start,0".toByteArray())
    }

    private val busyTimeout = Runnable { if (camBusy && !camRecording) camBusy = false }


    /** 영역 색을 폰에 알려 폰 설정과 동기화. */
    private fun sendColor(side: Int) {
        val idx = colorIdx.getOrElse(side) { return }
        sendToPhone(PATH_SETTINGS_COLOR, "$side,$idx".toByteArray())
    }

    /** 메뉴를 닫고, 메뉴가 사라진 화면이 그려진 뒤 지금 화면을 캡처해 폰으로 보낸다. */
    private fun saveScreen() {
        menuOpen = false
        confirmReset = false
        dimHandler.postDelayed({ captureScreen() }, 300)
    }

    /** 지금 화면을 캡처해 path로 폰에 보낸다. 캡처 실패 시 onFail(기본: 실패 안내). */
    private fun captureScreen(
        path: String = PATH_SCREEN_SAVE,
        okMsg: String = "폰 갤러리·메모에 저장",
        onFail: () -> Unit = { showToast("저장 실패") },
    ) {
        val view = window.decorView
        if (view.width <= 0 || view.height <= 0) { onFail(); return }
        val bmp = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        try {
            PixelCopy.request(window, bmp, { result ->
                if (result != PixelCopy.SUCCESS) {
                    onFail()
                    return@request
                }
                Thread { sendScreenToPhone(encodeScreen(bmp), path, okMsg) }.start()
            }, Handler(Looper.getMainLooper()))
        } catch (_: Exception) {
            onFail()
        }
    }

    /** 원형 워치면 화면과 같게 원 밖을 투명하게 잘라낸다(PNG 알파로 보존). */
    private fun toCircle(src: Bitmap): Bitmap {
        val size = minOf(src.width, src.height)
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        canvas.drawCircle(size / 2f, size / 2f, size / 2f, paint)
        paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        canvas.drawBitmap(src, (size - src.width) / 2f, (size - src.height) / 2f, paint)
        return out
    }

    /** 메시지 한도(약 100KB) 안에 들도록 PNG, 크면 JPEG로 인코딩. */
    private fun encodeScreen(raw: Bitmap): ByteArray {
        val bmp = if (resources.configuration.isScreenRound) toCircle(raw) else raw
        val png = ByteArrayOutputStream().also {
            bmp.compress(Bitmap.CompressFormat.PNG, 100, it)
        }.toByteArray()
        if (png.size <= MAX_MESSAGE_BYTES) return png
        return ByteArrayOutputStream().also {
            bmp.compress(Bitmap.CompressFormat.JPEG, 85, it)
        }.toByteArray()
    }

    private fun sendScreenToPhone(bytes: ByteArray, path: String, okMsg: String) {
        if (bytes.size > MAX_MESSAGE_BYTES) {
            runOnUiThread { showToast("저장 실패") }
            return
        }
        Wearable.getNodeClient(this).connectedNodes
            .addOnSuccessListener { ns ->
                if (ns.isEmpty()) {
                    showToast("폰 연결 안 됨")
                    return@addOnSuccessListener
                }
                cachedNodes = ns.map { it.id }
                for (n in ns) messageClient.sendMessage(n.id, path, bytes)
                showToast(okMsg)
            }
            .addOnFailureListener { showToast("폰 연결 안 됨") }
    }

    /** 오늘 조과 기록 전체 삭제 요청. 워치 숫자는 바로 0으로(폰 권위값이 곧 따라옴). */
    private fun resetCounts() {
        menuOpen = false
        confirmReset = false
        dimHandler.removeCallbacks(removeRunnable)
        pendingRemoves = emptyList()
        counts = counts.map { 0 }
        pendingCounts = null
        lastCatchAt = 0L
        lastBumpAt = SystemClock.elapsedRealtime()
        if (phoneProto >= 2) enqueue(OP_RESET, -1) else sendToPhone(PATH_COUNT_RESET)
        showToast("카운터 초기화")
    }

    /** 낚시 종료 → 폰이 오늘 메모에 조과 요약(수 + 그래프 이미지)을 기록. 조과 0이면 보내지 않음. */
    private fun endFishing() {
        menuOpen = false
        confirmReset = false
        if (counts.sum() <= 0) {
            showToast("조과 없음 · 요약 생략")
            return
        }
        flushRemoves() // 요약에 −1이 반영되도록 먼저 전송
        // 카운터 화면으로 이동해 캡처한 뒤, 그 이미지를 담아 요약 요청(아래 LaunchedEffect).
        endCapturePending = true
    }

    private val notifPermission =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            if (granted) startOngoing()
        }

    /** 워치페이스에 '진행 중' 아이콘(Ongoing Activity) — 누르면 낚.다로 바로 복귀. 알림 권한 필요. */
    private fun startOngoing() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            if (!prefs.getBoolean("notif_asked", false)) {
                prefs.edit().putBoolean("notif_asked", true).apply()
                notifPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
            }
            return
        }
        try {
            val nm = getSystemService(NotificationManager::class.java) ?: return
            nm.createNotificationChannel(
                NotificationChannel(CH_ONGOING, "낚시 중", NotificationManager.IMPORTANCE_LOW))
            val pi = PendingIntent.getActivity(
                this, 0,
                Intent(this, WearMainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val b = NotificationCompat.Builder(this, CH_ONGOING)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("낚.다")
                .setContentText("낚시 중")
                .setOngoing(true)
                .setSilent(true)
                .setCategory(NotificationCompat.CATEGORY_WORKOUT)
                .setContentIntent(pi)
            OngoingActivity.Builder(applicationContext, ONGOING_ID, b)
                .setStaticIcon(R.mipmap.ic_launcher)
                .setTouchIntent(pi)
                .setStatus(Status.Builder().addTemplate("낚시 중").build())
                .build()
                .apply(applicationContext)
            nm.notify(ONGOING_ID, b.build())
        } catch (_: Exception) {}
    }

    override fun onDestroy() {
        // 앱을 완전히 닫을 때만 '진행 중' 아이콘 제거(화면 꺼짐·워치페이스 복귀는 유지).
        if (isFinishing) {
            try { getSystemService(NotificationManager::class.java)?.cancel(ONGOING_ID) } catch (_: Exception) {}
        }
        super.onDestroy()
    }

    /** 캡처용 예시 데이터(디버그 빌드 + extra "demo"일 때만). demo_n=어종 수, demo_page=시작 페이지,
     *  demo_cam=photo|video|rec|blackbox(폰 카메라 실행 상태), demo_dim=요약(어둡게) 화면. */
    private fun loadDemo(i: Intent) {
        val n = i.getIntExtra("demo_n", 2).coerceIn(1, 2)
        names = listOf("주꾸미", "갑오징어").take(n)
        counts = listOf(11, 10).take(n)
        lastCatchAt = System.currentTimeMillis() - 17 * 60_000L
        chartNames = names
        chartHours = listOf(
            IntArray(24).also { it[6] = 2; it[7] = 4; it[8] = 3; it[9] = 1; it[10] = 2 },
            IntArray(24).also { it[7] = 1; it[8] = 2; it[10] = 2 },
        ).take(n)
        tideMins = listOf(5 * 60 + 40, 11 * 60 + 55)
        tideLevels = listOf(42, 618)
        val cam = i.getStringExtra("demo_cam")
        if (cam != null) {
            cameraLaunched = true
            camVideo = cam != "photo"
            camBlackbox = cam == "blackbox"
            camRecording = cam == "rec" || cam == "blackbox"
            recStartAt = SystemClock.elapsedRealtime() - 83_000L
        }
        val page = i.getIntExtra("demo_page", if (cam != null) 2 else -1)
        if (page >= 0) pageRequest = page
        // onResume의 wakeBright()가 dimmed를 끄므로 그 뒤에 켠다.
        if (i.getBooleanExtra("demo_dim", false)) dimHandler.postDelayed({ dimmed = true }, 800)
    }

    private fun showToast(msg: String) {
        toast = msg
        dimHandler.removeCallbacks(toastRunnable)
        dimHandler.postDelayed(toastRunnable, 1800)
    }

    private fun applyData(map: DataMap) {
        val n = map.getStringArrayList("names") ?: arrayListOf()
        val c = map.getIntegerArrayList("counts") ?: arrayListOf()
        // 구버전 폰은 키가 없음 → 0(경과 시간 숨김).
        val last = map.getLong("last_catch_at", 0L)
        // 신버전 폰: 프로토콜 버전과 처리한 명령 번호(수신 확인). 구버전 폰은 키가 없음 → 1, 확인 없음.
        val proto = map.getInt("proto", 1)
        val acked = map.getStringArrayList("acked")
        runOnUiThread {
            names = n.toList()
            lastCatchAt = last
            if (proto != phoneProto) {
                phoneProto = proto
                prefs.edit().putInt("phone_proto", proto).apply()
                // 폰이 구버전으로 바뀌면 대기열은 확인받을 길이 없다 → 비워서 숫자가 부풀지 않게.
                if (proto < 2 && opQueue.isNotEmpty()) {
                    opQueue.clear()
                    saveQueue()
                    reconcileHandler.removeCallbacks(retryRunnable)
                }
            }
            if (acked != null && opQueue.isNotEmpty()) {
                val done = acked.toHashSet()
                if (opQueue.removeAll { it.id in done }) saveQueue()
                if (opQueue.isEmpty()) reconcileHandler.removeCallbacks(retryRunnable)
            }
            // 권위값은 바로 덮지 않고 보류 → 조용해지면(디바운스) 최종값만 반영.
            // 아직 폰이 처리하지 않은 대기열 명령은 권위값 위에 더해 보여 준다(되돌아감 방지).
            pendingCounts = withQueued(c.toList())
            scheduleReconcile()
        }
    }

    /** 폰이 push한 그래프 데이터(어종별 시간당 조과 + 조위 극값)를 반영. */
    private fun applyChart(map: DataMap) {
        val n = map.getStringArrayList("names") ?: arrayListOf()
        val hrs = ArrayList<IntArray>(n.size)
        for (i in n.indices) {
            val a = map.getIntegerArrayList("hours_$i") ?: arrayListOf()
            val arr = IntArray(24)
            for (h in 0 until minOf(24, a.size)) arr[h] = a[h]
            hrs.add(arr)
        }
        val tm = map.getIntegerArrayList("tide_min") ?: arrayListOf()
        val tl = map.getIntegerArrayList("tide_level") ?: arrayListOf()
        runOnUiThread {
            chartNames = n.toList()
            chartHours = hrs
            tideMins = tm.toList()
            tideLevels = tl.toList()
        }
    }

    /** 그래프 페이지 진입 시 폰에 최신 그래프 데이터 요청(캐시 노드로 즉시). */
    private fun requestChart() {
        val nodes = cachedNodes
        if (nodes.isNotEmpty()) {
            for (id in nodes) messageClient.sendMessage(id, PATH_CHART_REQUEST, ByteArray(0))
        } else {
            Wearable.getNodeClient(this).connectedNodes.addOnSuccessListener { ns ->
                cachedNodes = ns.map { it.id }
                for (n in ns) messageClient.sendMessage(n.id, PATH_CHART_REQUEST, ByteArray(0))
            }
        }
    }

    /** 조작·push가 멈춘 뒤 RECONCILE_MS 후에 최종 권위값을 반영(연타 중 중간값은 무시). */
    private fun scheduleReconcile() {
        reconcileHandler.removeCallbacks(reconcileRunnable)
        reconcileHandler.postDelayed(reconcileRunnable, RECONCILE_MS)
    }

    private fun tryReconcile() {
        val pending = pendingCounts ?: return
        // 되돌리기 대기 중인 −1은 폰에 아직 안 보냈으므로 권위값 반영을 미룬다.
        if (pendingRemoves.isNotEmpty()) {
            reconcileHandler.postDelayed(reconcileRunnable, 300)
            return
        }
        val idle = SystemClock.elapsedRealtime() - lastBumpAt
        // 조작 직후면 반영 보류.
        if (idle < RECONCILE_MS) {
            reconcileHandler.postDelayed(reconcileRunnable, 200)
            return
        }
        // 이미 일치 → 할 일 없음(오르내림 없음).
        if (pending == counts) { pendingCounts = null; return }
        // 낙관적 값과 다름: 폰이 아직 따라오는 중일 수 있어 더 기다린다.
        // 단, 오래 지속되면(명령 유실 등) 그때만 한 번 보정.
        if (idle < MAX_RECONCILE_MS) {
            reconcileHandler.postDelayed(reconcileRunnable, 300)
            return
        }
        counts = pending
        pendingCounts = null
        wakeBright() // 폰/리모컨發 원격 카운트 변경 시 화면을 밝혀 알림
    }

    /** 낙관적 즉시 반영: 워치 숫자를 먼저 올리고(폰 왕복 대기 없음) 명령을 전송한다.
     *  폰의 권위값 push(applyData)가 오면 그 값으로 보정된다. */
    private fun bump(index: Int, delta: Int, path: String?) {
        val now = SystemClock.elapsedRealtime()
        // 직전 조작과 간격이 짧으면(연타) 스냅, 넉넉하면 플립.
        animateFlip = (now - lastBumpAt) >= FLIP_GAP_MS
        lastBumpAt = now
        val c = counts.toMutableList()
        while (c.size <= index) c.add(0)
        c[index] = (c[index] + delta).coerceAtLeast(0)
        counts = c
        // bump 이전에 받아둔 권위값은 폐기 — 이걸 남겨두면 폰 push가 늦게 올 때
        // 오래된 값으로 되돌아간다(되돌아감 버그). 이후 새로 도착한 push만 신뢰한다.
        pendingCounts = null
        if (delta > 0) lastCatchAt = System.currentTimeMillis()
        vibrateCount(delta > 0)
        if (path != null) send(path, index)
        scheduleReconcile() // 조작 중엔 권위값 반영을 계속 뒤로 미룬다.
    }

    private fun plus(index: Int) {
        // 미뤄 둔 −1을 먼저 보내야 폰이 '이번 +1 기록'이 아니라 원래 지우려던 기록을 지운다.
        flushRemoves()
        if (phoneProto >= 2) {
            bump(index, 1, null)
            enqueue(OP_ADD, index)
        } else {
            bump(index, 1, PATH_ADD)
        }
    }

    /** −1: 숫자는 바로 줄이고 삭제 전송은 3초 미룬다(그 안에 '되돌리기'로 취소 가능). */
    private fun minus(index: Int) {
        if (counts.getOrElse(index) { 0 } <= 0) return
        bump(index, -1, null)
        pendingRemoves = pendingRemoves + index
        dimHandler.removeCallbacks(removeRunnable)
        dimHandler.postDelayed(removeRunnable, UNDO_MS)
    }

    /** 미뤄 둔 −1을 폰에 전송(시간 만료·+1·화면 꺼짐·낚시 종료 시). */
    private fun flushRemoves() {
        dimHandler.removeCallbacks(removeRunnable)
        val list = pendingRemoves
        if (list.isEmpty()) return
        pendingRemoves = emptyList()
        for (i in list) {
            if (phoneProto >= 2) enqueue(OP_REMOVE, i) else send(PATH_REMOVE, i)
        }
        lastBumpAt = SystemClock.elapsedRealtime()
        scheduleReconcile()
    }

    /** 되돌리기: 아무것도 지우지 않고 숫자만 원래대로. */
    private fun undoRemoves() {
        dimHandler.removeCallbacks(removeRunnable)
        val c = counts.toMutableList()
        for (i in pendingRemoves) {
            while (c.size <= i) c.add(0)
            c[i] = c[i] + 1
        }
        counts = c
        pendingRemoves = emptyList()
        lastBumpAt = SystemClock.elapsedRealtime()
        showToast("되돌림")
    }

    /** 어종 인덱스를 payload로 담아 폰에 카운트 명령 전송(캐시 노드로 즉시). */
    private fun send(path: String, speciesIndex: Int) {
        val payload = speciesIndex.toString().toByteArray()
        val nodes = cachedNodes
        if (nodes.isNotEmpty()) {
            for (id in nodes) messageClient.sendMessage(id, path, payload)
        } else {
            Wearable.getNodeClient(this).connectedNodes.addOnSuccessListener { ns ->
                cachedNodes = ns.map { it.id }
                for (n in ns) messageClient.sendMessage(n.id, path, payload)
            }
        }
    }

    private fun sendStop() {
        Wearable.getNodeClient(this).connectedNodes.addOnSuccessListener { nodes ->
            for (node in nodes) {
                messageClient.sendMessage(node.id, PATH_STOP, ByteArray(0))
            }
        }
    }

    /** 카메라 페이지에서 '실행' 확인 시 폰에 카메라 열기를 요청(폰이 마지막 모드·렌즈로 연다). */
    private fun sendCameraOpen() = sendToPhone(PATH_CAMERA_OPEN)

    /** 카메라 페이지에서 빠져나올 때 폰 카메라 화면 닫기를 요청. */
    private fun sendCameraClose() {
        camCloseSentAt = SystemClock.elapsedRealtime()
        sendToPhone(PATH_CAMERA_CLOSE)
    }

    // 마지막으로 폰 카메라 닫기를 보낸 시각 — 닫히는 중에 오는 상태로 다시 '실행 중'이 되지 않게.
    private var camCloseSentAt = 0L

    /**
     * 폰 카메라가 열려 있으면 닫는다(앱·카메라 페이지를 벗어날 때). 화면 꺼짐만으로는 닫지 않는다.
     * 녹화 중이면 설정을 따른다: 정지·저장(폰이 저장 후 닫음) 또는 계속 녹화(닫지 않음).
     */
    private fun closePhoneCamera() {
        if (!cameraLaunched) return
        if (camRecording && recLeave == 1) return
        sendCameraClose()
        cameraLaunched = false
        resetCamState()
    }

    private fun resetCamState() {
        camVideo = false
        camRecording = false
        camBusy = false
        camBlackbox = false
    }

    // 홈(물리 버튼)으로 앱을 벗어날 때 호출 — 화면 꺼짐에서는 호출되지 않는다.
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        closePhoneCamera()
    }

    /** 셔터: [delaySec]초 뒤 촬영(0이면 즉시). 폰이 카운트다운 후 촬영한다. */
    private fun sendCameraShoot(delaySec: Int) =
        sendToPhone(PATH_CAMERA_SHOOT, delaySec.toString().toByteArray())

    /** 전/후면 카메라 전환 요청. */
    private fun sendCameraFlip() = sendToPhone(PATH_CAMERA_FLIP)

    /** 연결된 노드로 메시지를 보낸다(캐시 노드 우선, 없으면 조회 후 전송). */
    private fun sendToPhone(path: String, payload: ByteArray = ByteArray(0)) {
        val nodes = cachedNodes
        if (nodes.isNotEmpty()) {
            for (id in nodes) messageClient.sendMessage(id, path, payload)
        } else {
            Wearable.getNodeClient(this).connectedNodes.addOnSuccessListener { ns ->
                cachedNodes = ns.map { it.id }
                for (n in ns) messageClient.sendMessage(n.id, path, payload)
            }
        }
    }

    /** 미리보기(상태만): 영역 색을 즉시 바꿔 배경·피커 커서에 반영. 저장은 닫을 때. */
    private fun previewColor(side: Int, idx: Int) {
        val arr = colorIdx.copyOf()
        if (side in arr.indices) {
            arr[side] = idx.coerceIn(0, PALETTE.size - 1)
            colorIdx = arr
        }
    }

    /** 베젤 회전: 피커가 열린 영역의 색 커서를 delta만큼 이동. */
    private fun moveCursor(delta: Int) {
        val side = pickerSide ?: return
        val cur = colorIdx.getOrElse(side) { 0 }
        // 피커에 없는 색(폰에서 고른 색)이면 그보다 앞의 가장 가까운 칸에서 출발.
        var pos = PICKER_IDX.indexOf(cur)
        if (pos < 0) pos = PICKER_IDX.indexOfLast { it < cur }.coerceAtLeast(0)
        previewColor(side, PICKER_IDX[(pos + delta).coerceIn(0, PICKER_IDX.size - 1)])
    }

    /** 현재 영역 색을 prefs에 저장(피커 닫을 때 확정). */
    private fun persistColor(side: Int) {
        prefs.edit().putInt("color_$side", colorIdx.getOrElse(side) { 0 }).apply()
        sendColor(side)
    }

    /** 명령을 대기열에 넣고(저장) 바로 보낸다. 폰 수신 확인 때까지 남아 재전송된다. */
    private fun enqueue(op: String, index: Int) {
        val seq = prefs.getLong("op_seq", 0L) + 1
        var install = prefs.getString("install_id", null)
        if (install == null) {
            install = java.util.UUID.randomUUID().toString().take(8)
            prefs.edit().putString("install_id", install).apply()
        }
        prefs.edit().putLong("op_seq", seq).apply()
        val o = WatchOp("$install-$seq", op, index, names.getOrNull(index), System.currentTimeMillis())
        opQueue.add(o)
        saveQueue()
        sendQueue(all = false, only = o)
    }

    /**
     * 대기열 전송. 새 명령은 그것만 즉시 보내고([only]), 재전송 때는 미확인 전체를 앞에서부터 묶어 보낸다.
     * 수신 확인이 없으면 RETRY_MS 뒤 다시(폰이 같은 번호는 한 번만 기록하므로 중복 걱정 없음).
     */
    private fun sendQueue(all: Boolean, only: WatchOp? = null) {
        reconcileHandler.removeCallbacks(retryRunnable)
        if (opQueue.isEmpty()) return
        val batch = if (all || only == null) opQueue.take(MAX_OPS_PER_SEND) else listOf(only)
        sendToPhone(PATH_OPS, opsJson(batch).toByteArray())
        reconcileHandler.postDelayed(retryRunnable, RETRY_MS)
    }

    /** 폰 권위값 위에 아직 처리 안 된 대기열 명령을 순서대로 적용한 값(화면 표시용). */
    private fun withQueued(base: List<Int>): List<Int> {
        if (opQueue.isEmpty()) return base
        val c = base.toMutableList()
        for (o in opQueue) {
            val i = names.indexOf(o.sp).takeIf { it >= 0 } ?: o.i
            when (o.op) {
                OP_ADD -> if (i in c.indices) c[i] = c[i] + 1
                OP_REMOVE -> if (i in c.indices) c[i] = (c[i] - 1).coerceAtLeast(0)
                OP_RESET -> for (k in c.indices) c[k] = 0
            }
        }
        return c
    }

    private fun opsJson(ops: List<WatchOp>): String {
        val a = JSONArray()
        for (o in ops) {
            val j = JSONObject().put("id", o.id).put("op", o.op).put("i", o.i).put("t", o.t)
            if (o.sp != null) j.put("sp", o.sp)
            a.put(j)
        }
        return a.toString()
    }

    private fun saveQueue() = prefs.edit().putString("op_queue", opsJson(opQueue)).apply()

    private fun loadQueue() {
        opQueue.clear()
        try {
            val a = JSONArray(prefs.getString("op_queue", "[]") ?: "[]")
            for (k in 0 until a.length()) {
                val j = a.getJSONObject(k)
                opQueue.add(WatchOp(j.getString("id"), j.getString("op"), j.optInt("i", -1),
                    j.optString("sp").ifEmpty { null }, j.optLong("t")))
            }
        } catch (_: Exception) {}
    }

    companion object {
        private const val PATH_STATE = "/nakkda/count/state"
        private const val PATH_ADD = "/nakkda/count/add"
        private const val PATH_REMOVE = "/nakkda/count/remove"
        private const val PATH_STOP = "/nakkda/count/stop"
        private const val PATH_REQUEST = "/nakkda/count/request"
        private const val PATH_CHART = "/nakkda/chart/state"
        private const val PATH_CHART_REQUEST = "/nakkda/chart/request"
        private const val PATH_CAMERA_OPEN = "/nakkda/camera/open"
        private const val PATH_CAMERA_CLOSE = "/nakkda/camera/close"
        private const val PATH_CAMERA_SHOOT = "/nakkda/camera/shoot"
        private const val PATH_CAMERA_FLIP = "/nakkda/camera/flip"
        private const val PATH_CAMERA_PREVIEW = "/nakkda/camera/preview" // payload 1=전송, 0=중지
        private const val PATH_CAMERA_FRAME = "/nakkda/camera/frame"     // 폰→워치 미리보기 JPEG
        private const val PATH_CAMERA_CLOSED = "/nakkda/camera/closed"   // 폰→워치 카메라 닫힘
        private const val PATH_CAMERA_STATE = "/nakkda/camera/state"     // 폰→워치 "동영상,녹화,전환중,블랙박스"(1/0)
        private const val PATH_CAMERA_SAVED = "/nakkda/camera/saved"     // 폰→워치 블랙박스 저장 완료
        private const val PATH_CAMERA_MODE = "/nakkda/camera/mode"       // 워치→폰 1=동영상, 0=사진
        private const val PATH_CAMERA_RECORD = "/nakkda/camera/record"   // 워치→폰 "start,지연초" / "stop"
        private const val PATH_SETTINGS = "/nakkda/settings"
        private const val PATH_SETTINGS_COLOR = "/nakkda/settings/color"
        private const val PATH_COUNT_RESET = "/nakkda/count/reset"
        private const val PATH_OPS = "/nakkda/count/ops" // 프로토콜 2: 번호 붙은 명령 묶음(JSON)
        private const val OP_ADD = "add"
        private const val OP_REMOVE = "remove"
        private const val OP_RESET = "reset"
        private const val RETRY_MS = 5_000L        // 수신 확인이 없으면 재전송 간격
        private const val MAX_OPS_PER_SEND = 100   // 폰 수신 확인 창(200)보다 작게
        private const val PATH_SCREEN_SAVE = "/nakkda/screen/save"
        private const val PATH_FISHING_END = "/nakkda/fishing/end"
        private const val CH_ONGOING = "nakkda_ongoing"
        private const val ONGOING_ID = 1001
        // Data Layer 메시지 크기 한도(100KB)보다 약간 작게.
        private const val MAX_MESSAGE_BYTES = 95_000
        // 조작·push가 멈춘 뒤 이 시간이 지나야 권위값 반영을 시도(디바운스).
        private const val RECONCILE_MS = 700L
        private const val UNDO_MS = 3_000L // −1 되돌리기 가능 시간
        // 낙관적 값과 불일치가 이 시간 이상 지속되면(명령 유실 등) 한 번 강제 보정.
        private const val MAX_RECONCILE_MS = 2500L
        // 직전 조작과 간격이 이보다 짧으면 연타로 보고 플립을 생략(스냅).
        private const val FLIP_GAP_MS = 320L
        // 워치 설정 기본값(폰 WatchSettings와 동일). 유사 AOD: 조작이 없으면 이 시간 후 어둡게.
        private const val DEF_BRIGHT_ON = 0       // 0=시스템 밝기 따름
        private const val DEF_DIM_LEVEL = 30      // 어두울 때 밝기 30%(체감 기준)
        private const val DEF_DIM_IDLE_SEC = 15
    }
}

/** 원형 되돌리기 버튼 — 회전 화살표(↻)를 직접 그린다(아이콘 라이브러리 없이). */
@Composable
private fun UndoButton(modifier: Modifier, onClick: () -> Unit) {
    Box(
        modifier
            .size(60.dp)
            .clip(CircleShape)
            .background(Color(0xE6263238))
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.size(30.dp)) {
            val stroke = 3.dp.toPx()
            val r = size.minDimension / 2f - stroke
            val c = Offset(size.width / 2f, size.height / 2f)
            // 위쪽에서 시작해 시계 방향으로 300° 호.
            val start = -60f
            val sweep = 300f
            drawArc(
                color = Color.White,
                startAngle = start,
                sweepAngle = sweep,
                useCenter = false,
                topLeft = Offset(c.x - r, c.y - r),
                size = Size(r * 2, r * 2),
                style = Stroke(width = stroke, cap = StrokeCap.Round),
            )
            // 호 끝에 진행 방향(시계 방향) 화살촉.
            val a = Math.toRadians((start + sweep).toDouble())
            val px = c.x + r * kotlin.math.cos(a).toFloat()
            val py = c.y + r * kotlin.math.sin(a).toFloat()
            val tx = -kotlin.math.sin(a).toFloat()
            val ty = kotlin.math.cos(a).toFloat()
            val nx = kotlin.math.cos(a).toFloat()
            val ny = kotlin.math.sin(a).toFloat()
            val h = stroke * 2.2f
            val w = stroke * 1.8f
            val head = Path().apply {
                moveTo(px + tx * h, py + ty * h)
                lineTo(px + nx * w, py + ny * w)
                lineTo(px - nx * w, py - ny * w)
                close()
            }
            drawPath(head, Color.White)
        }
    }
}

/** 중앙 길게 누르기 메뉴. 초기화는 확인 단계를 한 번 더 거친다(되돌릴 수 없음). */
@Composable
private fun ActionMenu(
    allowReset: Boolean,
    confirmReset: Boolean,
    onSave: () -> Unit,
    onAskReset: () -> Unit,
    onEndFishing: () -> Unit,
    onConfirmReset: () -> Unit,
    onDismiss: () -> Unit,
) {
    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black.copy(alpha = 0.92f))
            // 버튼 밖(빈 곳)을 누르면 닫힘 — 아래 카운터·페이지로 터치가 새지 않게도 막는다.
            .pointerInput(Unit) { detectTapGestures { onDismiss() } },
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (!confirmReset) {
                // 원형 화면에서 가장 넓은 가운데에 2행만 둔다(닫기 버튼 대신 빈 곳 탭).
                // 1행: 캡처·초기화(카운터 화면), 그래프 화면에선 그래프 캡처만.
                if (allowReset) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        MenuButton("카운터\n캡처", Color(0xFF1E88E5), onSave, width = 76.dp, height = 52.dp)
                        MenuButton("카운터\n초기화", Color(0xFFC62828), onAskReset, width = 76.dp, height = 52.dp)
                    }
                } else {
                    MenuButton("그래프 캡처", Color(0xFF1E88E5), onSave, width = 120.dp)
                }
                // 2행: 낚시 종료.
                MenuButton("낚시 종료", Color(0xFF2E7D32), onEndFishing, width = 120.dp)
            } else {
                Text(
                    "오늘 조과 기록을\n모두 삭제할까요?",
                    color = Color.White,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Bold,
                    textAlign = TextAlign.Center,
                )
                Text(
                    "되돌릴 수 없습니다",
                    color = Color.White.copy(alpha = 0.6f),
                    fontSize = 11.sp,
                )
                MenuButton("삭제", Color(0xFFC62828), onConfirmReset)
                MenuButton("취소", Color(0xFF455A64), onDismiss)
            }
        }
    }
}

@Composable
private fun MenuButton(
    label: String,
    color: Color,
    onClick: () -> Unit,
    width: Dp = 132.dp,
    height: Dp = 48.dp, // 최소 터치 영역 48dp(WO-V2)
    fontSize: TextUnit = 14.sp,
) {
    Box(
        Modifier
            .width(width)
            .height(height)
            .clip(RoundedCornerShape(20.dp))
            .background(color)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            color = Color.White,
            fontSize = fontSize,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
            lineHeight = fontSize * 1.15f,
        )
    }
}

@Composable
private fun CounterScreen(
    names: List<String>,
    counts: List<Int>,
    colorIdx: IntArray,
    eco: Boolean,
    animate: Boolean,
    onPlus: (Int) -> Unit,
    onMinus: (Int) -> Unit,
    onStop: () -> Unit,
    onMenu: () -> Unit,
    onPickColor: (Int) -> Unit,
) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        if (names.isEmpty()) {
            Text(
                text = "카운터 세션\n대기 중",
                color = Color.White,
                textAlign = TextAlign.Center,
                modifier = Modifier.align(Alignment.Center),
            )
            return@Box
        }
        val sides = if (names.size >= 2) 2 else 1
        Row(Modifier.fillMaxSize()) {
            CounterSide(
                modifier = Modifier.weight(1f).fillMaxHeight(),
                name = names[0],
                count = counts.getOrElse(0) { 0 },
                color = PALETTE[colorIdx.getOrElse(0) { 0 } % PALETTE.size],
                eco = eco,
                single = sides == 1,
                animate = animate,
                onPlus = { onPlus(0) },
                onMinus = { onMinus(0) },
                onPickColor = { onPickColor(0) },
            )
            if (sides >= 2) {
                CounterSide(
                    modifier = Modifier.weight(1f).fillMaxHeight(),
                    name = names[1],
                    count = counts.getOrElse(1) { 0 },
                    color = PALETTE[colorIdx.getOrElse(1) { 1 } % PALETTE.size],
                    eco = eco,
                    single = false,
                    animate = animate,
                    onPlus = { onPlus(1) },
                    onMinus = { onMinus(1) },
                    onPickColor = { onPickColor(1) },
                )
            }
        }
        // 정중앙 원형 영역 → 탭=재생 중 미디어 중지, 길게=메뉴(카운터 캡처/초기화/낚시 종료).
        Box(
            Modifier.align(Alignment.Center).size(52.dp).clip(CircleShape).pointerInput(Unit) {
                detectTapGestures(onTap = { onStop() }, onLongPress = { onMenu() })
            },
        )
    }
}

@Composable
private fun CounterSide(
    modifier: Modifier,
    name: String,
    count: Int,
    color: Color,
    eco: Boolean,
    single: Boolean,
    animate: Boolean,
    onPlus: () -> Unit,
    onMinus: () -> Unit,
    onPickColor: () -> Unit,
) {
    // 숫자(이름+카운트) 블록의 하단 y(px). 이 지점까지는 +1, 그 아래만 −1.
    // 측정 전(NaN)에는 높이 절반을 임시 경계로 사용.
    var plusMaxY by remember { mutableStateOf(Float.NaN) }
    Box(
        modifier
            // 절전 색상이면 어종 색을 옅게 깔아(검정 위 22%) 구분만 유지하고 밝은 면적을 줄인다.
            .background(if (eco) color.copy(alpha = 0.22f) else color)
            // 길게 누름 = 색상 선택.
            .pointerInput(Unit) { detectTapGestures(onLongPress = { onPickColor() }) }
            // 탭(위=+1 / 아래=−1)·세로 스와이프(위=+1 / 아래=−1)·가로 스와이프(페이지 넘김)를
            // 한 곳에서 판정한다. 가로로 조금이라도 먼저 움직이면 손을 떼 페이저에 넘기고,
            // 그 제스처는 탭으로도 세지 않는다(좌우 스와이프 중 +−가 잘못 입력되던 문제).
            .pointerInput(Unit) {
                val slop = viewConfiguration.touchSlop
                val swipeMin = 24.dp.toPx()
                val longPressMs = viewConfiguration.longPressTimeoutMillis
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    var dx = 0f
                    var dy = 0f
                    var vertical = false
                    var horizontal = false
                    var upAt = down.uptimeMillis
                    var released = false
                    while (true) {
                        val ev = awaitPointerEvent()
                        val ch = ev.changes.firstOrNull { it.id == down.id } ?: break
                        if (!ch.pressed) { released = true; upAt = ch.uptimeMillis; break }
                        val d = ch.positionChange()
                        dx += d.x
                        dy += d.y
                        if (!vertical) {
                            // 가로 우세(작은 움직임부터) → 페이저 몫, 이 제스처는 무시.
                            if (kotlin.math.abs(dx) > slop * 0.5f &&
                                kotlin.math.abs(dx) >= kotlin.math.abs(dy)) { horizontal = true; break }
                            // 세로가 확실히 우세할 때만 세로 스와이프로 잡는다.
                            if (kotlin.math.abs(dy) > slop &&
                                kotlin.math.abs(dy) > kotlin.math.abs(dx) * 1.5f) vertical = true
                        }
                        if (vertical) ch.consume()
                    }
                    when {
                        horizontal -> {}
                        vertical -> {
                            if (dy <= -swipeMin) onPlus() else if (dy >= swipeMin) onMinus()
                        }
                        released && upAt - down.uptimeMillis < longPressMs &&
                            kotlin.math.abs(dx) < slop * 0.5f && kotlin.math.abs(dy) < slop -> {
                            val boundary = if (plusMaxY.isNaN()) size.height / 2f else plusMaxY
                            if (down.position.y < boundary) onPlus() else onMinus()
                        }
                    }
                }
            },
    ) {
        // 표시 오버레이(제스처 비소유 → 이벤트가 영역 Box로 전달됨).
        val hint = Color.White.copy(alpha = 0.55f)
        Text(
            "＋", color = hint, fontSize = 15.sp,
            modifier = Modifier.align(Alignment.TopCenter).padding(top = if (single) 10.dp else 22.dp),
        )
        Text(
            "－", color = hint, fontSize = 18.sp,
            modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = if (single) 10.dp else 22.dp),
        )
        Column(
            modifier = Modifier
                .align(Alignment.Center)
                // 숫자 블록의 실제 하단을 탭 경계로 전달(+ / − 분할점).
                .onGloballyPositioned { plusMaxY = it.boundsInParent().bottom },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Text(
                text = name,
                color = Color.White.copy(alpha = 0.9f),
                fontSize = 13.sp,
                textAlign = TextAlign.Center,
                maxLines = 1,
            )
            FlipCount(count, if (single) 56.sp.value else 42.sp.value, animate)
        }
    }
}

@OptIn(ExperimentalAnimationApi::class)
@Composable
private fun FlipCount(count: Int, fontSizeSp: Float, animate: Boolean) {
    AnimatedContent(
        targetState = count,
        transitionSpec = {
            when {
                // 연타 중엔 애니메이션 없이 즉시 전환(스냅).
                !animate -> EnterTransition.None togetherWith ExitTransition.None
                targetState > initialState ->
                    (slideInVertically { h -> h } + fadeIn()) togetherWith
                        (slideOutVertically { h -> -h } + fadeOut())
                else ->
                    (slideInVertically { h -> -h } + fadeIn()) togetherWith
                        (slideOutVertically { h -> h } + fadeOut())
            }
        },
        label = "flip",
    ) { c ->
        Text(
            text = "$c",
            color = Color.White,
            fontSize = fontSizeSp.sp,
            fontWeight = FontWeight.Black,
        )
    }
}

/** 12색 스와치 그리드 피커(2·4·4·2줄, 원형 화면에 맞춤). 칸마다 터치 영역 48dp(WO-V2).
 *  - 손가락: 색칩 탭=적용+닫힘 / 바깥 탭=현재 커서색으로 확정+닫힘.
 *  - 베젤: 회전으로 커서(흰 테두리) 이동 + 배경 실시간 미리보기. */
@Composable
private fun ColorPicker(
    current: Int,
    onRotary: (Int) -> Unit,
    onPick: (Int) -> Unit,
    onDismiss: () -> Unit,
) {
    val focusRequester = remember { FocusRequester() }
    LaunchedEffect(Unit) { focusRequester.requestFocus() }
    Box(
        Modifier
            .fillMaxSize()
            .onRotaryScrollEvent { e ->
                if (e.verticalScrollPixels != 0f) {
                    onRotary(if (e.verticalScrollPixels > 0) 1 else -1)
                }
                true
            }
            .focusRequester(focusRequester)
            .focusable()
            .background(Color.Black.copy(alpha = 0.78f))
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
            ) { onDismiss() },
        contentAlignment = Alignment.Center,
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            var start = 0
            for (count in listOf(2, 4, 4, 2)) {
                Row {
                    for (idx in PICKER_IDX.subList(start, start + count)) {
                        // 칸(48dp) 전체가 터치 영역, 보이는 원은 38dp.
                        Box(
                            Modifier
                                .size(48.dp)
                                .clickable(
                                    interactionSource = remember { MutableInteractionSource() },
                                    indication = null,
                                ) { onPick(idx) },
                            contentAlignment = Alignment.Center,
                        ) {
                            Box(
                                Modifier
                                    .size(38.dp)
                                    .clip(CircleShape)
                                    .background(PALETTE[idx])
                                    .then(
                                        if (idx == current) {
                                            Modifier.border(3.dp, Color.White, CircleShape)
                                        } else {
                                            Modifier
                                        },
                                    ),
                            )
                        }
                    }
                }
                start += count
            }
        }
    }
}

/**
 * 카메라 페이지 — 실수로 스와이프돼도 바로 실행되지 않도록 확인을 거친 뒤
 * 폰 카메라(셀카)를 연다. 이 페이지에서 빠져나가면(스와이프) 폰 카메라는 닫힌다.
 */
@Composable
private fun CameraScreen(
    launched: Boolean,
    frame: ImageBitmap?,
    video: Boolean,
    recording: Boolean,
    blackbox: Boolean,
    busy: Boolean,
    recStartAt: Long,
    previewOn: Boolean,
    onLaunch: () -> Unit,
    onCancel: () -> Unit,
    onShoot: (Int) -> Unit,
    onFlip: () -> Unit,
    onMode: (Boolean) -> Unit,
    onEnd: () -> Unit,
) {
    if (!launched) {
        Box(
            Modifier.fillMaxSize().background(Color.Black).padding(18.dp),
            contentAlignment = Alignment.Center,
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text("카메라", color = Color.White, fontSize = 15.sp,
                    fontWeight = FontWeight.Bold)
                Text("폰 카메라를 실행할까요?", color = Color.White.copy(alpha = 0.8f),
                    fontSize = 12.sp, textAlign = TextAlign.Center)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    PillButton("취소", Color(0xFF37474F), onCancel)
                    PillButton("실행", Color(0xFF2E7D32), onLaunch)
                }
            }
        }
    } else {
        CameraControls(
            frame = frame, video = video, recording = recording, blackbox = blackbox, busy = busy,
            recStartAt = recStartAt, previewOn = previewOn,
            onShoot = onShoot, onFlip = onFlip, onMode = onMode, onEnd = onEnd,
        )
    }
}

/**
 * 폰 카메라 원격 조작 — 위쪽 '사진 · 동영상' 탭으로 모드 전환,
 * 셔터(탭=즉시, 길게=누른 초만큼 타이머 / 녹화 중엔 탭=정지) + 상하 스와이프 전/후면 전환.
 */
@OptIn(ExperimentalAnimationApi::class)
@Composable
private fun CameraControls(
    frame: ImageBitmap?,
    video: Boolean,
    recording: Boolean,
    blackbox: Boolean,
    busy: Boolean,
    recStartAt: Long,
    previewOn: Boolean,
    onShoot: (Int) -> Unit,
    onFlip: () -> Unit,
    onMode: (Boolean) -> Unit,
    onEnd: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var heldSec by remember { mutableStateOf(0) }
    var pressing by remember { mutableStateOf(false) }
    // 녹화 중엔 탭 = 정지(길게 눌러도 타이머 없이 정지).
    val currentRecording by rememberUpdatedState(recording)
    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black)
            // 상하 스와이프: 전/후면 전환(녹화·전환 중엔 무시 — onFlip에서 거름).
            .pointerInput(Unit) {
                var dy = 0f
                val threshold = 28.dp.toPx()
                detectVerticalDragGestures(
                    onDragStart = { dy = 0f },
                    onVerticalDrag = { change, delta -> dy += delta; change.consume() },
                    onDragEnd = { if (kotlin.math.abs(dy) >= threshold) onFlip() },
                )
            },
        contentAlignment = Alignment.Center,
    ) {
        // 폰 카메라 미리보기(저화질·초당 약 4장)를 배경으로.
        // 3초 넘게 새 프레임이 없으면(폰 꺼짐·블루투스 끊김) 흐리게 + 안내.
        var stale by remember { mutableStateOf(false) }
        LaunchedEffect(frame) {
            stale = false
            if (frame != null) {
                kotlinx.coroutines.delay(3_000L) // 3초
                stale = true
            }
        }
        if (frame != null) {
            Image(
                bitmap = frame,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                alpha = if (stale) 0.35f else 1f,
                modifier = Modifier.fillMaxSize(),
            )
            if (stale) {
                // 녹화 중 미리보기가 멈추면(동시 지원 안 되는 폰 등) 녹화는 계속되고 있음을 알림.
                CamNote(if (recording) "녹화 중 · 미리보기 멈춤" else "미리보기 연결 끊김")
            }
        } else if (!previewOn) {
            CamNote("미리보기 꺼짐")
        }
        Column(
            // 셔터를 아래쪽에 붙인다(하단 여백은 페이지 점만 피할 정도).
            Modifier.fillMaxSize().padding(top = 14.dp, bottom = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            // 위: 모드 전환(사진 · 동영상) 또는 녹화 경과 시간 + 조작 안내.
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                when {
                    recording -> RecordingBadge(recStartAt, blackbox)
                    busy -> CamNote("전환 중…")
                    else -> Row(
                        Modifier
                            .clip(RoundedCornerShape(24.dp))
                            .background(Color(0x88000000))
                            .padding(horizontal = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        ModeTab("사진", selected = !video) { onMode(false) }
                        Text("·", color = Color.White.copy(alpha = 0.5f), fontSize = 13.sp)
                        ModeTab(if (video && blackbox) "블랙박스" else "동영상", selected = video) { onMode(true) }
                    }
                }
                // 조작 안내: 화면·모드가 바뀔 때 3초만 보이고 사라진다. '저장 중…'은 저장 동안 계속.
                val saving = recording && blackbox && busy
                val hint = when {
                    saving -> "저장 중…"
                    recording && blackbox -> "" // 블랙박스 녹화 중엔 안내 없음
                    recording -> "탭=녹화 정지"
                    video && blackbox -> "" // 녹화·타이머 안내는 동영상 모드에서만
                    video -> "탭=녹화 · 길게=타이머\n"
                    else -> "탭=촬영 · 길게=타이머\n"
                } + if (recording) "" else "상하 스와이프=전/후면"
                var hintShown by remember { mutableStateOf(true) }
                LaunchedEffect(hint) {
                    hintShown = true
                    kotlinx.coroutines.delay(3_000)
                    hintShown = false
                }
                AnimatedVisibility(
                    visible = hint.isNotEmpty() && (saving || hintShown),
                    enter = fadeIn(),
                    exit = fadeOut(),
                ) {
                    Text(
                        hint,
                        color = Color.White.copy(alpha = 0.85f),
                        fontSize = 10.sp,
                        textAlign = TextAlign.Center,
                        // 미리보기 위에서도 읽히게 반투명 배경.
                        modifier = Modifier
                            .background(Color(0x66000000), RoundedCornerShape(8.dp))
                            .padding(horizontal = 6.dp, vertical = 2.dp),
                    )
                }
            }
            // 블랙박스 녹화 중엔 폰 화면과 같은 배치: 왼쪽 ■=끝내기(저장 안 함), 가운데=저장.
            // 양옆 칸은 터치 영역 48dp(WO-V2) — 보이는 ■ 원은 34dp, 칸 사이 여백 대신 칸 안 여백.
            Row(
                verticalAlignment = Alignment.CenterVertically,
            ) {
            Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
                if (recording && blackbox) {
                    Box(
                        Modifier.fillMaxSize().clip(CircleShape)
                            .clickable(enabled = !busy) { onEnd() },
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            Modifier.size(34.dp).clip(CircleShape).background(Color(0x99000000)),
                            contentAlignment = Alignment.Center,
                        ) {
                            Box(Modifier.size(12.dp).clip(RoundedCornerShape(2.dp)).background(Color.White))
                        }
                    }
                }
            }
            // 셔터 버튼(아래): 사진=빨간 원 / 동영상=빨간 원+REC / 녹화 중=빨간 네모(정지).
            Box(
                Modifier
                    .size(77.dp) // 96dp에서 20% 축소
                    .clip(CircleShape)
                    .background(if (busy) Color.White.copy(alpha = 0.4f) else Color.White)
                    .pointerInput(Unit) {
                        detectTapGestures(
                            onPress = {
                                if (currentRecording) {
                                    if (tryAwaitRelease()) onShoot(0) // 녹화 정지
                                    return@detectTapGestures
                                }
                                pressing = true
                                val start = SystemClock.elapsedRealtime()
                                val job = scope.launch {
                                    while (true) {
                                        heldSec =
                                            ((SystemClock.elapsedRealtime() - start) / 1000).toInt()
                                        kotlinx.coroutines.delay(100)
                                    }
                                }
                                val released = tryAwaitRelease()
                                job.cancel()
                                val secs =
                                    ((SystemClock.elapsedRealtime() - start) / 1000).toInt()
                                pressing = false
                                heldSec = 0
                                if (released) onShoot(secs)
                            },
                        )
                    },
                contentAlignment = Alignment.Center,
            ) {
                when {
                    recording && blackbox -> Box(
                        Modifier.size(59.dp).clip(CircleShape).background(Color(0xFFD32F2F)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text("저장", color = Color.White, fontSize = 15.sp,
                            fontWeight = FontWeight.Black)
                    }
                    recording -> Box(
                        Modifier.size(30.dp).clip(RoundedCornerShape(6.dp))
                            .background(Color(0xFFD32F2F)),
                    )
                    video -> Box(
                        Modifier.size(59.dp).clip(CircleShape).background(Color(0xFFD32F2F)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text("REC", color = Color.White, fontSize = 13.sp,
                            fontWeight = FontWeight.Black)
                    }
                    else -> Box(Modifier.size(59.dp).clip(CircleShape).background(Color(0xFFD32F2F)))
                }
            }
            Box(Modifier.size(48.dp))
            }
        }
        // 길게 누르는 동안: 누적 초를 화면 가득 크게(애니메이션) 표시.
        if (pressing && heldSec > 0) {
            Box(
                Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.82f)),
                contentAlignment = Alignment.Center,
            ) {
                AnimatedContent(
                    targetState = heldSec,
                    transitionSpec = {
                        (slideInVertically { h -> h / 2 } + fadeIn()) togetherWith
                            (slideOutVertically { h -> -h / 2 } + fadeOut())
                    },
                    label = "held",
                ) { s ->
                    Text(
                        "$s",
                        color = Color.White,
                        fontSize = 120.sp,
                        fontWeight = FontWeight.Black,
                    )
                }
            }
        }
    }
}

/** 모드 탭 하나 — 선택된 쪽은 굵고 밝게. */
@Composable
private fun ModeTab(label: String, selected: Boolean, onClick: () -> Unit) {
    Box(
        Modifier
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onClick,
            )
            .defaultMinSize(minWidth = 48.dp, minHeight = 48.dp) // 최소 터치 영역(WO-V2)
            .padding(horizontal = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            color = if (selected) Color.White else Color.White.copy(alpha = 0.5f),
            fontSize = 13.sp,
            fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal,
        )
    }
}

/** 녹화 중 표시: 빨간 점 + 경과 시간(mm:ss). 블랙박스면 앞에 BB. */
@Composable
private fun RecordingBadge(startAt: Long, blackbox: Boolean = false) {
    var now by remember { mutableStateOf(SystemClock.elapsedRealtime()) }
    LaunchedEffect(startAt) {
        while (true) {
            now = SystemClock.elapsedRealtime()
            kotlinx.coroutines.delay(500)
        }
    }
    val sec = ((now - startAt) / 1000).coerceAtLeast(0)
    Row(
        Modifier
            .clip(RoundedCornerShape(14.dp))
            .background(Color(0x88000000))
            .padding(horizontal = 10.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box(Modifier.size(9.dp).clip(CircleShape).background(Color(0xFFFF1744)))
        Text(
            (if (blackbox) "BB " else "") + "%02d:%02d".format(sec / 60, sec % 60),
            color = Color.White,
            fontSize = 13.sp,
            fontWeight = FontWeight.Bold,
        )
    }
}

/** 카메라 화면 위 짧은 안내(반투명 배경). */
@Composable
private fun CamNote(text: String) {
    Text(
        text,
        color = Color.White,
        fontSize = 12.sp,
        modifier = Modifier
            .background(Color(0x99000000), RoundedCornerShape(10.dp))
            .padding(horizontal = 10.dp, vertical = 4.dp),
    )
}

@Composable
private fun PillButton(label: String, color: Color, onClick: () -> Unit) {
    Box(
        Modifier
            .clip(CircleShape)
            .background(color)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
            ) { onClick() }
            .defaultMinSize(minHeight = 48.dp) // 최소 터치 영역(WO-V2)
            .padding(horizontal = 18.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(label, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Bold)
    }
}

/** '방금 / N분 전 / N시간 M분 전'. */
private fun elapsedText(now: Long, at: Long): String {
    val min = ((now - at).coerceAtLeast(0L) / 60_000L).toInt()
    return when {
        min < 1 -> "방금"
        min < 60 -> "${min}분 전"
        min % 60 == 0 -> "${min / 60}시간 전"
        else -> "${min / 60}시간 ${min % 60}분 전"
    }
}

/** 앰비언트(화면 꺼짐)·어둠 요약 화면 — 위 시계, 가운데 조과 수, 아래 마지막 조과 경과를 흐리게(저전력·번인 방지). */
@Composable
private fun AmbientOverlay(
    names: List<String>,
    counts: List<Int>,
    now: Long,
    showClock: Boolean,
    lastCatchAt: Long,
) {
    val context = LocalContext.current
    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black)
            // 어둠 상태의 첫 입력은 '깨우기'로만 소비(밑의 카운터 오증가 방지).
            .pointerInput(Unit) { detectTapGestures {} },
    ) {
        val dim = Color.White.copy(alpha = 0.6f)
        // 시계: 화면 최상단 중앙.
        if (showClock) {
            val pattern = if (android.text.format.DateFormat.is24HourFormat(context)) "HH:mm" else "h:mm"
            Text(
                SimpleDateFormat(pattern, Locale.getDefault()).format(Date(now)),
                color = dim,
                fontSize = 14.sp,
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 8.dp),
            )
        }
        // 조과 수: 정중앙.
        if (names.isEmpty()) {
            Text("낚.다", color = dim, fontSize = 18.sp, modifier = Modifier.align(Alignment.Center))
        } else Row(
            Modifier.align(Alignment.Center),
            horizontalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            for (i in names.indices.take(2)) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        names[i],
                        color = dim.copy(alpha = 0.45f),
                        fontSize = 12.sp,
                        maxLines = 1,
                    )
                    Text(
                        "${counts.getOrElse(i) { 0 }}",
                        color = dim,
                        fontSize = 40.sp,
                        fontWeight = FontWeight.Bold,
                    )
                }
            }
        }
        // 마지막 조과 경과: 아래쪽 중앙.
        if (lastCatchAt > 0L) {
            Text(
                elapsedText(now, lastCatchAt),
                color = dim.copy(alpha = 0.45f),
                fontSize = 12.sp,
                modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 14.dp),
            )
        }
    }
}

/** 하단 페이지 인디케이터(스와이프로 여러 페이지가 있음을 알림). */
@Composable
private fun PageDots(count: Int, current: Int, modifier: Modifier = Modifier) {
    Row(
        modifier.padding(bottom = 3.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        for (i in 0 until count) {
            Box(
                Modifier
                    .size(if (i == current) 6.dp else 5.dp)
                    .clip(CircleShape)
                    .background(
                        if (i == current) Color.White else Color.White.copy(alpha = 0.4f)),
            )
        }
    }
}

/**
 * 그래프 페이지 — 시간대별 조과(어종별 그룹 막대) 위에 조위(코사인 보간 S곡선)를 겹쳐 그린다.
 * 색은 카운터 좌/우 영역 색과 동일(어종 순서 일치)해 한눈에 대응된다.
 */
@Composable
private fun ChartScreen(
    names: List<String>,
    hours: List<IntArray>,
    tideMins: List<Int>,
    tideLevels: List<Int>,
    colorIdx: IntArray,
) {
    Box(
        Modifier.fillMaxSize().background(Color.Black),
        contentAlignment = Alignment.Center,
    ) {
        if (names.isEmpty() || hours.isEmpty()) {
            Text(
                "그래프 대기 중\n(카운터 세션 필요)",
                color = Color.White,
                textAlign = TextAlign.Center,
                fontSize = 13.sp,
            )
            return@Box
        }
        val seriesColors = names.indices.map {
            PALETTE[(colorIdx.getOrElse(it) { it * 5 }) % PALETTE.size]
        }
        Column(
            // 둥근 화면: 그래프 아래쪽 모서리(축 라벨)가 원 밖으로 잘리지 않게 좌우를 넉넉히.
            Modifier.fillMaxSize().padding(horizontal = 26.dp, vertical = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text("시간대별 조과", color = Color.White.copy(alpha = 0.9f), fontSize = 12.sp)
            Spacer(Modifier.height(2.dp))
            Canvas(Modifier.fillMaxWidth().weight(1f)) {
                drawCatchTide(hours, tideMins, tideLevels, seriesColors)
            }
            Spacer(Modifier.height(2.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (i in names.indices) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(8.dp).clip(CircleShape).background(seriesColors[i]))
                        Spacer(Modifier.width(3.dp))
                        Text(
                            names[i],
                            color = Color.White.copy(alpha = 0.85f),
                            fontSize = 10.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}

/** 조위+시간당 조과 막대를 Canvas에 그린다(폰 CatchTideChart의 워치용 축소 포팅). */
private fun DrawScope.drawCatchTide(
    hours: List<IntArray>,
    tideMins: List<Int>,
    tideLevels: List<Int>,
    colors: List<Color>,
) {
    // 조위 점(분, cm) — 시간 순 정렬.
    val tide = ArrayList<Pair<Int, Int>>()
    for (i in tideMins.indices) if (i < tideLevels.size) tide.add(tideMins[i] to tideLevels[i])
    tide.sortBy { it.first }

    // x 범위: 조위 시각 + 조과가 있는 시(hour)들을 포함, 최소 3시간.
    val mins = ArrayList<Int>()
    for (p in tide) mins.add(p.first)
    for (arr in hours) for (h in 0..23) if (arr[h] > 0) { mins.add(h * 60); mins.add(h * 60 + 60) }
    var startMin: Int
    var endMin: Int
    if (mins.isEmpty()) {
        startMin = 300; endMin = 960
    } else {
        val lo = mins.minOrNull() ?: 0
        val hi = mins.maxOrNull() ?: 0
        startMin = (lo / 60) * 60
        endMin = ((hi + 59) / 60) * 60
        if (endMin - startMin < 180) endMin = startMin + 180
        startMin = startMin.coerceIn(0, 1440); endMin = endMin.coerceIn(0, 1440)
    }
    val span = endMin - startMin
    if (span <= 0) return

    val txt = Color.White.copy(alpha = 0.6f)
    val centerPaint = android.graphics.Paint().apply {
        color = txt.toArgb(); textSize = 10.sp.toPx(); isAntiAlias = true
        textAlign = android.graphics.Paint.Align.CENTER
    }
    val rightPaint = android.graphics.Paint().apply {
        color = txt.toArgb(); textSize = 10.sp.toPx(); isAntiAlias = true
        textAlign = android.graphics.Paint.Align.RIGHT
    }
    var maxCount = 1
    for (arr in hours) for (v in arr) if (v > maxCount) maxCount = v
    // 여백은 라벨 글자 크기(시스템 글꼴 크기 반영)로 계산 — 큰 글꼴에서도 라벨이 잘리지 않게.
    val textH = centerPaint.textSize
    val padL = rightPaint.measureText("$maxCount") + 4.dp.toPx()
    val padR = centerPaint.measureText("24") / 2 + 2.dp.toPx()
    val padT = textH * 0.4f
    val padB = textH + 4.dp.toPx()
    val plotW = size.width - padL - padR
    val plotH = size.height - padT - padB
    if (plotW <= 0 || plotH <= 0) return
    val base = padT + plotH
    fun xOf(minute: Int) = padL + plotW * (minute - startMin) / span

    val grid = Color.White.copy(alpha = 0.12f)

    // 시간 그리드 + 3시간마다 라벨(라벨끼리 겹칠 만큼 좁으면 6시간마다).
    val hourPx = plotW * 60f / span
    val labelStep = if (centerPaint.measureText("24") + 4.dp.toPx() <= hourPx * 3) 3 else 6
    var h = (startMin + 59) / 60
    while (h * 60 <= endMin) {
        val x = xOf(h * 60)
        drawLine(grid, Offset(x, padT), Offset(x, base), strokeWidth = 1f)
        if (h % labelStep == 0) {
            drawContext.canvas.nativeCanvas.drawText("$h", x, size.height - 2.dp.toPx(), centerPaint)
        }
        h++
    }

    // 어종별 그룹 막대.
    val n = hours.size
    if (n > 0) {
        var hh = startMin / 60
        while (hh * 60 < endMin) {
            val x0 = xOf(hh * 60); val x1 = xOf(hh * 60 + 60)
            val slotW = x1 - x0
            if (slotW > 2) {
                val sidePad = 2f
                val bw = (slotW - sidePad * 2) / n
                for (i in 0 until n) {
                    val cnt = hours[i].getOrElse(hh) { 0 }
                    if (cnt > 0) {
                        val left = x0 + sidePad + i * bw + 0.5f
                        val right = left + bw - 1f
                        if (right > left) {
                            val top = base - plotH * (cnt.toFloat() / maxCount)
                            drawRoundRect(
                                color = colors.getOrElse(i) { Color.Gray },
                                topLeft = Offset(left, top),
                                size = Size(right - left, base - top),
                                cornerRadius = CornerRadius(1.5f, 1.5f),
                            )
                        }
                    }
                }
            }
            hh++
        }
    }
    // y축 0 / 최대 마리수.
    drawContext.canvas.nativeCanvas.drawText("0", padL - 3f, base, rightPaint)
    drawContext.canvas.nativeCanvas.drawText("$maxCount", padL - 3f, padT + rightPaint.textSize * 0.8f, rightPaint)

    // 조위 곡선 + 꼭지점 cm 라벨.
    if (tide.size >= 2) {
        var minL = tide[0].second; var maxL = tide[0].second
        for (p in tide) {
            if (p.second < minL) minL = p.second
            if (p.second > maxL) maxL = p.second
        }
        if (maxL == minL) maxL = minL + 1
        fun levelAt(minute: Int): Float {
            if (minute <= tide.first().first) return tide.first().second.toFloat()
            if (minute >= tide.last().first) return tide.last().second.toFloat()
            for (i in 0 until tide.size - 1) {
                val a = tide[i]; val b = tide[i + 1]
                if (minute >= a.first && minute <= b.first) {
                    val f = (minute - a.first).toFloat() / (b.first - a.first)
                    val c = ((1 - cos(Math.PI * f)) / 2).toFloat()
                    return a.second + (b.second - a.second) * c
                }
            }
            return tide.last().second.toFloat()
        }
        // 조위 값 라벨(10sp): 만조는 점 위, 간조는 점 아래에 둔다 — 곡선과 겹치지 않게.
        // 곡선은 위·아래로 라벨 한 줄만큼 띄운 범위에 그려 라벨 자리를 확보한다.
        val tidePaint = android.graphics.Paint(centerPaint).apply { textSize = 10.sp.toPx() }
        val gap = 3.dp.toPx()
        val labelH = tidePaint.textSize
        val curveTop = padT + labelH + gap
        val curveH = (plotH - 2 * (labelH + gap)).coerceAtLeast(1f)
        fun yOf(lv: Float) = curveTop + curveH * (1 - (lv - minL) / (maxL - minL))
        val tideColor = Color(0xFF4FC3F7)
        val line = Path(); val fill = Path(); var started = false
        var x = 0f
        while (x <= plotW) {
            val minute = (startMin + span * (x / plotW)).toInt()
            val y = yOf(levelAt(minute))
            val px = padL + x
            if (!started) {
                line.moveTo(px, y); fill.moveTo(px, base); fill.lineTo(px, y); started = true
            } else {
                line.lineTo(px, y); fill.lineTo(px, y)
            }
            x += 2f
        }
        fill.lineTo(padL + plotW, base); fill.close()
        drawPath(fill, tideColor.copy(alpha = 0.16f))
        drawPath(line, tideColor.copy(alpha = 0.8f), style = Stroke(width = 2f))
        for ((i, p) in tide.withIndex()) {
            if (p.first < startMin || p.first > endMin) continue
            val cx = xOf(p.first); val cy = yOf(p.second.toFloat())
            drawCircle(tideColor, radius = 2.5f, center = Offset(cx, cy))
            // 이웃 점보다 높으면 만조(라벨 위), 낮으면 간조(라벨 아래).
            val nb = tide.getOrNull(i - 1) ?: tide.getOrNull(i + 1)
            val high = nb == null || p.second >= nb.second
            val ty = if (high) cy - gap else cy + gap + labelH * 0.8f
            val half = tidePaint.measureText("${p.second}") / 2
            val tx = cx.coerceIn(padL + half, (size.width - half).coerceAtLeast(padL + half))
            drawContext.canvas.nativeCanvas.drawText("${p.second}", tx, ty, tidePaint)
        }
    }
}

/** 폰으로 보낼 조과 명령 1건(대기열 항목). id=설치ID-순번, sp=어종명, t=누른 시각. */
private data class WatchOp(val id: String, val op: String, val i: Int, val sp: String?, val t: Long)
