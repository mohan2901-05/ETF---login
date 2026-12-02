package com.example.etf_loans

import android.graphics.Bitmap
import android.graphics.Matrix
import android.graphics.PointF
import android.media.FaceDetector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "etf_loans/face_position", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            if (call.method != "detect") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val pixels = call.argument<ByteArray>("luminance")
            val width = call.argument<Int>("width") ?: 0
            val height = call.argument<Int>("height") ?: 0
            val rotation = call.argument<Int>("rotation") ?: 0
            if (pixels == null || width !in 2..320 || height !in 2..320 || width % 2 != 0 ||
                height % 2 != 0 || pixels.size != width * height || rotation !in listOf(0, 90, 180, 270)) {
                pixels?.fill(0)
                result.error("invalid_frame", "Camera frame format is unavailable.", null)
                return@setMethodCallHandler
            }
            try {
                result.success(detect(pixels, width, height, rotation))
            } catch (_: RuntimeException) {
                result.error("detection_failed", "Face position could not be checked.", null)
            } finally {
                pixels.fill(0)
            }
        }
    }

    private fun detect(pixels: ByteArray, width: Int, height: Int, rotation: Int): List<Double>? {
        val colors = IntArray(pixels.size) { index ->
            val value = pixels[index].toInt() and 0xff
            -0x1000000 or (value shl 16) or (value shl 8) or value
        }
        val source = try {
            Bitmap.createBitmap(colors, width, height, Bitmap.Config.RGB_565)
        } finally {
            colors.fill(0)
        }
        var rotated: Bitmap? = null
        try {
            val matrix = Matrix().apply { postRotate(rotation.toFloat()) }
            val upright = Bitmap.createBitmap(source, 0, 0, width, height, matrix, false)
            rotated = upright
            val faces = arrayOfNulls<FaceDetector.Face>(2)
            val detector = FaceDetector(upright.width, upright.height, faces.size)
            if (detector.findFaces(upright, faces) != 1) return null
            val face = faces[0] ?: return null
            if (face.confidence() < FaceDetector.Face.CONFIDENCE_THRESHOLD) return null
            val center = PointF().also(face::getMidPoint)
            return listOf(center.x.toDouble() / upright.width, center.y.toDouble() / upright.height,
                face.eyesDistance().toDouble() / minOf(upright.width, upright.height))
        } finally {
            if (rotated !== source) rotated?.recycle()
            source.recycle()
        }
    }
}
