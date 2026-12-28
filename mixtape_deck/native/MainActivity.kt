package com.mixtape.mixtape_deck

import android.app.ActivityManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.DocumentsContract
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class MainActivity : FlutterActivity() {
    private var bridge: PlayerBridge? = null

    // "Save as" for a big file (song export): waiting for the chosen place.
    private var saveResult: MethodChannel.Result? = null
    private var savePath: String? = null
    private val saveRequest = 4711

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        NativeLog.init(applicationContext)
        NativeLog.add("activity configureFlutterEngine")
        bridge?.dispose()
        bridge = PlayerBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mixtapezz/app")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Back button on the home screen: send the app to the background (music keeps playing).
                    "moveToBack" -> {
                        moveTaskToBack(true)
                        result.success(null)
                    }
                    // Why did Android end this app's previous process? (log helper)
                    "exitReasons" -> result.success(exitReasons())
                    "batteryExempt" -> result.success(batteryExempt())
                    "requestBatteryExemption" -> {
                        result.success(requestBatteryExemption())
                    }
                    "saveFile" -> saveFile(
                        call.argument<String>("path")!!,
                        call.argument<String>("name")!!,
                        result
                    )
                    else -> result.notImplemented()
                }
            }
    }

    private fun saveFile(path: String, name: String, result: MethodChannel.Result) {
        if (saveResult != null) {
            result.error("busy", "Already saving a file", null)
            return
        }
        saveResult = result
        savePath = path
        try {
            startActivityForResult(
                Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("application/zip")
                    .putExtra(Intent.EXTRA_TITLE, name),
                saveRequest
            )
        } catch (e: Throwable) {
            saveResult = null
            result.error("save", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != saveRequest) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = saveResult ?: return
        val path = savePath
        saveResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null || path == null) {
            result.success(false)
            return
        }
        Thread {
            try {
                contentResolver.openOutputStream(uri)!!.use { out ->
                    File(path).inputStream().use { it.copyTo(out) }
                }
                runOnUiThread { result.success(true) }
            } catch (e: Throwable) {
                try {
                    DocumentsContract.deleteDocument(contentResolver, uri)
                } catch (_: Throwable) {
                }
                runOnUiThread { result.error("save", e.message, null) }
            }
        }.start()
    }

    override fun onResume() {
        super.onResume()
        bridge?.setVisible(true)
    }

    override fun onPause() {
        bridge?.setVisible(false)
        super.onPause()
    }

    override fun onDestroy() {
        NativeLog.add("activity onDestroy (changing=$isChangingConfigurations)")
        bridge?.dispose()
        bridge = null
        super.onDestroy()
    }

    private fun batteryExempt(): Boolean = try {
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        pm.isIgnoringBatteryOptimizations(packageName)
    } catch (_: Throwable) {
        false
    }

    private fun requestBatteryExemption(): Boolean {
        try {
            startActivity(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                    .setData(Uri.parse("package:$packageName"))
            )
            return true
        } catch (_: Throwable) {
        }
        return try {
            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun reasonName(r: Int): String = when (r) {
        0 -> "UNKNOWN"
        1 -> "EXIT_SELF"
        2 -> "SIGNALED"
        3 -> "LOW_MEMORY"
        4 -> "CRASH"
        5 -> "CRASH_NATIVE"
        6 -> "ANR"
        7 -> "INITIALIZATION_FAILURE"
        8 -> "PERMISSION_CHANGE"
        9 -> "EXCESSIVE_RESOURCE_USAGE"
        10 -> "USER_REQUESTED"
        11 -> "USER_STOPPED"
        12 -> "DEPENDENCY_DIED"
        13 -> "OTHER"
        14 -> "FREEZER"
        15 -> "PACKAGE_STATE_CHANGE"
        16 -> "PACKAGE_UPDATED"
        else -> "#$r"
    }

    private fun exitReasons(): List<String> {
        if (Build.VERSION.SDK_INT < 30) return emptyList()
        return try {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val fmt = SimpleDateFormat("MM-dd HH:mm:ss", Locale.US)
            am.getHistoricalProcessExitReasons(null, 0, 6).map {
                "${fmt.format(Date(it.timestamp))} reason=${reasonName(it.reason)} " +
                    "importance=${it.importance} status=${it.status} " +
                    "proc=${it.processName} desc=${it.description}"
            }
        } catch (e: Throwable) {
            listOf("exitReasons failed: $e")
        }
    }
}
