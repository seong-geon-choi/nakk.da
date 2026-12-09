package com.sgchoisg.nakkda

import android.app.Activity
import android.content.*
import android.content.pm.ServiceInfo
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.view.KeyEvent
import androidx.core.view.WindowCompat
import androidx.documentfile.provider.DocumentFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

class MainActivity : FlutterActivity() {

    private val mediaChannelName = "com.sgchoisg.nakkda/media"
    private val accessibilityChannelName = "com.sgchoisg.nakkda/accessibility"
    private val arChannelName = "com.sgchoisg.nakkda/ar"
    private val safChannelName = "com.sgchoisg.nakkda/saf"
    private val btRemoteChannelName = "com.sgchoisg.nakkda/btremote"

    private var accessibilityChannel: MethodChannel? = null
    private var btRemoteChannel: MethodChannel? = null
    private var catchEventsChannel: MethodChannel? = null
    // 설정 화면의 "키 등록" 중에만 켜지는 캡처 세션/플래그.
    private var captureSession: MediaButtonSession? = null
    @Volatile private var captureActive = false
    private var pendingArResult: MethodChannel.Result? = null
    private var pendingGalleryResult: MethodChannel.Result? = null
    private var pendingMediaResult: MethodChannel.Result? = null
    private var pendingSafResult: MethodChannel.Result? = null
    // 설정 화면 조과 효과음 미리듣기용 TTS(서비스와 별개, 지연 생성).
    private var previewTts: TextToSpeech? = null
    private var previewTtsReady = false
    private var previewPlayer: MediaPlayer? = null
    // 초기화 완료 전 들어온 요청(미리듣기/음성목록)을 보관했다가 준비되면 실행.
    private val pendingTtsActions = ArrayList<(TextToSpeech) -> Unit>()

    companion object {
        private const val AR_REQUEST_CODE = 1001
        private const val GALLERY_PICK_REQUEST_CODE = 1002
        private const val SAF_FOLDER_REQUEST_CODE = 1003
        private const val GALLERY_MEDIA_REQUEST_CODE = 1004
    }

