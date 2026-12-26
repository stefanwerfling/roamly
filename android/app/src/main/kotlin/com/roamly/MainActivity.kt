package com.roamly

import android.annotation.SuppressLint
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.roamly/steps").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> result.success(StepCounter.start(this))
                "read" -> result.success(StepCounter.read())
                "stop" -> { StepCounter.stop(); result.success(null) }
                "available" -> result.success(StepCounter.available(this))
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.roamly/power").setMethodCallHandler { call, result ->
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            when (call.method) {
                "status" -> result.success(
                    mapOf(
                        "powerSave" to pm.isPowerSaveMode,
                        "locationMode" to (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) pm.locationPowerSaveMode else 0),
                        "unrestricted" to pm.isIgnoringBatteryOptimizations(packageName),
                    )
                )
                "requestUnrestricted" -> {
                    result.success(requestUnrestricted(pm))
                }
                "keepScreenOn" -> {
                    if (call.argument<Boolean>("on") == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(null)
                }
                "dim" -> {
                    val attrs = window.attributes
                    attrs.screenBrightness = if (call.argument<Boolean>("on") == true) 0.01f
                        else WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    window.attributes = attrs
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.roamly/gallery").setMethodCallHandler { call, result ->
            if (call.method != "saveImage") return@setMethodCallHandler result.notImplemented()
            val path = call.argument<String>("path")!!
            val name = call.argument<String>("name")!!
            val takenAt = call.argument<Number>("takenAt")?.toLong() ?: System.currentTimeMillis()
            Thread {
                try {
                    val uri = saveImage(File(path), name, takenAt)
                    runOnUiThread { result.success(uri) }
                } catch (e: Exception) {
                    runOnUiThread { result.error("save_failed", e.message, null) }
                }
            }.start()
        }
    }

    /** Asks Android to exempt Roamly from battery optimisation (Doze / Samsung "sleeping apps"). */
    @SuppressLint("BatteryLife")
    private fun requestUnrestricted(pm: PowerManager): Boolean {
        if (pm.isIgnoringBatteryOptimizations(packageName)) return true
        return try {
            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
            false
        } catch (e: Exception) {
            try { startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)) } catch (_: Exception) {}
            false
        }
    }

    /** Copies the photo into DCIM/Roamly so it shows up in the gallery as its own album. */
    private fun saveImage(src: File, name: String, takenAt: Long): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, name)
                put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                put(MediaStore.Images.Media.DATE_TAKEN, takenAt)
                put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_DCIM + "/Roamly")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore insert failed")
            try {
                resolver.openOutputStream(uri)!!.use { out -> src.inputStream().use { it.copyTo(out) } }
                values.clear()
                values.put(MediaStore.Images.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
            return uri.toString()
        }
        @Suppress("DEPRECATION")
        val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DCIM), "Roamly")
        dir.mkdirs()
        val dst = File(dir, name)
        src.copyTo(dst, overwrite = true)
        MediaScannerConnection.scanFile(this, arrayOf(dst.path), arrayOf("image/jpeg"), null)
        return dst.path
    }
}
