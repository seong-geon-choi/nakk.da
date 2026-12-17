package com.sgchoisg.nakkda

import android.app.Activity
import android.content.Context
import android.hardware.GeomagneticField
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.SystemClock
import android.view.Surface
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin

/**
 * 지도 나침반: 회전 벡터 센서(가속도·자기·자이로 합성)로 폰이 향한 방향(진북 기준 도)을 보낸다.
 * Dart가 구독하는 동안에만 센서를 켜고, 구독을 끊으면 바로 끈다.
 * 이벤트: {"h": 0~360 도, "low": 정확도가 낮으면 true, "acc": 센서 정확도 0~3(모르면 -1),
 * "err": 예상 방향 오차(도, 모르면 -1)}. 센서가 없으면 오류("no_sensor").
 * 구독 인자 {"lat","lng"}로 자북→진북 보정(편각)을 계산한다(한국 약 -8~-9°).
 */
object Compass {
    private const val CHANNEL = "com.sgchoisg.nakkda/compass"

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        EventChannel(messenger, CHANNEL).setStreamHandler(Handler(activity))
    }

    private class Handler(private val activity: Activity) :
        EventChannel.StreamHandler, SensorEventListener {
        private val sm = activity.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        private var sink: EventChannel.EventSink? = null
        private var declination = 0f
        private var sinS = 0.0
        private var cosS = 0.0
        private var hasSmooth = false
        private var lastSent = -999.0
        private var lastSentAt = 0L
        private var lowAccuracy = false
        private var accuracyLevel = -1
        private val rot = FloatArray(9)
        private val remap = FloatArray(9)
        private val orient = FloatArray(3)

        override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
            val sensor = sm.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
            if (sensor == null) {
                events.error("no_sensor", "rotation vector sensor missing", null)
                return
            }
            val args = arguments as? Map<*, *>
            val lat = (args?.get("lat") as? Number)?.toFloat()
            val lng = (args?.get("lng") as? Number)?.toFloat()
            declination = if (lat != null && lng != null) {
                GeomagneticField(lat, lng, 0f, System.currentTimeMillis()).declination
            } else 0f
            sink = events
            hasSmooth = false
            lastSent = -999.0
            sm.registerListener(this, sensor, SensorManager.SENSOR_DELAY_UI)
        }

        override fun onCancel(arguments: Any?) {
            sm.unregisterListener(this)
            sink = null
        }

        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
            lowAccuracy = accuracy <= SensorManager.SENSOR_STATUS_ACCURACY_LOW
            accuracyLevel = accuracy
            lastSent = -999.0 // 정확도가 바뀌면 방향이 그대로여도 다음 값을 바로 보낸다(맞추기 창 표시용)
        }

        @Suppress("DEPRECATION")
        override fun onSensorChanged(e: SensorEvent) {
            val s = sink ?: return
            SensorManager.getRotationMatrixFromVector(rot, e.values)
            // 화면 방향에 맞춰 좌표계 보정(지도는 세로 고정이지만 안전하게).
            val (ax, ay) = when (activity.windowManager.defaultDisplay.rotation) {
                Surface.ROTATION_90 -> SensorManager.AXIS_Y to SensorManager.AXIS_MINUS_X
                Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Y
                Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y to SensorManager.AXIS_X
                else -> SensorManager.AXIS_X to SensorManager.AXIS_Y
            }
            SensorManager.remapCoordinateSystem(rot, ax, ay, remap)
            SensorManager.getOrientation(remap, orient)
            val az = orient[0].toDouble() // 라디안, 자북 기준
            // 흔들림 완화: 각도를 sin·cos로 나눠 저역 통과(359°↔0° 경계 문제 없음).
            if (!hasSmooth) {
                sinS = sin(az); cosS = cos(az); hasSmooth = true
            } else {
                sinS += 0.2 * (sin(az) - sinS)
                cosS += 0.2 * (cos(az) - cosS)
            }
            var deg = Math.toDegrees(atan2(sinS, cosS)) + declination
            deg = ((deg % 360) + 360) % 360
            // 회전 벡터 values[4] = 방향 오차 추정(라디안, 없으면 -1). 30° 넘으면 부정확.
            val estErr = if (e.values.size > 4) e.values[4] else -1f
            val low = lowAccuracy || estErr > Math.toRadians(30.0)
            // 초당 10번까지, 1° 이상 바뀔 때만 보낸다.
            val now = SystemClock.elapsedRealtime()
            // 처음(lastSent < 0)이면 바로 보낸다. 예전엔 -999와의 차이를 360에서 빼 음수가 되어
            // '1° 미만 변화'로 판정 → 값을 한 번도 보내지 못했다.
            if (lastSent >= 0) {
                var diff = Math.abs(deg - lastSent)
                if (diff > 180) diff = 360 - diff
                if (now - lastSentAt < 100 || diff < 1.0) return
            }
            lastSent = deg
            lastSentAt = now
            val errDeg = if (estErr >= 0f) Math.toDegrees(estErr.toDouble()) else -1.0
            s.success(mapOf("h" to deg, "low" to low, "acc" to accuracyLevel, "err" to errDeg))
        }
    }
}