    private val voiceResultReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val text = intent.getStringExtra("result") ?: return
            runOnUiThread {
                accessibilityChannel?.invokeMethod("onVoiceResult", text)
            }
        }
    }

    // 조과 집계 변경(알림 +1·블루투스 리모컨 등) → Flutter 지도/차트 즉시 갱신용.
    private val catchCountsReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            runOnUiThread { catchEventsChannel?.invokeMethod("countsChanged", null) }
        }
    }

    // Android 15(SDK 35)부터 targetSdk 35 앱은 edge-to-edge가 기본 강제됨.
    // 명시적으로 선언하지 않으면 시스템이 구버전 호환 경로(지원 중단된
    // setStatusBarColor 등)로 폴백하므로, 여기서 직접 선언해 그 경로를 피한다.
    // FlutterActivity가 ComponentActivity가 아닌 순수 Activity라
    // androidx.activity의 enableEdgeToEdge() 헬퍼는 못 쓰고, 그 헬퍼가
    // 내부적으로 하는 것과 동일한 WindowCompat 호출을 직접 한다.
    override fun onCreate(savedInstanceState: Bundle?) {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        super.onCreate(savedInstanceState)
        // 블루투스 리모컨 카운트 기본값(연동 ON + 이전곡/다음곡/재생정지 매핑) 최초 1회 시드.
        CatchLogService.seedBtDefaults(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        VideoTools.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        TideAlarm.attach(this, flutterEngine.dartExecutor.binaryMessenger)

        // ── 미디어 채널 (사진 저장 / 갤러리 피커) ─────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mediaChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                // 사진·영상 공유 — 시스템 공유 창에서 카카오톡·밴드·메일 등을 고른다.
                "shareFiles" -> {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    val mimes = call.argument<List<String>>("mimes") ?: emptyList()
                    try {
                        shareFiles(paths, mimes, call.argument<String>("text"), call.argument<String>("subject"))
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("SHARE_FAILED", e.message, null)
                    }
                }
                "saveToGallery" -> {
                    val sourcePath = call.argument<String>("path")
                    val relativePath = call.argument<String>("relativePath") ?: "DCIM/nakkda"
                    if (sourcePath == null) {
                        result.error("INVALID_ARG", "path is null", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val sourceFile = File(sourcePath)
                        val lowerName = sourceFile.name.lowercase()
                        val isVideo = lowerName.endsWith(".mp4") || lowerName.endsWith(".mov") ||
                            lowerName.endsWith(".3gp") || lowerName.endsWith(".mkv")
                        val mimeType: String
                        val ext: String
                        val mediaUri: android.net.Uri
                        val displayNameKey: String
                        val mimeTypeKey: String
                        val relativePathKey: String
                        val isPendingKey: String
                        val dataKey: String
                        if (isVideo) {
                            mimeType = "video/mp4"
                            ext = ".mp4"
                            mediaUri = MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                            displayNameKey = MediaStore.Video.Media.DISPLAY_NAME
                            mimeTypeKey = MediaStore.Video.Media.MIME_TYPE
                            relativePathKey = MediaStore.Video.Media.RELATIVE_PATH
                            isPendingKey = MediaStore.Video.Media.IS_PENDING
                            dataKey = MediaStore.Video.Media.DATA
                        } else {
                            val isPng = lowerName.endsWith(".png")
                            mimeType = if (isPng) "image/png" else "image/jpeg"
                            ext = if (isPng) ".png" else ".jpg"
                            mediaUri = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                            displayNameKey = MediaStore.Images.Media.DISPLAY_NAME
                            mimeTypeKey = MediaStore.Images.Media.MIME_TYPE
                            relativePathKey = MediaStore.Images.Media.RELATIVE_PATH
                            isPendingKey = MediaStore.Images.Media.IS_PENDING
                            dataKey = MediaStore.Images.Media.DATA
                        }
                        // 파일명은 촬영 시각 기준(없으면 현재). 대기열 일괄 처리 시 현재 시각을
                        // 쓰면 여러 장이 같은 이름→중복("NAME (1)") 괄호명이 되어 메모 파싱이
                        // 깨지므로, 호출측이 넘긴 촬영 시각을 쓴다. 밀리초까지 포함해 고유화.
                        val tsMillis = call.argument<Number>("timestampMillis")?.toLong()
                        val whenDate = if (tsMillis != null) Date(tsMillis) else Date()
                        val dateStr =
                            SimpleDateFormat("yyyyMMdd_HHmmss_SSS", Locale.US).format(whenDate)
                        val displayName = "NAKKDA_$dateStr$ext"

                        val values = ContentValues().apply {
                            put(displayNameKey, displayName)
                            put(mimeTypeKey, mimeType)
                            put(relativePathKey, "$relativePath/")
                            put(isPendingKey, 1)
                        }
                        val uri = contentResolver.insert(mediaUri, values)
                        if (uri == null) {
                            result.error("INSERT_FAILED", "MediaStore insert returned null", null)
                            return@setMethodCallHandler
                        }
                        val out = contentResolver.openOutputStream(uri)
                        if (out == null) {
                            contentResolver.delete(uri, null, null)
                            result.error("STREAM_FAILED", "openOutputStream returned null", null)
                            return@setMethodCallHandler
                        }
                        out.use { sourceFile.inputStream().copyTo(it) }

                        values.clear()
                        values.put(isPendingKey, 0)
                        contentResolver.update(uri, values, null, null)

                        if (isVideo) {
                            // 동영상은 content URI 반환 (ExoPlayer가 file:// 경로로 접근 불가)
                            result.success(uri.toString())
                        } else {
                            var filePath: String? = null
                            contentResolver.query(
                                uri, arrayOf(dataKey), null, null, null
                            )?.use { cursor ->
                                if (cursor.moveToFirst()) {
                                    filePath = cursor.getString(cursor.getColumnIndexOrThrow(dataKey))
                                }
                            }
                            if (filePath.isNullOrEmpty()) {
                                val base = Environment.getExternalStorageDirectory().absolutePath
                                filePath = "$base/$relativePath/$displayName"
                            }
                            val finalPath = filePath
                            if (finalPath != null) {
                                MediaScannerConnection.scanFile(
                                    applicationContext, arrayOf(finalPath), arrayOf(mimeType), null
                                )
                            }
                            result.success(filePath)
                        }
                    } catch (e: Exception) {
                        result.error("SAVE_ERROR", e.message, null)
                    }
                }
                "pickGalleryImage" -> {
                    if (pendingGalleryResult != null) {
                        result.error("BUSY", "Gallery pick already in progress", null)
                        return@setMethodCallHandler
                    }
                    pendingGalleryResult = result
                    val intent = Intent(Intent.ACTION_PICK, MediaStore.Images.Media.EXTERNAL_CONTENT_URI)
                    @Suppress("DEPRECATION")
                    startActivityForResult(intent, GALLERY_PICK_REQUEST_CODE)
                }
                "pickGalleryMedia" -> {
                    if (pendingMediaResult != null) {
                        result.error("BUSY", "Media pick already in progress", null)
                        return@setMethodCallHandler
                    }
                    pendingMediaResult = result
                    val mimeFilter = call.argument<String>("mimeFilter") ?: "*/*"
                    val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
                        if (mimeFilter == "*/*") {
                            type = "*/*"
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
                        } else {
                            type = mimeFilter
                        }
                    }
                    @Suppress("DEPRECATION")
                    startActivityForResult(intent, GALLERY_MEDIA_REQUEST_CODE)
                }
                "scanPhotosByDate" -> {
                    val year  = call.argument<Int>("year")  ?: return@setMethodCallHandler result.error("ARG", "year missing", null)
                    val month = call.argument<Int>("month") ?: return@setMethodCallHandler result.error("ARG", "month missing", null)
                    val day   = call.argument<Int>("day")   ?: return@setMethodCallHandler result.error("ARG", "day missing", null)
                    val cal = java.util.Calendar.getInstance()
                    cal.set(year, month - 1, day, 0, 0, 0); cal.set(java.util.Calendar.MILLISECOND, 0)
                    val startMs = cal.timeInMillis
                    cal.set(year, month - 1, day, 23, 59, 59); cal.set(java.util.Calendar.MILLISECOND, 999)
                    val endMs = cal.timeInMillis
                    android.util.Log.d("ScanPhotos", "scan $year-$month-$day startMs=$startMs endMs=$endMs")
                    // 전체 사진 및 DATE_TAKEN 샘플 로깅
                    contentResolver.query(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        arrayOf(MediaStore.Images.Media._ID, MediaStore.Images.Media.DATE_TAKEN),
                        null, null, "${MediaStore.Images.Media.DATE_TAKEN} DESC"
                    )?.use { c ->
                        android.util.Log.d("ScanPhotos", "total=${c.count}")
                        val dtCol = c.getColumnIndex(MediaStore.Images.Media.DATE_TAKEN)
                        var n = 0; while (c.moveToNext() && n < 5) { android.util.Log.d("ScanPhotos", "  sample=${c.getLong(dtCol)}"); n++ }
                    }
                    val items = mutableListOf<Map<String, Any?>>()
                    contentResolver.query(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        arrayOf(MediaStore.Images.Media._ID, MediaStore.Images.Media.DATE_TAKEN, MediaStore.Images.Media.DATA),
                        "${MediaStore.Images.Media.DATE_TAKEN} BETWEEN ? AND ?",
                        arrayOf(startMs.toString(), endMs.toString()),
                        "${MediaStore.Images.Media.DATE_TAKEN} ASC"
                    )?.use { cursor ->
                        android.util.Log.d("ScanPhotos", "matched=${cursor.count}")
                        val idCol = cursor.getColumnIndex(MediaStore.Images.Media._ID)
                        val dtCol = cursor.getColumnIndex(MediaStore.Images.Media.DATE_TAKEN)
                        val dataCol = cursor.getColumnIndex(MediaStore.Images.Media.DATA)
                        while (cursor.moveToNext()) {
                            val id = cursor.getLong(idCol)
                            val dateTaken = cursor.getLong(dtCol)
                            if (dateTaken == 0L) continue
                            val filePath = if (dataCol >= 0) cursor.getString(dataCol) else null
                            val contentUri = android.content.ContentUris.withAppendedId(
                                MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
                            var gpsLat: Double? = null; var gpsLng: Double? = null
                            try {
                                val exifUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
                                    MediaStore.setRequireOriginal(contentUri) else contentUri
                                contentResolver.openInputStream(exifUri)?.use { stream ->
                                    val exif = android.media.ExifInterface(stream)
                                    val latStr = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LATITUDE)
                                    val lngStr = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LONGITUDE)
                                    val latRef = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LATITUDE_REF)
                                    val lngRef = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LONGITUDE_REF)
                                    if (latStr != null && lngStr != null) {
                                        var lat = parseDms(latStr); var lng = parseDms(lngStr)
                                        if (latRef?.uppercase() == "S") lat = -lat
                                        if (lngRef?.uppercase() == "W") lng = -lng
                                        if (lat != 0.0 || lng != 0.0) { gpsLat = lat; gpsLng = lng }
                                    }
                                }
                            } catch (_: Exception) {}
                            items.add(mapOf("contentUri" to contentUri.toString(), "path" to filePath, "dateTaken" to dateTaken, "lat" to gpsLat, "lng" to gpsLng))
                        }
                    }
                    android.util.Log.d("ScanPhotos", "result=${items.size}")
                    result.success(items)
                }
                "copyContentUriToCache" -> {
                    val uriStr = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                    result.success(copyUriToCache(Uri.parse(uriStr)))
                }
                "getBuildInfo" -> {
                    result.success(mapOf(
                        "version"   to BuildConfig.VERSION_NAME,
                        "buildTime" to BuildConfig.BUILD_TIME
                    ))
                }
                else -> result.notImplemented()
                }
            }

        // ── AR 측정 채널 ─────────────────────────────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, arChannelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "launchArMeasure") {
                    val watermarkEnabled = call.argument<Boolean>("watermarkEnabled") ?: false
                    pendingArResult = result
                    @Suppress("DEPRECATION")
                    startActivityForResult(
                        Intent(this, ArMeasureActivity::class.java).apply {
                            putExtra(ArMeasureActivity.EXTRA_WATERMARK_ENABLED, watermarkEnabled)
                            call.argument<String>("wmJson")?.let { putExtra("wmJson", it) }
                        },
                        AR_REQUEST_CODE
                    )
                } else {
                    result.notImplemented()
                }
            }

        // ── SAF 채널 (Storage Access Framework) ─────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, safChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickFolder" -> {
                        if (pendingSafResult != null) {
                            result.error("BUSY", "Folder pick already in progress", null)
                            return@setMethodCallHandler
                        }
                        pendingSafResult = result
                        val initialPath = call.argument<String>("initialPath")
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                     Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                     Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                            try {
                                val docId = if (initialPath != null) {
                                    val rel = initialPath.removePrefix("/storage/emulated/0/")
                                    "primary:$rel"
                                } else {
                                    "primary:Documents"
                                }
                                putExtra(DocumentsContract.EXTRA_INITIAL_URI,
                                    DocumentsContract.buildDocumentUri(
                                        "com.android.externalstorage.documents", docId))
                            } catch (_: Exception) {}
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, SAF_FOLDER_REQUEST_CODE)
                    }
                    "ensureDefaultFolder" -> {
                        val rel = call.argument<String>("relativePath") ?: "Documents/nakkda"
                        result.success(ensurePublicFolder(rel))
                    }
                    "readTextFile" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        val filename = call.argument<String>("filename") ?: return@setMethodCallHandler result.error("ARG", "filename missing", null)
                        result.success(safReadFile(uri, filename))
                    }
                    "writeTextFile" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        val filename = call.argument<String>("filename") ?: return@setMethodCallHandler result.error("ARG", "filename missing", null)
                        val content = call.argument<String>("content") ?: return@setMethodCallHandler result.error("ARG", "content missing", null)
                        safWriteFile(uri, filename, content)
                        result.success(null)
                    }
                    "appendTextFile" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        val filename = call.argument<String>("filename") ?: return@setMethodCallHandler result.error("ARG", "filename missing", null)
                        val content = call.argument<String>("content") ?: return@setMethodCallHandler result.error("ARG", "content missing", null)
                        val existing = safReadFile(uri, filename) ?: ""
                        safWriteFile(uri, filename, existing + content)
                        result.success(null)
                    }
                    "fileExists" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        val filename = call.argument<String>("filename") ?: return@setMethodCallHandler result.error("ARG", "filename missing", null)
                        result.success(safFileExists(uri, filename))
                    }
                    "listMdFiles" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        result.success(safListMdFiles(uri))
                    }
                    "getFilesModifiedTimes" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        // 폴더를 단일 쿼리로 열거해 전체 자식의 수정시간을 한 번에 가져온다.
                        // (파일별 findFile = 매번 폴더 전체 스캔이라 O(N^2)로 느렸음)
                        result.success(safChildModifiedTimes(uri))
                    }
                    "ensureFolder" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        safEnsureNoMedia(uri)
                        result.success(null)
                    }
                    "deleteFile" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        val filename = call.argument<String>("filename") ?: return@setMethodCallHandler result.error("ARG", "filename missing", null)
                        safDeleteFile(uri, filename)
                        result.success(null)
                    }
                    "renameFile" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        val oldFilename = call.argument<String>("oldFilename") ?: return@setMethodCallHandler result.error("ARG", "oldFilename missing", null)
                        val newFilename = call.argument<String>("newFilename") ?: return@setMethodCallHandler result.error("ARG", "newFilename missing", null)
                        safRenameFile(uri, oldFilename, newFilename)
                        result.success(null)
                    }
                    "copyFile" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        val srcFilename = call.argument<String>("srcFilename") ?: return@setMethodCallHandler result.error("ARG", "srcFilename missing", null)
                        val dstFilename = call.argument<String>("dstFilename") ?: return@setMethodCallHandler result.error("ARG", "dstFilename missing", null)
                        val content = safReadFile(uri, srcFilename)
                        if (content != null) safWriteFile(uri, dstFilename, content)
                        result.success(null)
                    }
                    "getDisplayPath" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        result.success(safGetDisplayPath(uri))
                    }
                    "hasPermission" -> {
                        // 저장 폴더(SAF tree URI)에 쓰기 권한이 아직 유효한지 실시간 확인.
                        // 재설치·권한 회수로 영속 권한이 유실되면 false → 앱이 재설정을 안내.
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        val ok = try {
                            val tree = DocumentFile.fromTreeUri(this, Uri.parse(uri))
                            tree != null && tree.canWrite()
                        } catch (_: Exception) { false }
                        result.success(ok)
                    }
                    "copyFileToSafFolder" -> {
                        val sourcePath = call.argument<String>("sourcePath") ?: return@setMethodCallHandler result.error("ARG", "sourcePath missing", null)
                        val folderUri  = call.argument<String>("folderUri")  ?: return@setMethodCallHandler result.error("ARG", "folderUri missing", null)
                        val filename   = call.argument<String>("filename")   ?: return@setMethodCallHandler result.error("ARG", "filename missing", null)
                        try {
                            val root = DocumentFile.fromTreeUri(this, Uri.parse(folderUri))
                            val sub  = root?.findFile("photos") ?: root?.createDirectory("photos")
                            val dest = sub?.findFile(filename)  ?: sub?.createFile("image/jpeg", filename)
                            if (dest == null) { result.error("CREATE_FAILED", "cannot create file", null); return@setMethodCallHandler }
                            java.io.FileInputStream(java.io.File(sourcePath)).use { inp ->
                                contentResolver.openOutputStream(dest.uri)?.use { out -> inp.copyTo(out) }
                            }
                            result.success(null)
                        } catch (e: Exception) { result.error("COPY_ERROR", e.message, null) }
                    }
                    "readSafImage" -> {
                        val folderUri = call.argument<String>("folderUri") ?: return@setMethodCallHandler result.error("ARG", "folderUri missing", null)
                        val subpath   = call.argument<String>("subpath")   ?: return@setMethodCallHandler result.error("ARG", "subpath missing", null)
                        try {
                            var node = DocumentFile.fromTreeUri(this, Uri.parse(folderUri))
                            for (part in subpath.split("/")) { node = node?.findFile(part) }
                            val bytes = node?.let { contentResolver.openInputStream(it.uri)?.use { s -> s.readBytes() } }
                            result.success(bytes)
                        } catch (e: Exception) { result.error("READ_ERROR", e.message, null) }
                    }
                    "readImageViaMediaStore" -> {
                        val path = call.argument<String>("path") ?: return@setMethodCallHandler result.error("ARG", "path missing", null)
                        try {
                            result.success(readImageBytesViaMediaStore(path))
                        } catch (e: Exception) { result.error("READ_ERROR", e.message, null) }
                    }
                    "listPhotosFolder" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        val photosFolder = safFolder(uri)?.findFile("photos")
                        val names = photosFolder?.listFiles()
                            ?.filter { it.isFile }
                            ?.mapNotNull { it.name }
                            ?: emptyList<String>()
                        result.success(names)
                    }
                    "deletePhotoFile" -> {
                        val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.error("ARG", "uri missing", null)
                        val filename = call.argument<String>("filename") ?: return@setMethodCallHandler result.error("ARG", "filename missing", null)
                        safFolder(uri)?.findFile("photos")?.findFile(filename)?.delete()
                        result.success(null)
                    }
                    "writePhotoBytes" -> {
                        val folderUri = call.argument<String>("folderUri") ?: return@setMethodCallHandler result.error("ARG", "folderUri missing", null)
                        val filename  = call.argument<String>("filename")  ?: return@setMethodCallHandler result.error("ARG", "filename missing", null)
                        val bytes     = call.argument<ByteArray>("bytes")  ?: return@setMethodCallHandler result.error("ARG", "bytes missing", null)
                        try {
                            val root = DocumentFile.fromTreeUri(this, Uri.parse(folderUri))
                            val sub  = root?.findFile("photos") ?: root?.createDirectory("photos")
                            val mime = if (filename.endsWith(".mp4")) "video/mp4" else "image/jpeg"
                            val dest = sub?.findFile(filename) ?: sub?.createFile(mime, filename)
                            if (dest == null) { result.error("CREATE_FAILED", "cannot create file", null); return@setMethodCallHandler }
                            contentResolver.openOutputStream(dest.uri)?.use { out -> out.write(bytes) }
                            result.success(null)
                        } catch (e: Exception) { result.error("WRITE_ERROR", e.message, null) }
                    }
                    "readExifGps" -> {
                        val path = call.argument<String>("path") ?: return@setMethodCallHandler result.error("ARG", "path missing", null)
                        android.util.Log.d("ExifGps", "readExifGps path=$path")
                        android.util.Log.d("ExifGps", "file exists=${java.io.File(path).exists()}, size=${java.io.File(path).length()}")
                        try {
                            val exif = android.media.ExifInterface(path)
                            val latStr = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LATITUDE)
                            val latRef = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LATITUDE_REF)
                            val lngStr = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LONGITUDE)
                            val lngRef = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LONGITUDE_REF)
                            android.util.Log.d("ExifGps", "latStr=$latStr latRef=$latRef lngStr=$lngStr lngRef=$lngRef")
                            if (latStr == null || lngStr == null) {
                                android.util.Log.d("ExifGps", "no GPS attributes, returning null")
                                result.success(null)
                                return@setMethodCallHandler
                            }
                            var lat = parseDms(latStr)
                            var lng = parseDms(lngStr)
                            if (latRef?.uppercase() == "S") lat = -lat
                            if (lngRef?.uppercase() == "W") lng = -lng
                            android.util.Log.d("ExifGps", "parsed lat=$lat lng=$lng")
                            if (lat == 0.0 && lng == 0.0) {
                                android.util.Log.d("ExifGps", "lat/lng both 0.0, returning null")
                                result.success(null)
                            } else {
                                android.util.Log.d("ExifGps", "success lat=$lat lng=$lng")
                                result.success(mapOf("lat" to lat, "lng" to lng))
                            }
                        } catch (e: Exception) {
                            android.util.Log.e("ExifGps", "exception: ${e.message}", e)
                            result.success(null)
                        }
                    }
                    "readVideoGps" -> {
                        // 영상 메타데이터의 촬영 위치(ISO 6709, 예: "+37.5665+126.9780/").
                        // 갤러리 영상은 content URI → ACCESS_MEDIA_LOCATION으로 원본을 열어야 위치가 남아 있다.
                        val path = call.argument<String>("path")
                            ?: return@setMethodCallHandler result.error("ARG", "path missing", null)
                        val mmr = android.media.MediaMetadataRetriever()
                        try {
                            openVideoRetriever(mmr, path)
                            val loc = mmr.extractMetadata(
                                android.media.MediaMetadataRetriever.METADATA_KEY_LOCATION)
                            val m = loc?.let {
                                Regex("""^([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)""").find(it.trim())
                            }
                            val lat = m?.groupValues?.get(1)?.toDoubleOrNull()
                            val lng = m?.groupValues?.get(2)?.toDoubleOrNull()
                            if (lat == null || lng == null || (lat == 0.0 && lng == 0.0)) {
                                result.success(null)
                            } else {
                                result.success(mapOf("lat" to lat, "lng" to lng))
                            }
                        } catch (e: Exception) {
                            android.util.Log.w("ExifGps", "video GPS read failed: ${e.message}")
                            result.success(null)
                        } finally {
                            try { mmr.release() } catch (_: Exception) {}
                        }
                    }
                    "readVideoDate" -> {
                        // 영상 촬영 시각(METADATA_KEY_DATE, 예: "20261020T030000.000Z", UTC) → epoch ms.
                        val path = call.argument<String>("path")
                            ?: return@setMethodCallHandler result.error("ARG", "path missing", null)
                        val mmr = android.media.MediaMetadataRetriever()
                        try {
                            openVideoRetriever(mmr, path)
                            val raw = mmr.extractMetadata(
                                android.media.MediaMetadataRetriever.METADATA_KEY_DATE)
                            val m = raw?.let { Regex("""^(\d{8}T\d{6})(?:\.\d+)?(Z?)""").find(it.trim()) }
                            val ms = m?.let {
                                val fmt = java.text.SimpleDateFormat("yyyyMMdd'T'HHmmss", java.util.Locale.US)
                                // 'Z'가 없으면 기기 시간대로 해석
                                if (it.groupValues[2] == "Z") fmt.timeZone = java.util.TimeZone.getTimeZone("UTC")
                                fmt.parse(it.groupValues[1])?.time
                            }
                            // 1904/1970 같은 빈 값은 무시
                            result.success(if (ms != null && ms > 946684800000L) ms else null)
                        } catch (e: Exception) {
                            result.success(null)
                        } finally {
                            try { mmr.release() } catch (_: Exception) {}
                        }
                    }
                    "readExifDateTime" -> {
                        val path = call.argument<String>("path")
                            ?: return@setMethodCallHandler result.error("ARG", "path missing", null)
                        try {
                            val exif = android.media.ExifInterface(path)
                            val dt = exif.getAttribute(
                                android.media.ExifInterface.TAG_DATETIME_ORIGINAL)
                                ?: exif.getAttribute(
                                    android.media.ExifInterface.TAG_DATETIME)
                            result.success(dt)
                        } catch (e: Exception) {
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // ── 위치 트래킹 채널 ─────────────────────────────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.sgchoisg.nakkda/tracking")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startTracking" -> {
                        val intervalMeters = call.argument<Int>("intervalMeters") ?: 100
                        if (checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION)
                                == android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            LocationTrackingService.start(this, intervalMeters)
                        }
                        result.success(null)
                    }
                    "stopTracking" -> {
                        LocationTrackingService.stop(this)
                        result.success(null)
                    }
                    // 메모 화면 '조과 요약 추가': 낚시 종료 때와 같은 조과 요약을 그날 메모에 넣는다
                    // (기존 요약은 새것으로 교체). 파일 I/O라 백그라운드에서 실행.
                    "writeCatchSummary" -> {
                        val date = call.argument<String>("date") ?: CatchSummary.today()
                        Thread {
                            val ok = try { CatchSummary.write(this, date) } catch (_: Exception) { false }
                            runOnUiThread { result.success(ok) }
                        }.start()
                    }
                    // 모아 둔 위치를 즉시 받아 저장(지도 진입·현재 위치 확인 시).
                    "flushTracking" -> LocationTrackingService.flush { result.success(null) }
                    // 저장 보류 중인 최신 점(지도에 경로 끝을 바로 그리기 위한 표시 전용).
                    "getHeldTrackPoint" -> result.success(LocationTrackingService.heldPoint())
                    "isTracking" -> {
                        val active = getSharedPreferences(
                            LocationTrackingService.PREFS_NAME, Context.MODE_PRIVATE
                        ).getBoolean(LocationTrackingService.PREFS_ACTIVE_KEY, false)
                        result.success(active)
                    }
                    "getAndClearTrackPoints" -> {
                        val prefs = getSharedPreferences(
                            LocationTrackingService.PREFS_NAME, Context.MODE_PRIVATE
                        )
                        val list = synchronized(LocationTrackingService.pendingLock) {
                            val json = prefs.getString(LocationTrackingService.PREFS_PENDING_KEY, "[]") ?: "[]"
                            val arr = try { JSONArray(json) } catch (_: Exception) { JSONArray() }
                            val items = mutableListOf<String>()
                            for (i in 0 until arr.length()) items.add(arr.getString(i))
                            prefs.edit().remove(LocationTrackingService.PREFS_PENDING_KEY).commit()
                            items
                        }
                        result.success(list)
                    }
                    "getAndClearStayPoints" -> {
                        val prefs = getSharedPreferences(
                            LocationTrackingService.PREFS_NAME, Context.MODE_PRIVATE
                        )
                        val list = synchronized(LocationTrackingService.pendingLock) {
                            val json = prefs.getString(LocationTrackingService.PREFS_STAY_KEY, "[]") ?: "[]"
                            val arr = try { JSONArray(json) } catch (_: Exception) { JSONArray() }
                            val items = mutableListOf<String>()
                            for (i in 0 until arr.length()) items.add(arr.getString(i))
                            prefs.edit().remove(LocationTrackingService.PREFS_STAY_KEY).commit()
                            items
                        }
                        result.success(list)
                    }
                    "commuteSync" -> {
                        val prefs = getSharedPreferences(
                            CommuteAlarmService.PREFS_NAME, Context.MODE_PRIVATE)
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val pins = call.argument<List<Map<String, Any>>>("pins") ?: emptyList()
                        val pinsJson = JSONArray()
                        for (p in pins) {
                            val lat = (p["lat"] as? Number)?.toDouble()
                            val lng = (p["lng"] as? Number)?.toDouble()
                            val window = (p["window"] as? String) ?: "am"
                            if (lat != null && lng != null) pinsJson.put("$lat,$lng,$window")
                        }
                        prefs.edit()
                            .putBoolean(CommuteAlarmService.KEY_ENABLED, enabled)
                            .putInt(CommuteAlarmService.KEY_RADIUS,
                                call.argument<Int>("radius") ?: 700)
                            .putString(CommuteAlarmService.KEY_SOUND,
                                call.argument<String>("sound") ?: "systemDefault")
                            .putString(CommuteAlarmService.KEY_PINS, pinsJson.toString())
                            .putInt(CommuteAlarmService.KEY_AM_START,
                                call.argument<Int>("amStart") ?: 480)
                            .putInt(CommuteAlarmService.KEY_AM_END,
                                call.argument<Int>("amEnd") ?: 540)
                            .putInt(CommuteAlarmService.KEY_PM_START,
                                call.argument<Int>("pmStart") ?: 1140)
                            .putInt(CommuteAlarmService.KEY_PM_END,
                                call.argument<Int>("pmEnd") ?: 1200)
                            .putInt(CommuteAlarmService.KEY_CUSTOM_START,
                                call.argument<Int>("customStart") ?: 600)
                            .putInt(CommuteAlarmService.KEY_CUSTOM_END,
                                call.argument<Int>("customEnd") ?: 720)
                            .putBoolean(CommuteAlarmService.KEY_AM_ENABLED,
                                call.argument<Boolean>("amEnabled") ?: true)
                            .putBoolean(CommuteAlarmService.KEY_PM_ENABLED,
                                call.argument<Boolean>("pmEnabled") ?: true)
                            .putBoolean(CommuteAlarmService.KEY_CUSTOM_ENABLED,
                                call.argument<Boolean>("customEnabled") ?: false)
                            .putBoolean(CommuteAlarmService.KEY_WEEKDAYS_ONLY,
                                call.argument<Boolean>("weekdaysOnly") ?: true)
                            .apply()
                        val hasLoc = checkSelfPermission(
                            android.Manifest.permission.ACCESS_FINE_LOCATION) ==
                            android.content.pm.PackageManager.PERMISSION_GRANTED ||
                            checkSelfPermission(
                                android.Manifest.permission.ACCESS_COARSE_LOCATION) ==
                            android.content.pm.PackageManager.PERMISSION_GRANTED
                        if (enabled && pinsJson.length() > 0 && hasLoc) {
                            CommuteAlarmService.start(this)
                        } else {
                            CommuteAlarmService.stop(this)
                        }
                        result.success(null)
                    }
                    "commuteStop" -> {
                        getSharedPreferences(CommuteAlarmService.PREFS_NAME, Context.MODE_PRIVATE)
                            .edit().putBoolean(CommuteAlarmService.KEY_ENABLED, false).apply()
                        CommuteAlarmService.stop(this)
                        result.success(null)
                    }
                    "commuteIsActive" -> {
                        // 네이티브 감시 활성 여부. 알림 스와이프로 중단되면 false가 되어
                        // 앱이 지도 아이콘을 정합화하는 데 사용.
                        val active = getSharedPreferences(
                            CommuteAlarmService.PREFS_NAME, Context.MODE_PRIVATE
                        ).getBoolean(CommuteAlarmService.KEY_ENABLED, false)
                        result.success(active)
                    }
                    "setQuickLaunchMode" -> {
                        val mode = call.argument<String>("mode") ?: "shake"
                        val threshold =
                            (call.argument<Double>("shakeThresholdG") ?: 3.5).toFloat()
                        val action = call.argument<String>("shakeAction") ?: "voice"
                        getSharedPreferences(LocationTrackingService.PREFS_NAME, Context.MODE_PRIVATE)
                            .edit()
                            .putString(LocationTrackingService.PREFS_QUICK_LAUNCH_MODE_KEY, mode)
                            .putFloat(LocationTrackingService.PREFS_SHAKE_THRESHOLD_KEY, threshold)
                            .putString(LocationTrackingService.PREFS_SHAKE_ACTION_KEY, action)
                            .apply()
                        VoiceRecordForegroundService.start(this, mode, threshold, action)
                        result.success(null)
                    }
                    "startCatchSession" -> {
                        val species = call.argument<List<String>>("species") ?: emptyList()
                        val arr = JSONArray()
                        for (s in species) arr.put(s)
                        CatchLogService.start(this, arr.toString())
                        result.success(null)
                    }
                    "stopCatchSession" -> {
                        CatchLogService.prefsOf(this)
                            .edit().putBoolean(CatchLogService.PREFS_ACTIVE_KEY, false).apply()
                        CatchLogService.stop(this)
                        result.success(null)
                    }
                    "catchSyncConfig" -> {
                        // 카운터/알림이 쓸 어종 목록 + 저장 경로(네이티브가 MD 직접 수정)
                        val species = call.argument<List<String>>("species") ?: emptyList()
                        val savePath = call.argument<String>("savePath") ?: ""
                        val spArr = JSONArray(); for (s in species) spArr.put(s)
                        CatchLogService.prefsOf(this).edit()
                            .putString(CatchLogService.PREFS_SPECIES_KEY, spArr.toString())
                            .putString(CatchLogService.PREFS_SAVEPATH_KEY, savePath)
                            .apply()
                        result.success(null)
                    }
                    "catchPushTide" -> {
                        // 워치 그래프 배경용 오늘 조위 극값 저장(날짜와 함께).
                        @Suppress("UNCHECKED_CAST")
                        val points =
                            call.argument<List<Map<String, Any?>>>("points") ?: emptyList()
                        val arr = JSONArray()
                        for (p in points) {
                            val t = p["t"] as? String ?: continue
                            val l = (p["l"] as? Number)?.toInt() ?: continue
                            arr.put(JSONObject().put("t", t).put("l", l))
                        }
                        val obj = JSONObject()
                            .put("date", CatchLogService.todayDateStr())
                            .put("points", arr)
                        CatchLogService.prefsOf(this).edit()
                            .putString(CatchLogService.PREFS_TIDE_TODAY, obj.toString()).apply()
                        result.success(null)
                    }
                    // 메모 화면 '카운터 기록 초기화': 그날 🎣 기록·조과 요약을 지운다.
                    // 오늘이고 카운터가 켜져 있으면 서비스가 처리(알림·워치 숫자까지 갱신).
                    "clearCatches" -> {
                        val date = call.argument<String>("date") ?: CatchSummary.today()
                        val active = CatchLogService.prefsOf(this)
                            .getBoolean(CatchLogService.PREFS_ACTIVE_KEY, false)
                        if (date == CatchSummary.today() && active) {
                            startService(Intent(this, CatchLogService::class.java)
                                .setAction(CatchLogService.ACTION_CLEAR_ALL))
                            result.success(true)
                        } else {
                            Thread {
                                try {
                                    CatchLogService.clearAllCatchesFromFile(this, date)
                                    sendBroadcast(Intent(CatchLogService.ACTION_COUNTS_CHANGED)
                                        .setPackage(packageName))
                                    if (date == CatchSummary.today()) {
                                        CatchLogService.pushStateToWatch(this)
                                    }
                                } catch (_: Exception) {}
                                runOnUiThread { result.success(true) }
                            }.start()
                        }
                    }
                    "isCatchSession" -> {
                        result.success(CatchLogService.prefsOf(this)
                            .getBoolean(CatchLogService.PREFS_ACTIVE_KEY, false))
                    }
                    "openCatchCounter" -> {
                        try {
                            startActivity(
                                Intent(this, CatchCounterActivity::class.java)
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                        } catch (_: Exception) {}
                        result.success(null)
                    }
                    "createCounterShortcut" -> {
                        result.success(createCounterShortcut())
                    }
                    "canDrawOverlays" -> {
                        result.success(Settings.canDrawOverlays(this))
                    }
                    "requestOverlayPermission" -> {
                        try {
                            startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                    Uri.parse("package:$packageName")
                                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                        } catch (_: Exception) {}
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // ── 접근성 채널 ──────────────────────────────────────
        accessibilityChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, accessibilityChannelName
        )
        accessibilityChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getPendingResult" -> {
                    val prefs = getSharedPreferences(
                        VoiceRecordForegroundService.PREFS_NAME, Context.MODE_PRIVATE
                    )
                    result.success(prefs.getString(VoiceRecordForegroundService.PREFS_KEY, null))
                }
                "clearPendingResult" -> {
                    getSharedPreferences(
                        VoiceRecordForegroundService.PREFS_NAME, Context.MODE_PRIVATE
                    ).edit().remove(VoiceRecordForegroundService.PREFS_KEY).apply()
                    result.success(null)
                }
                "startVoiceService" -> {
                    if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO)
                            == android.content.pm.PackageManager.PERMISSION_GRANTED) {
                        VoiceRecordForegroundService.start(this)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // ── 워치 앱 설정 채널 (밝기·화면 켜짐·색상·진동·시작 화면) ────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.sgchoisg.nakkda/watch")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getWatchSettings" -> result.success(WatchSettings.get(this))
                    // 카운터 어종 → 색(ARGB) — 폰 차트·지도 색을 워치와 맞춤.
                    "getCounterColors" -> result.success(WatchSettings.counterColors(this))
                    "setWatchSettings" -> {
                        @Suppress("UNCHECKED_CAST")
                        val values = (call.arguments as? Map<String, Any?>) ?: emptyMap()
                        WatchSettings.set(this, values)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // ── 블루투스 리모컨 채널 (조과 카운트 키 매핑/캡처) ────────
        // 조과 집계 변경 이벤트(네이티브→Flutter) 전달 채널.
        catchEventsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.sgchoisg.nakkda/catchevents"
        )

        btRemoteChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, btRemoteChannelName
        )
        btRemoteChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getKeyMap" -> {
                    // action -> keyCode 맵을 그대로 반환.
                    result.success(CatchLogService.loadKeyMap(this))
                }
                "setKey" -> {
                    val action = call.argument<String>("action")
                    val keyCode = call.argument<Int>("keyCode")
                    if (action == null || keyCode == null) {
                        result.error("ARG", "action/keyCode missing", null)
                    } else {
                        writeKeyMap { it.put(action, keyCode) }
                        result.success(null)
                    }
                }
                "clearKey" -> {
                    val action = call.argument<String>("action")
                    if (action == null) {
                        result.error("ARG", "action missing", null)
                    } else {
                        writeKeyMap { it.remove(action) }
                        result.success(null)
                    }
                }
                "getEnabled" -> {
                    result.success(CatchLogService.isBtEnabled(this))
                }
                // 낚.다 워치 앱 연결 시 미디어 세션 끄기(워치에 음악 조작 화면이 뜨지 않게).
                "getMediaOffWithWatch" -> {
                    result.success(CatchLogService.isMediaOffWithWatch(this))
                }
                "setMediaOffWithWatch" -> {
                    CatchLogService.prefsOf(this).edit().putBoolean(
                        CatchLogService.PREFS_MEDIA_OFF_WITH_WATCH,
                        call.argument<Boolean>("enabled") ?: true).apply()
                    resyncBtSession()
                    result.success(null)
                }
                "setEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    setBtEnabled(enabled)
                    result.success(null)
                }
                "getSoundEnabled" -> {
                    result.success(CatchLogService.isSoundEnabled(this))
                }
                "setSoundEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    CatchLogService.prefsOf(this).edit()
                        .putBoolean(CatchLogService.PREFS_SOUND_ENABLED_KEY, enabled).apply()
                    result.success(null)
                }
                "getSoundPhrases" -> {
                    result.success(itemsToMaps(CatchLogService.loadAddItems(this)))
                }
                "setSoundPhrases" -> {
                    val items = call.argument<List<Map<String, Any?>>>("items") ?: emptyList()
                    saveSoundItems(CatchLogService.PREFS_SOUND_PHRASES_KEY, items)
                    result.success(null)
                }
                "getSoundDelPhrases" -> {
                    result.success(itemsToMaps(CatchLogService.loadDelItems(this)))
                }
                "setSoundDelPhrases" -> {
                    val items = call.argument<List<Map<String, Any?>>>("items") ?: emptyList()
                    saveSoundItems(CatchLogService.PREFS_SOUND_DEL_PHRASES_KEY, items)
                    result.success(null)
                }
                "previewSound" -> {
                    val text = call.argument<String>("text") ?: ""
                    if (text.isNotBlank()) previewSpeak(text)
                    result.success(null)
                }
                "importSoundFile" -> {
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name")
                    if (path == null) {
                        result.error("ARG", "path missing", null)
                    } else {
                        result.success(CatchLogService.importSoundFile(this, path, name))
                    }
                }
                "findDuplicateSound" -> {
                    val path = call.argument<String>("path")
                    val names = call.argument<List<String>>("names") ?: emptyList()
                    if (path == null) {
                        result.error("ARG", "path missing", null)
                    } else {
                        result.success(CatchLogService.findDuplicateSound(this, path, names))
                    }
                }
                "previewAudio" -> {
                    val name = call.argument<String>("name") ?: ""
                    if (name.isNotBlank()) previewAudio(name)
                    result.success(null)
                }
                "deleteSoundFile" -> {
                    val name = call.argument<String>("name")
                    if (name != null) CatchLogService.deleteSoundFile(this, name)
                    result.success(null)
                }
                "listSoundFiles" -> {
                    result.success(CatchLogService.listSoundFiles(this))
                }
                "readSoundBytes" -> {
                    val name = call.argument<String>("name")
                    result.success(if (name != null) CatchLogService.readSoundBytes(this, name) else null)
                }
                "writeSoundBytes" -> {
                    val name = call.argument<String>("name")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (name != null && bytes != null) CatchLogService.writeSoundBytes(this, name, bytes)
                    result.success(null)
                }
                "getSoundTone" -> {
                    result.success(mapOf(
                        "pitch" to CatchLogService.soundPitch(this).toDouble(),
                        "rate" to CatchLogService.soundRate(this).toDouble()
                    ))
                }
                "setSoundTone" -> {
                    val pitch = (call.argument<Double>("pitch") ?: 1.0).toFloat()
                    val rate = (call.argument<Double>("rate") ?: 1.0).toFloat()
                    CatchLogService.prefsOf(this).edit()
                        .putFloat(CatchLogService.PREFS_SOUND_PITCH_KEY, pitch)
                        .putFloat(CatchLogService.PREFS_SOUND_RATE_KEY, rate)
                        .apply()
                    result.success(null)
                }
                "getSoundVoices" -> {
                    withPreviewTts { t -> result.success(koreanVoiceNames(t)) }
                }
                "getSoundVoice" -> {
                    result.success(CatchLogService.soundVoice(this))
                }
                "getSoundMode" -> {
                    result.success(CatchLogService.soundMode(this))
                }
                "setSoundMode" -> {
                    val mode = call.argument<String>("mode") ?: CatchLogService.SOUND_MODE_DEFAULT
                    CatchLogService.prefsOf(this).edit()
                        .putString(CatchLogService.PREFS_SOUND_MODE_KEY, mode).apply()
                    result.success(null)
                }
                "getSoundOrder" -> {
                    result.success(CatchLogService.soundOrder(this))
                }
                "setSoundOrder" -> {
                    val order = call.argument<String>("order") ?: CatchLogService.SOUND_ORDER_DEFAULT
                    CatchLogService.prefsOf(this).edit()
                        .putString(CatchLogService.PREFS_SOUND_ORDER_KEY, order).apply()
                    result.success(null)
                }
                "getVibrateEnabled" -> {
                    result.success(CatchLogService.isVibrateEnabled(this))
                }
                "setVibrateEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    CatchLogService.prefsOf(this).edit()
                        .putBoolean(CatchLogService.PREFS_VIBRATE_ENABLED_KEY, enabled).apply()
                    result.success(null)
                }
                "resetSound" -> {
                    // 사운드 관련 키를 모두 제거 → 로더가 기본값으로 폴백(= 처음 설치 상태).
                    CatchLogService.prefsOf(this).edit()
                        .remove(CatchLogService.PREFS_SOUND_ENABLED_KEY)
                        .remove(CatchLogService.PREFS_SOUND_PHRASES_KEY)
                        .remove(CatchLogService.PREFS_SOUND_DEL_PHRASES_KEY)
                        .remove(CatchLogService.PREFS_SOUND_PITCH_KEY)
                        .remove(CatchLogService.PREFS_SOUND_RATE_KEY)
                        .remove(CatchLogService.PREFS_SOUND_VOICE_KEY)
                        .remove(CatchLogService.PREFS_SOUND_MODE_KEY)
                        .remove(CatchLogService.PREFS_SOUND_ORDER_KEY)
                        .remove(CatchLogService.PREFS_VIBRATE_ENABLED_KEY)
                        .apply()
                    CatchLogService.clearAllSoundFiles(this)
                    result.success(null)
                }
                "setSoundVoice" -> {
                    val name = call.argument<String>("name") ?: ""
                    CatchLogService.prefsOf(this).edit()
                        .putString(CatchLogService.PREFS_SOUND_VOICE_KEY, name).apply()
                    result.success(null)
                }
                "captureStart" -> {
                    startKeyCapture()
                    result.success(null)
                }
                "captureStop" -> {
                    stopKeyCapture()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * 파일(경로 또는 content:// 주소)을 시스템 공유 창으로 보낸다(카카오톡·밴드·메일 등 선택).
     * content:// 영상은 복사 없이 그대로 넘긴다.
     */
    private fun shareFiles(paths: List<String>, mimes: List<String>, text: String?, subject: String?) {
        val uris = ArrayList<Uri>(paths.map { p ->
            if (p.startsWith("content://")) Uri.parse(p)
            else androidx.core.content.FileProvider.getUriForFile(this, "$packageName.fileprovider", File(p))
        })
        val send = when {
            uris.isEmpty() -> Intent(Intent.ACTION_SEND).setType("text/plain")
            uris.size == 1 -> Intent(Intent.ACTION_SEND).setType(mimes.firstOrNull() ?: "*/*")
                .putExtra(Intent.EXTRA_STREAM, uris[0])
            else -> Intent(Intent.ACTION_SEND_MULTIPLE).setType(
                when {
                    mimes.all { it.startsWith("image/") } -> "image/*"
                    mimes.all { it.startsWith("video/") } -> "video/*"
                    else -> "*/*"
                }).putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
        }
        if (text != null) send.putExtra(Intent.EXTRA_TEXT, text)
        if (subject != null) send.putExtra(Intent.EXTRA_SUBJECT, subject)
        send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        startActivity(Intent.createChooser(send, "공유"))
    }

    /**
     * 홈화면에 '조과 카운터' 고정 바로가기를 요청한다(사용자가 시스템 대화상자에서 확인).
     * @return 요청이 지원·수락되었는지(사용자 최종 확인 여부는 비동기라 알 수 없음).
     */
    private fun createCounterShortcut(): Boolean {
        val sm = getSystemService(ShortcutManager::class.java) ?: return false
        if (!sm.isRequestPinShortcutSupported) return false
        val intent = Intent(this, CounterLauncherActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        }
        val info = ShortcutInfo.Builder(this, "catch_counter")
            .setShortLabel("조과 카운터")
            .setLongLabel("조과 카운터 열기")
            .setIcon(Icon.createWithResource(this, R.drawable.ic_shortcut_counter))
            .setIntent(intent)
            .build()
        return try { sm.requestPinShortcut(info, null) } catch (_: Exception) { false }
    }

    /** 블루투스 연동 on/off 저장 + 카운터 서비스가 떠 있으면 세션을 즉시 재동기화. */
    private fun setBtEnabled(enabled: Boolean) {
        CatchLogService.prefsOf(this).edit()
            .putBoolean(CatchLogService.PREFS_BTMAP_ENABLED_KEY, enabled).apply()
        resyncBtSession()
    }

    /** 카운터 서비스가 떠 있으면 미디어 세션을 즉시 다시 맞춘다. */
    private fun resyncBtSession() {
        val active = CatchLogService.prefsOf(this)
            .getBoolean(CatchLogService.PREFS_ACTIVE_KEY, false)
        if (active) {
            try {
                startService(Intent(this, CatchLogService::class.java)
                    .apply { action = CatchLogService.ACTION_SYNC_BT })
            } catch (_: Exception) {}
        }
    }

    /** 미리듣기 TTS가 준비되면 action 실행(지연 초기화, 콜백은 메인 스레드). */
    private fun withPreviewTts(action: (TextToSpeech) -> Unit) {
        val t = previewTts
        if (t != null && previewTtsReady) { action(t); return }
        pendingTtsActions.add(action)
        if (t == null) {
            previewTts = TextToSpeech(this) { status ->
                previewTtsReady = status == TextToSpeech.SUCCESS
                val acts = ArrayList(pendingTtsActions)
                pendingTtsActions.clear()
                val pt = previewTts
                if (previewTtsReady && pt != null) {
                    try { pt.language = Locale.KOREAN } catch (_: Exception) {}
                    acts.forEach { it(pt) }
                }
            }
        }
    }

    /** 저장된 톤·속도·음성을 TTS에 적용. */
    private fun applyTtsPrefs(t: TextToSpeech) {
        try {
            t.setPitch(CatchLogService.soundPitch(this))
            t.setSpeechRate(CatchLogService.soundRate(this))
            val vname = CatchLogService.soundVoice(this)
            val v = if (vname.isEmpty()) t.defaultVoice
                    else t.voices?.firstOrNull { it.name == vname }
            if (v != null) t.voice = v
        } catch (_: Exception) {}
    }

    /** 설정 화면 미리듣기: 현재 톤·음성을 적용해 즉시 발화(서비스와 별개). */
    private fun previewSpeak(text: String) {
        withPreviewTts { t ->
            applyTtsPrefs(t)
            try { t.speak(text, TextToSpeech.QUEUE_FLUSH, null, "preview") } catch (_: Exception) {}
        }
    }

    /** 설정 화면 오디오 추임새 미리듣기(저장된 파일명 기준, 서비스 재생과 별개). */
    private fun previewAudio(name: String) {
        try {
            val f = CatchLogService.soundFile(this, name)
            if (!f.exists()) return
            try { previewPlayer?.release() } catch (_: Exception) {}
            previewPlayer = null
            val mp = MediaPlayer()
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build())
            mp.setDataSource(f.absolutePath)
            mp.setOnCompletionListener {
                try { it.release() } catch (_: Exception) {}
                if (previewPlayer === it) previewPlayer = null
            }
            mp.prepare()
            previewPlayer = mp
            mp.start()
        } catch (_: Exception) {}
    }

    /** SoundItem 목록 → Flutter로 넘길 맵 목록. */
    private fun itemsToMaps(items: List<SoundItem>): List<Map<String, String>> =
        items.map { mapOf("t" to it.type, "v" to it.value, "label" to it.label) }

    /** Flutter에서 받은 항목 맵 목록을 prefs에 JSON으로 저장(빈 값 제외) + 미참조 파일 정리. */
    private fun saveSoundItems(key: String, items: List<Map<String, Any?>>) {
        val arr = JSONArray()
        for (m in items) {
            val v = (m["v"] as? String)?.trim() ?: ""
            if (v.isEmpty()) continue
            arr.put(JSONObject()
                .put("t", (m["t"] as? String) ?: SoundItem.TYPE_TEXT)
                .put("v", v)
                .put("label", (m["label"] as? String) ?: ""))
        }
        CatchLogService.prefsOf(this).edit().putString(key, arr.toString()).apply()
        CatchLogService.pruneSoundFiles(this)
    }

    /** 한국어 음성 이름 목록(설치된 것만). */
    private fun koreanVoiceNames(t: TextToSpeech): List<String> = try {
        t.voices.orEmpty()
            .filter { it.locale?.language == "ko" }
            .filter { it.features?.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED) != true }
            .map { it.name }
            .distinct()
            .sorted()
    } catch (_: Exception) { emptyList() }

    /** 매핑 JSON을 읽어 변형 후 저장. */
    private fun writeKeyMap(mutate: (JSONObject) -> Unit) {
        val prefs = CatchLogService.prefsOf(this)
        val obj = try {
            JSONObject(prefs.getString(CatchLogService.PREFS_BTMAP_KEY, "{}") ?: "{}")
        } catch (_: Exception) { JSONObject() }
        mutate(obj)
        prefs.edit().putString(CatchLogService.PREFS_BTMAP_KEY, obj.toString()).apply()
    }

    /** 등록 모드: 임시 무음 세션으로 미디어 키까지 캡처해 Flutter로 올린다. */
    private fun startKeyCapture() {
        if (captureActive) return
        captureActive = true
        captureSession = MediaButtonSession(this, "nakkda_capture") { keyCode ->
            reportCapturedKey(keyCode)
        }.also { it.start() }
    }

    private fun stopKeyCapture() {
        captureActive = false
        captureSession?.stop()
        captureSession = null
    }

    private fun reportCapturedKey(keyCode: Int) {
        runOnUiThread {
            btRemoteChannel?.invokeMethod(
                "onRemoteKey",
                mapOf("keyCode" to keyCode, "isMedia" to CatchLogService.isMediaKey(keyCode))
            )
        }
    }

    /** 등록 모드 동안 비미디어 키(볼륨 등)를 가로채 Flutter로 올리고 소비한다(BACK 제외). */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (captureActive &&
            event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0 &&
            event.keyCode != KeyEvent.KEYCODE_BACK
        ) {
            reportCapturedKey(event.keyCode)
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == AR_REQUEST_CODE) {
            val pending = pendingArResult
            pendingArResult = null
            if (resultCode == Activity.RESULT_OK && data != null) {
                val path = data.getStringExtra(ArMeasureActivity.EXTRA_PHOTO_PATH)
                val dist = if (data.hasExtra(ArMeasureActivity.EXTRA_DISTANCE_CM))
                    data.getDoubleExtra(ArMeasureActivity.EXTRA_DISTANCE_CM, -1.0)
                else null
                val applyWm = data.getBooleanExtra(ArMeasureActivity.EXTRA_APPLY_WATERMARK, false)
                val posX = if (data.hasExtra(ArMeasureActivity.EXTRA_POS_X))
                    data.getFloatExtra(ArMeasureActivity.EXTRA_POS_X, 1f).toDouble() else null
                val posY = if (data.hasExtra(ArMeasureActivity.EXTRA_POS_Y))
                    data.getFloatExtra(ArMeasureActivity.EXTRA_POS_Y, 1f).toDouble() else null
                val uiTurns = data.getIntExtra(ArMeasureActivity.EXTRA_UI_TURNS, 0)
                pending?.success(mapOf(
                    "path" to path, "distanceCm" to dist, "applyWatermark" to applyWm,
                    "posX" to posX, "posY" to posY, "uiTurns" to uiTurns))
            } else {
                pending?.success(null)
            }
        }
        if (requestCode == SAF_FOLDER_REQUEST_CODE) {
            val pending = pendingSafResult
            pendingSafResult = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val uri = data.data!!
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
                pending?.success(mapOf(
                    "uri" to uri.toString(),
                    "displayPath" to safGetDisplayPath(uri.toString())
                ))
            } else {
                pending?.success(null)
            }
        }
        if (requestCode == GALLERY_MEDIA_REQUEST_CODE) {
            val pending = pendingMediaResult
            pendingMediaResult = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val uri = data.data!!
                val mimeType = contentResolver.getType(uri) ?: ""
                val isVideo = mimeType.startsWith("video/")
                val filePath = copyUriToCache(uri)
                if (isVideo) {
                    pending?.success(mapOf("path" to filePath, "isVideo" to true, "lat" to null, "lng" to null))
                } else {
                    // 이미지: GPS 읽기 시도
                    var gpsLat: Double? = null
                    var gpsLng: Double? = null
                    try {
                        val exifUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
                            MediaStore.setRequireOriginal(uri) else uri
                        contentResolver.openInputStream(exifUri)?.use { stream ->
                            val exif = android.media.ExifInterface(stream)
                            val latStr = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LATITUDE)
                            val lngStr = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LONGITUDE)
                            val latRef = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LATITUDE_REF)
                            val lngRef = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LONGITUDE_REF)
                            if (latStr != null && lngStr != null) {
                                var lat = parseDms(latStr); var lng = parseDms(lngStr)
                                if (latRef?.uppercase() == "S") lat = -lat
                                if (lngRef?.uppercase() == "W") lng = -lng
                                if (lat != 0.0 || lng != 0.0) { gpsLat = lat; gpsLng = lng }
                            }
                        }
                    } catch (_: Exception) {}
                    pending?.success(mapOf("path" to filePath, "isVideo" to false, "lat" to gpsLat, "lng" to gpsLng))
                }
            } else {
                pending?.success(null)
            }
        }
        if (requestCode == GALLERY_PICK_REQUEST_CODE) {
            val pending = pendingGalleryResult
            pendingGalleryResult = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val uri = data.data!!
                var filePath: String? = null
                // MANAGE_EXTERNAL_STORAGE 있으면 MediaStore에서 실제 파일 경로 조회
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                    Environment.isExternalStorageManager()) {
                    contentResolver.query(
                        uri, arrayOf(MediaStore.Images.Media.DATA), null, null, null
                    )?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            val col = cursor.getColumnIndex(MediaStore.Images.Media.DATA)
                            if (col >= 0) filePath = cursor.getString(col)
                        }
                    }
                }
                // 권한 없거나 경로 조회 실패 시 앱 캐시에 복사
                if (filePath == null) filePath = copyUriToCache(uri)

                // ACCESS_MEDIA_LOCATION 권한으로 원본 URI에서 GPS 읽기
                var gpsLat: Double? = null
                var gpsLng: Double? = null
                try {
                    val exifUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
                        MediaStore.setRequireOriginal(uri) else uri
                    contentResolver.openInputStream(exifUri)?.use { stream ->
                        val exif = android.media.ExifInterface(stream)
                        val latStr = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LATITUDE)
                        val lngStr = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LONGITUDE)
                        val latRef = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LATITUDE_REF)
                        val lngRef = exif.getAttribute(android.media.ExifInterface.TAG_GPS_LONGITUDE_REF)
                        android.util.Log.d("ExifGps", "gallery original URI: latStr=$latStr lngStr=$lngStr latRef=$latRef")
                        if (latStr != null && lngStr != null) {
                            var lat = parseDms(latStr); var lng = parseDms(lngStr)
                            if (latRef?.uppercase() == "S") lat = -lat
                            if (lngRef?.uppercase() == "W") lng = -lng
                            if (lat != 0.0 || lng != 0.0) { gpsLat = lat; gpsLng = lng }
                            android.util.Log.d("ExifGps", "gallery GPS: lat=$lat lng=$lng")
                        }
                    }
                } catch (e: UnsupportedOperationException) {
                    android.util.Log.d("ExifGps", "ACCESS_MEDIA_LOCATION not granted")
                } catch (e: Exception) {
                    android.util.Log.w("ExifGps", "gallery GPS read failed: ${e.message}")
                }

                pending?.success(mapOf("path" to filePath, "lat" to gpsLat, "lng" to gpsLng))
            } else {
                pending?.success(null)  // 취소
            }
        }
    }

    /** 영상 메타데이터 읽기용으로 연다. 갤러리 content URI는 원본(위치 포함)으로 연다. */
    private fun openVideoRetriever(mmr: android.media.MediaMetadataRetriever, path: String) {
        if (path.startsWith("content://")) {
            val uri = android.net.Uri.parse(path)
            val src = try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
                    MediaStore.setRequireOriginal(uri) else uri
            } catch (_: Exception) { uri }
            try { mmr.setDataSource(this, src) }
            catch (_: Exception) { mmr.setDataSource(this, uri) }
        } else {
            mmr.setDataSource(path)
        }
    }

    // ── EXIF DMS 파서 ────────────────────────────────────────

    private fun parseRatio(r: String): Double {
        val idx = r.trim().indexOf('/')
        if (idx < 0) return r.trim().toDoubleOrNull() ?: 0.0
        val n = r.substring(0, idx).trim().toDoubleOrNull() ?: 0.0
        val d = r.substring(idx + 1).trim().toDoubleOrNull() ?: 1.0
        return if (d == 0.0) 0.0 else n / d
    }

    private fun parseDms(dms: String): Double {
        val parts = dms.split(",")
        if (parts.size < 3) return 0.0
        return parseRatio(parts[0]) + parseRatio(parts[1]) / 60.0 + parseRatio(parts[2]) / 3600.0
    }

    // ── SAF 헬퍼 ─────────────────────────────────────────────

    private fun safFolder(uriString: String): DocumentFile? =
        DocumentFile.fromTreeUri(this, Uri.parse(uriString))

    /**
     * 공개 저장소(DCIM 등)의 이미지를 MediaStore(READ_MEDIA_IMAGES)로 읽는다.
     * 앱 재설치로 UID가 바뀌면 기존에 저장한 공개 사진을 직접 경로(File)로 못 읽는데,
     * MediaStore는 소유자와 무관하게 읽히므로 그 경우의 폴백으로 쓴다. 없으면 null.
     */
    private fun readImageBytesViaMediaStore(path: String): ByteArray? {
        val collection = android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val idCol = android.provider.MediaStore.Images.Media._ID
        fun queryId(selection: String, args: Array<String>): Long? =
            contentResolver.query(collection, arrayOf(idCol), selection, args, null)?.use { c ->
                if (c.moveToFirst()) c.getLong(c.getColumnIndexOrThrow(idCol)) else null
            }
        // 1) 전체 경로(DATA)로 조회 → 2) 실패 시 파일명(DISPLAY_NAME)으로 조회
        @Suppress("DEPRECATION")
        val id = queryId("${android.provider.MediaStore.MediaColumns.DATA}=?", arrayOf(path))
            ?: queryId(
                "${android.provider.MediaStore.MediaColumns.DISPLAY_NAME}=?",
                arrayOf(path.substringAfterLast('/')),
            )
            ?: return null
        val uri = android.content.ContentUris.withAppendedId(collection, id)
        return contentResolver.openInputStream(uri)?.use { it.readBytes() }
    }

    /// 공용 저장소에 폴더(예: Documents/nakkda)가 없으면 생성한다.
    /// SAF 픽커가 해당 폴더에서 열려 사용자가 권한 부여만 하면 되도록 하기 위함.
    /// API 29+ : MediaStore로 .keep 마커 파일을 만들어 폴더 생성 (추가 권한 불필요)
    /// API 26~28 : 레거시 File.mkdirs
    private fun ensurePublicFolder(relPath: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                if (publicFolderExists(relPath)) return true
                val values = ContentValues().apply {
                    put(MediaStore.Files.FileColumns.DISPLAY_NAME, ".keep")
                    put(MediaStore.Files.FileColumns.RELATIVE_PATH, relPath.trimEnd('/'))
                    put(MediaStore.Files.FileColumns.MIME_TYPE, "application/octet-stream")
                }
                contentResolver.insert(MediaStore.Files.getContentUri("external"), values) != null
            } else {
                @Suppress("DEPRECATION")
                val dir = File(Environment.getExternalStorageDirectory(), relPath)
                dir.exists() || dir.mkdirs()
            }
        } catch (_: Exception) { false }
    }

    private fun publicFolderExists(relPath: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val rel = relPath.trimEnd('/') + "/"
                contentResolver.query(
                    MediaStore.Files.getContentUri("external"),
                    arrayOf(MediaStore.Files.FileColumns._ID),
                    "${MediaStore.Files.FileColumns.RELATIVE_PATH}=?",
                    arrayOf(rel), null
                )?.use { it.count > 0 } ?: false
            } else {
                @Suppress("DEPRECATION")
                File(Environment.getExternalStorageDirectory(), relPath).exists()
            }
        } catch (_: Exception) { false }
    }

    private fun safReadFile(uriString: String, filename: String): String? {
        val file = safFolder(uriString)?.findFile(filename) ?: return null
        return try {
            contentResolver.openInputStream(file.uri)?.use { it.bufferedReader(Charsets.UTF_8).readText() }
        } catch (_: Exception) { null }
    }

    private fun safWriteFile(uriString: String, filename: String, content: String) {
        val folder = safFolder(uriString) ?: return
        val file = folder.findFile(filename) ?: folder.createFile("application/octet-stream", filename) ?: return
        try {
            contentResolver.openOutputStream(file.uri, "wt")?.use {
                it.write(content.toByteArray(Charsets.UTF_8))
            }
        } catch (_: Exception) {}
    }

    private fun safFileExists(uriString: String, filename: String): Boolean =
        safFolder(uriString)?.findFile(filename)?.exists() == true

    // 폴더 자식을 단일 쿼리로 열거(.md 파일명만, 정렬).
    // DocumentFile.listFiles + 자식별 name 쿼리(O(N))보다 빠르다.
    private fun safListMdFiles(uriString: String): List<String> {
        val names = ArrayList<String>()
        try {
            val tree = Uri.parse(uriString)
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
                tree, DocumentsContract.getTreeDocumentId(tree))
            contentResolver.query(
                childrenUri,
                arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null, null, null
            )?.use { c ->
                val nameCol = c.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                while (c.moveToNext()) {
                    val name = c.getString(nameCol) ?: continue
                    if (name.endsWith(".md")) names.add(name)
                }
            }
        } catch (_: Exception) {}
        names.sort()
        return names
    }

    // 폴더 자식 전체의 수정시간(name -> epochMillis)을 단일 쿼리로 반환.
    private fun safChildModifiedTimes(uriString: String): Map<String, Long> {
        val times = HashMap<String, Long>()
        try {
            val tree = Uri.parse(uriString)
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
                tree, DocumentsContract.getTreeDocumentId(tree))
            contentResolver.query(
                childrenUri,
                arrayOf(
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_LAST_MODIFIED
                ),
                null, null, null
            )?.use { c ->
                val nameCol = c.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val modCol = c.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                while (c.moveToNext()) {
                    val name = c.getString(nameCol) ?: continue
                    val ms = if (c.isNull(modCol)) 0L else c.getLong(modCol)
                    if (ms > 0L) times[name] = ms
                }
            }
        } catch (_: Exception) {}
        return times
    }

    private fun safEnsureNoMedia(uriString: String) {
        val folder = safFolder(uriString) ?: return
        if (folder.findFile(".nomedia") == null) {
            folder.createFile("application/octet-stream", ".nomedia")
        }
    }

    private fun safDeleteFile(uriString: String, filename: String) {
        safFolder(uriString)?.findFile(filename)?.delete()
    }

    private fun safRenameFile(uriString: String, oldFilename: String, newFilename: String) {
        safFolder(uriString)?.findFile(oldFilename)?.renameTo(newFilename)
    }

    private fun safGetDisplayPath(uriString: String): String {
        return try {
            val uri = Uri.parse(uriString)
            val docId = DocumentsContract.getTreeDocumentId(uri)
            val colon = docId.indexOf(':')
            if (colon >= 0) "/storage/emulated/0/${docId.substring(colon + 1)}"
            else uriString
        } catch (_: Exception) { uriString }
    }

    // ─────────────────────────────────────────────────────────

    private fun copyUriToCache(uri: Uri): String? {
        return try {
            val mimeType = contentResolver.getType(uri) ?: "image/jpeg"
            val ext = when {
                mimeType.startsWith("video/") -> "mp4"
                mimeType.contains("png") -> "png"
                else -> "jpg"
            }
            val dest = File(cacheDir, "gallery_${System.currentTimeMillis()}.$ext")
            contentResolver.openInputStream(uri)?.use { input ->
                dest.outputStream().use { output -> input.copyTo(output) }
            }
            dest.absolutePath
        } catch (e: Exception) { null }
    }

    override fun onResume() {
        super.onResume()
        if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO)
                == android.content.pm.PackageManager.PERMISSION_GRANTED) {
            val mode = LocationTrackingService.getQuickLaunchMode(this)
            VoiceRecordForegroundService.start(
                this, mode, LocationTrackingService.getShakeThresholdG(this))
        }
        val filter = IntentFilter(VoiceRecordForegroundService.BROADCAST_ACTION)
        val catchFilter = IntentFilter(CatchLogService.ACTION_COUNTS_CHANGED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(voiceResultReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            registerReceiver(catchCountsReceiver, catchFilter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(voiceResultReceiver, filter)
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(catchCountsReceiver, catchFilter)
        }
    }

    override fun onPause() {
        super.onPause()
        try { unregisterReceiver(voiceResultReceiver) } catch (_: Exception) {}
        try { unregisterReceiver(catchCountsReceiver) } catch (_: Exception) {}
        stopKeyCapture()
    }

    override fun onDestroy() {
        try { previewTts?.shutdown() } catch (_: Exception) {}
        previewTts = null
        previewTtsReady = false
        try { previewPlayer?.release() } catch (_: Exception) {}
        previewPlayer = null
        pendingTtsActions.clear()
        super.onDestroy()
    }
}
