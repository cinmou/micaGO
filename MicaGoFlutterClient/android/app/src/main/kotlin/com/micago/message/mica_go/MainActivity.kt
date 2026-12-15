package com.micago.message.mica_go

import android.content.Intent
import android.content.ClipboardManager
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.drawable.Icon
import android.graphics.fonts.SystemFonts
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import android.view.View
import android.view.ViewGroup
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt
import java.io.File
import java.util.UUID

class MainActivity : FlutterActivity() {
    private val channelName = "micago/keepalive"
    private val shareChannelName = "micago/share"
    private val scrollCaptureChannelName = "micago/scroll_capture"
    private val shareTargetCategory = "com.micago.message.SHARE_TARGET"
    private var shareChannel: MethodChannel? = null
    private var scrollCaptureChannel: MethodChannel? = null
    private var scrollCaptureInstalled = false
    private var pendingShare: Map<String, Any?>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val launcherIcons = LauncherIcons(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "micago/launcher_icons")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "current" -> result.success(launcherIcons.current())
                        "select" -> result.success(launcherIcons.select(call.argument<String>("icon") ?: ""))
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("launcher_icon_failed", "Unable to change launcher icon", null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "micago/system_fonts")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getUpdatedEmojiFontPath" -> result.success(findUpdatedEmojiFontPath())
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "micago/updater")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "canInstallPackages" -> {
                            val allowed = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                                packageManager.canRequestPackageInstalls()
                            result.success(allowed)
                        }
                        "openInstallPermissionSettings" -> {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                val intent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName"),
                                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                startActivity(intent)
                            }
                            result.success(true)
                        }
                        "installApk" -> {
                            val rawPath = call.argument<String>("path")?.trim().orEmpty()
                            if (rawPath.isEmpty()) {
                                result.error("invalid_path", "Missing APK path", null)
                                return@setMethodCallHandler
                            }
                            val updatesRoot = File(cacheDir, "updates").canonicalFile
                            val apkFile = File(rawPath).canonicalFile
                            val insideUpdates = apkFile.path.startsWith(updatesRoot.path + File.separator)
                            if (!insideUpdates || !apkFile.isFile || !apkFile.name.endsWith(".apk", ignoreCase = true)) {
                                result.error("invalid_path", "APK file is not inside updates cache", null)
                                return@setMethodCallHandler
                            }
                            val contentUri = FileProvider.getUriForFile(
                                this,
                                "$packageName.update_fileprovider",
                                apkFile,
                            )
                            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(contentUri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(installIntent)
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("install_failed", error.message ?: "Unable to launch package installer", null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> { startKeepAlive(); result.success(true) }
                    "stop" -> { stopKeepAlive(); result.success(true) }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "micago/unified_push_compat")
            .setMethodCallHandler { call, result ->
                try {
                    val instance = call.argument<String>("instance")?.takeIf { it.isNotBlank() } ?: "micago"
                    when (call.method) {
                        "register" -> {
                            val vapid = call.argument<String>("vapid")
                            MicaGoPushKeyManager.register(applicationContext, instance, vapid)
                            result.success(true)
                        }
                        "unregister" -> {
                            MicaGoPushKeyManager.unregister(applicationContext, instance)
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("unified_push_failed", error.message ?: "UnifiedPush operation failed", null)
                }
            }
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannelName)
        shareChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "readClipboardFiles" -> {
                    val clipboard = getSystemService(CLIPBOARD_SERVICE) as ClipboardManager
                    val clip = clipboard.primaryClip
                    val uris = (0 until (clip?.itemCount ?: 0)).mapNotNull {
                        clip?.getItemAt(it)?.uri
                    }.filter { it.scheme == "content" || it.scheme == "file" }
                    if (uris.isEmpty()) {
                        result.success(emptyList<String>())
                    } else {
                        Thread {
                            val directory = File(cacheDir, "micago-paste-${UUID.randomUUID()}")
                            try {
                                check(directory.mkdirs())
                                val paths = uris.mapIndexed { index, uri ->
                                    var name = uri.lastPathSegment ?: "attachment"
                                    if (uri.scheme == "content") {
                                        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                                            if (cursor.moveToFirst() && !cursor.isNull(0)) name = cursor.getString(0)
                                        }
                                    }
                                    name = File(name).name.takeUnless { it.isBlank() || it == "." || it == ".." } ?: "attachment"
                                    if (!name.contains('.')) {
                                        val mime = contentResolver.getType(uri)
                                        val ext = mime?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
                                        if (!ext.isNullOrBlank()) {
                                            name = "$name.$ext"
                                        }
                                    }
                                    val targetDirectory = File(directory, "$index").apply { check(mkdir()) }
                                    val target = File(targetDirectory, name)
                                    contentResolver.openInputStream(uri).use { input ->
                                        checkNotNull(input) { "Unable to read clipboard file" }
                                        target.outputStream().use { output -> input.copyTo(output) }
                                    }
                                    target.absolutePath
                                }
                                runOnUiThread { result.success(paths) }
                            } catch (error: Exception) {
                                directory.deleteRecursively()
                                runOnUiThread { result.error("clipboard_file_failed", "Unable to read clipboard files", null) }
                            }
                        }.start()
                    }
                }
                "getInitialShare" -> result.success(pendingShare)
                "clearInitialShare" -> {
                    pendingShare = null
                    result.success(true)
                }
                "setShareTargets" -> {
                    result.success(setShareTargets(call.arguments))
                }
                else -> result.notImplemented()
            }
        }
        scrollCaptureChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            scrollCaptureChannelName,
        )
        cleanupStalePasteCache()
        handleShareIntent(intent, emit = false)
    }

    private fun cleanupStalePasteCache() {
        Thread {
            try {
                val cutoff = System.currentTimeMillis() - 24L * 60L * 60L * 1000L
                cacheDir.listFiles { file ->
                    file.isDirectory && file.name.startsWith("micago-paste-") && file.lastModified() < cutoff
                }?.forEach { it.deleteRecursively() }
                val updatesDir = File(cacheDir, "updates")
                val updateCutoff = System.currentTimeMillis() - 3L * 24L * 60L * 60L * 1000L
                updatesDir.listFiles()?.forEach { file ->
                    if (file.name.endsWith(".part") || file.lastModified() < updateCutoff) {
                        file.delete()
                    }
                }
            } catch (_: Exception) {
                // Best-effort cleanup of stale paste temp folders.
            }
        }.start()
    }

    override fun onStart() {
        super.onStart()
        installScrollCapture()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent, emit = true)
    }

    // The FlutterView is only attached after configureFlutterEngine runs.
    private fun installScrollCapture() {
        if (scrollCaptureInstalled || Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        val channel = scrollCaptureChannel ?: return
        val view = findFlutterView(window.decorView) ?: return
        view.scrollCaptureHint = View.SCROLL_CAPTURE_HINT_INCLUDE
        view.setScrollCaptureCallback(FlutterScrollCapture(window, view, channel))
        scrollCaptureInstalled = true
    }

    private fun findFlutterView(view: View): FlutterView? {
        if (view is FlutterView) return view
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                findFlutterView(view.getChildAt(i))?.let { return it }
            }
        }
        return null
    }

    private fun findUpdatedEmojiFontPath(): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null
        return try {
            SystemFonts.getAvailableFonts()
                .mapNotNull { it.file }
                .filter { file ->
                    val path = file.absolutePath
                    val name = file.name.lowercase()
                    val isUpdatedSystemFont = path.startsWith("/data/fonts/")
                    val isAlternate3dFont = name.contains("3d") && !path.startsWith("/system/fonts/")
                    (isUpdatedSystemFont || isAlternate3dFont) &&
                        file.isFile &&
                        file.canRead() &&
                        name.contains("emoji") &&
                        !name.contains("flag") &&
                        (name.endsWith(".ttf") || name.endsWith(".otf") || name.endsWith(".ttc"))
                }
                .sortedWith(
                    compareByDescending<File> { it.name.lowercase().contains("3d") }
                        .thenByDescending { it.name.lowercase().contains("notocoloremoji") }
                        .thenByDescending { it.length() },
                )
                .firstOrNull()
                ?.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun startKeepAlive() {
        val intent = Intent(this, KeepAliveService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun stopKeepAlive() {
        val intent = Intent(this, KeepAliveService::class.java).apply {
            action = KeepAliveService.ACTION_STOP
        }
        startService(intent)
    }

    private fun handleShareIntent(intent: Intent?, emit: Boolean) {
        val payload = sharePayloadFrom(intent) ?: return
        pendingShare = payload
        if (emit) {
            shareChannel?.invokeMethod("onShare", payload)
        }
    }

    private fun sharePayloadFrom(intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null
        val action = intent.action ?: return null
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return null

        val uris = mutableListOf<String>()
        if (action == Intent.ACTION_SEND_MULTIPLE) {
            val streams = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            }
            streams?.forEach { uris.add(it.toString()) }
        } else {
            val stream = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            }
            if (stream != null) uris.add(stream.toString())
        }

        val text = intent.getStringExtra(Intent.EXTRA_TEXT)
        if (text.isNullOrBlank() && uris.isEmpty()) return null
        return mapOf(
            "action" to action,
            "mimeType" to intent.type,
            "text" to text,
            "subject" to intent.getStringExtra(Intent.EXTRA_SUBJECT),
            "targetChatGuid" to intent.getStringExtra("micago.share.targetChatGuid"),
            "uris" to uris,
        )
    }

    private fun setShareTargets(raw: Any?): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N_MR1 || raw !is List<*>) {
            return false
        }
        val manager = getSystemService(ShortcutManager::class.java) ?: return false
        val shortcuts = raw.take(8).mapIndexedNotNull { index, item ->
            val map = item as? Map<*, *> ?: return@mapIndexedNotNull null
            val guid = map["guid"] as? String ?: return@mapIndexedNotNull null
            val title = (map["title"] as? String)?.takeIf { it.isNotBlank() } ?: "micaGO"
            val avatarPath = map["avatarPath"] as? String
            val shortcutIcon = avatarPath
                ?.let { BitmapFactory.decodeFile(it) }
                ?.let { Icon.createWithBitmap(circularShortcutBitmap(it)) }
                ?: Icon.createWithResource(this, R.mipmap.ic_launcher_default)
            val intent = Intent(this, MainActivity::class.java).apply {
                action = Intent.ACTION_SEND
                type = "text/plain"
                putExtra("micago.share.targetChatGuid", guid)
            }
            ShortcutInfo.Builder(this, "share_${guid.hashCode().toUInt().toString(16)}")
                .setShortLabel(title.take(24))
                .setLongLabel(title)
                .setIcon(shortcutIcon)
                .setIntent(intent)
                .setCategories(setOf(shareTargetCategory))
                .setRank(index)
                .build()
        }
        // Keep notification conversation metadata when refreshing share targets.
        val conversations = manager.dynamicShortcuts.filterNot { it.id.startsWith("share_") }
        manager.dynamicShortcuts = (conversations + shortcuts).take(manager.maxShortcutCountPerActivity)
        return true
    }

    private fun circularShortcutBitmap(source: Bitmap): Bitmap {
        val iconSize = (96f * resources.displayMetrics.density)
            .roundToInt()
            .coerceAtLeast(96)
        val output = Bitmap.createBitmap(iconSize, iconSize, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(output)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = BitmapShader(source, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).also {
                val srcSize = minOf(source.width, source.height).toFloat()
                val left = (source.width - srcSize) / 2f
                val top = (source.height - srcSize) / 2f
                val src = RectF(left, top, left + srcSize, top + srcSize)
                val dst = RectF(0f, 0f, iconSize.toFloat(), iconSize.toFloat())
                val matrix = Matrix()
                matrix.setRectToRect(src, dst, Matrix.ScaleToFit.FILL)
                it.setLocalMatrix(matrix)
            }
        }
        val radius = iconSize / 2f
        canvas.drawCircle(radius, radius, radius, paint)
        return output
    }
}
