package com.example.etf_loans

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Matrix
import android.graphics.PointF
import android.media.FaceDetector
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

class MainActivity : FlutterActivity() {
    private var pdfSave: Pair<ByteArray, MethodChannel.Result>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "etf_loans/loan_pdf").setMethodCallHandler { call, result ->
            val bytes = call.argument<ByteArray>("bytes")
            val filename = call.argument<String>("filename")
            if (bytes == null || bytes.size !in 5..2_097_152 ||
                filename !in listOf("etf-kfs.pdf", "etf-agreement.pdf")) {
                result.error("invalid_pdf", "Document is unavailable.", null)
                return@setMethodCallHandler
            }
            try {
                when (call.method) {
                    "save" -> {
                        if (pdfSave != null) {
                            result.error("save_pending", "Finish saving the current document first.", null)
                            return@setMethodCallHandler
                        }
                        startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/pdf"
                            putExtra(Intent.EXTRA_TITLE, filename)
                        }, 2706)
                        pdfSave = bytes to result
                    }
                    "open" -> {
                        val directory = File(cacheDir, "loan-pdf").apply { mkdirs() }
                        directory.listFiles()?.filter { it.lastModified() < System.currentTimeMillis() - 60 * 60 * 1000 }
                            ?.forEach(File::delete)
                        val pdf = File.createTempFile("etf-", ".pdf", directory)
                        pdf.writeBytes(bytes)
                        val uri = FileProvider.getUriForFile(this, "$packageName.loan-pdf", pdf)
                        startActivity(Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/pdf")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        })
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("pdf_unavailable", "Could not open or save this PDF.", null)
            }
        }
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

    @Deprecated("Uses FlutterActivity's activity result dispatch for the document picker.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 2706) return
        val (bytes, result) = pdfSave ?: return
        pdfSave = null
        try {
            if (resultCode == Activity.RESULT_OK) {
                val uri = requireNotNull(data?.data)
                requireNotNull(contentResolver.openOutputStream(uri)).use { it.write(bytes) }
            }
            result.success(null)
        } catch (_: Exception) {
            result.error("save_failed", "Could not write the PDF.", null)
        } finally {
            bytes.fill(0)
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
