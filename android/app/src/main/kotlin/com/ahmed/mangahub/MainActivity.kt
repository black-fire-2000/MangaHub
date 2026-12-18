package com.ahmed.mangahub

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.content.ContentValues
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.util.Base64
import android.view.KeyEvent
import android.view.WindowManager
import android.webkit.CookieManager
import androidx.core.app.NotificationCompat
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

import com.ahmed.mangahub.ads.AdsPlugin
import com.ahmed.mangahub.delta.DeltaUpdatePlugin

class MainActivity : FlutterFragmentActivity() {
    private var volumeChannel: MethodChannel? = null
    @Volatile var volumePagingEnabled: Boolean = false
    private var pendingResult: MethodChannel.Result? = null
    private var pendingAction: String? = null
    private var pendingBase64: String? = null
    private var pendingSourcePath: String? = null
    private var widgetMangaKey: String? = null
    private var widgetChapterUrl: String? = null

    companion object {
        private const val REQ_PICK_FILE = 4101
        private const val REQ_CREATE_FILE = 4102
        private const val REQ_PICK_FOLDER = 4103
        private const val REQ_NOTIF = 4104
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        captureWidgetIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureWidgetIntent(intent)
    }

    private fun captureWidgetIntent(intent: Intent?) {
        val key = intent?.getStringExtra("openMangaKey")
        if (!key.isNullOrEmpty()) {
            widgetMangaKey = key
            widgetChapterUrl = intent.getStringExtra("openChapterUrl")
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DeltaUpdatePlugin.register(flutterEngine, this)
        AdsPlugin.register(flutterEngine, this)
        volumeChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "mangahub/volume")
        volumeChannel?.setMethodCallHandler { call, result ->
            if (call.method == "setEnabled") {
                volumePagingEnabled = call.arguments as? Boolean ?: false
                result.success(null)
            } else result.notImplemented()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mangahub/system")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "notify" -> result.success(notify(
                        call.argument<String>("title") ?: "MangaHub",
                        call.argument<String>("body") ?: ""))
                    "cancelSourceAlerts" -> {
                        cancelSourceAlerts(); result.success(null)
                    }
                    "isWifi" -> result.success(isWifi())
                    // كوكيز WebView كاملة بما فيها HttpOnly (مثل
                    // cf_clearance) التي لا يراها document.cookie —
                    // سبب حلقة «يحتاج تحقق» رغم نجاح التحقق بصريًا.
                    "cookiesForUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        val cm = CookieManager.getInstance()
                        cm.setAcceptCookie(true)
                        cm.flush()
                        result.success(
                            if (url.isEmpty()) "" else cm.getCookie(url) ?: "")
                    }
                    "biometricAvailable" -> result.success(biometricAvailable())
                    "authenticateBiometric" -> authenticateBiometric(
                        call.argument<String>("title") ?: "MangaHub", result)
                    "deleteUri" -> result.success(
                        deleteUri(call.argument<String>("uri") ?: ""))
                    "listPublicBackups" -> result.success(listPublicBackups())
                    "setAppIcon" -> result.success(
                        setAppIcon(call.argument<Int>("index") ?: 0))
                    "batteryLevel" -> result.success(
                        (getSystemService(Context.BATTERY_SERVICE) as BatteryManager)
                            .getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
                    "setBrightness" -> {
                        val v = call.argument<Double>("value") ?: -1.0
                        val attrs = window.attributes
                        attrs.screenBrightness =
                            if (v < 0) WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                            else v.toFloat().coerceIn(0.01f, 1f)
                        window.attributes = attrs
                        result.success(null)
                    }
                    "keepScreenOn" -> {
                        if (call.argument<Boolean>("on") == true)
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        else
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        result.success(null)
                    }
                    "playTone" -> {
                        try {
                            ToneGenerator(AudioManager.STREAM_NOTIFICATION, 80)
                                .startTone(ToneGenerator.TONE_PROP_ACK, 350)
                        } catch (_: Exception) {}
                        result.success(null)
                    }
                    "shareText" -> {
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, call.argument<String>("text") ?: "")
                            putExtra(Intent.EXTRA_SUBJECT, call.argument<String>("subject"))
                        }
                        startActivity(Intent.createChooser(intent, null))
                        result.success(null)
                    }
                    "pickFiles" -> {
                        pendingResult = result; pendingAction = "pickFiles"
                        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE); type = "*/*"
                            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                        }, REQ_PICK_FILE)
                    }
                    "writePublicDownload" -> result.success(writePublicDownload(
                        call.argument<String>("subdir") ?: "",
                        call.argument<String>("name") ?: "chapter.cbz",
                        call.argument<String>("base64") ?: "",
                        call.argument<String>("mime") ?: "application/x-cbz"))
                    "writeToChosenFolder" -> result.success(writeToChosenFolder(
                        call.argument<String>("treeUri") ?: "",
                        call.argument<String>("subdir") ?: "",
                        call.argument<String>("name") ?: "chapter.cbz",
                        call.argument<String>("base64") ?: ""))
                    "listTree" -> result.success(
                        listTree(call.argument<String>("treeUri") ?: ""))
                    "openUrl" -> {
                        try {
                            val uri = Uri.parse(
                                call.argument<String>("url") ?: "")
                            // http/https فقط: روابط الأعمال تأتي من
                            // مصادر خارجية ولا تفتح مخططات نظام.
                            if (uri.scheme != "http" &&
                                uri.scheme != "https") {
                                result.success(false)
                            } else {
                                startActivity(
                                    Intent(Intent.ACTION_VIEW, uri))
                                result.success(true)
                            }
                        } catch (_: Exception) { result.success(false) }
                    }
                    "createShortcut" -> result.success(createShortcut(
                        call.argument<String>("key") ?: "",
                        call.argument<String>("title") ?: "MangaHub"))
                    "pickFile" -> {
                        pendingResult = result; pendingAction = "pickFile"
                        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE); type = "*/*"
                        }, REQ_PICK_FILE)
                    }
                    "createFile" -> {
                        pendingResult = result; pendingAction = "createFile"
                        pendingBase64 = call.argument<String>("base64")
                        startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = call.argument<String>("mime")
                                ?: "application/json"
                            putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                        }, REQ_CREATE_FILE)
                    }
                    "pickFolder" -> {
                        pendingResult = result; pendingAction = "pickFolder"
                        startActivityForResult(
                            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), REQ_PICK_FOLDER)
                    }
                    "writeToFolder" -> result.success(writeToFolder(
                        call.argument<String>("treeUri") ?: "",
                        call.argument<String>("name") ?: "backup.json",
                        call.argument<String>("base64") ?: ""))
                    "listFolderFiles" -> result.success(
                        listFolderFiles(call.argument<String>("treeUri") ?: ""))
                    "readUri" -> result.success(
                        readUri(call.argument<String>("uri") ?: ""))
                    "updateWidget" -> {
                        ContinueWidgetProvider.refresh(this)
                        result.success(null)
                    }
                    "widgetTarget" -> {
                        val key = widgetMangaKey
                        val chapter = widgetChapterUrl
                        widgetMangaKey = null
                        widgetChapterUrl = null
                        if (key.isNullOrEmpty()) result.success(null)
                        else result.success(mapOf(
                            "mangaKey" to key,
                            "chapterUrl" to (chapter ?: "")))
                    }
                    "setSecureScreen" -> {
                        // FLAG_SECURE اختياري من الإعدادات (مطفي افتراضيًا):
                        // يمنع لقطات الشاشة والتسجيل ومعاينة المهام الأخيرة.
                        if (call.argument<Boolean>("on") == true)
                            window.addFlags(
                                WindowManager.LayoutParams.FLAG_SECURE)
                        else
                            window.clearFlags(
                                WindowManager.LayoutParams.FLAG_SECURE)
                        result.success(null)
                    }
                    "copyUriToFile" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val dest = call.argument<String>("destPath") ?: ""
                        // نسخ متدفق على خيط خلفي: ملف فصل كبير لا
                        // يجمّد الواجهة ولا يُحمَّل في الذاكرة.
                        Thread {
                            val ok = copyUriToFile(uri, dest)
                            runOnUiThread { result.success(ok) }
                        }.start()
                    }
                    "pickArchiveFiles" -> {
                        pendingResult = result
                        pendingAction = "pickArchiveFiles"
                        startActivityForResult(
                            Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                            }, REQ_PICK_FILE)
                    }
                    "createFileFromPath" -> {
                        pendingResult = result
                        pendingAction = "createFileFromPath"
                        pendingSourcePath = call.argument<String>("sourcePath")
                        startActivityForResult(
                            Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = call.argument<String>("mime")
                                    ?: "application/octet-stream"
                                putExtra(Intent.EXTRA_TITLE,
                                    call.argument<String>("name"))
                            }, REQ_CREATE_FILE)
                    }
                    "writePublicDownloadFromFile" -> {
                        val subdir = call.argument<String>("subdir") ?: ""
                        val name = call.argument<String>("name")
                            ?: "chapter.cbz"
                        val source = call.argument<String>("sourcePath") ?: ""
                        val mime = call.argument<String>("mime")
                            ?: "application/x-cbz"
                        Thread {
                            val uri = writePublicDownloadFromFile(
                                subdir, name, source, mime)
                            runOnUiThread { result.success(uri) }
                        }.start()
                    }
                    "writeToChosenFolderFromFile" -> {
                        val treeUri = call.argument<String>("treeUri") ?: ""
                        val subdir = call.argument<String>("subdir") ?: ""
                        val name = call.argument<String>("name")
                            ?: "chapter.cbz"
                        val source = call.argument<String>("sourcePath") ?: ""
                        Thread {
                            val uri = writeToChosenFolderFromFile(
                                treeUri, subdir, name, source)
                            runOnUiThread { result.success(uri) }
                        }.start()
                    }
                    "storageSpace" -> {
                        val stat = StatFs(Environment.getDataDirectory().path)
                        result.success(listOf(stat.availableBytes, stat.totalBytes))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val result = pendingResult ?: return
        val action = pendingAction
        pendingResult = null; pendingAction = null
        if (action == "pickArchiveFiles") {
            if (resultCode != RESULT_OK || data == null) {
                result.success(null); return
            }
            val uris = mutableListOf<Uri>()
            val clip = data.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount)
                    clip.getItemAt(i).uri?.let { uris.add(it) }
            } else data.data?.let { uris.add(it) }
            // نسخ متدفق إلى ملفات مؤقتة بدل base64 في الذاكرة.
            Thread {
                val dir = java.io.File(cacheDir, "picked-archives")
                dir.mkdirs()
                val out = uris.mapIndexedNotNull { i, uri ->
                    val name = displayName(uri) ?: "archive.cbz"
                    val dest = java.io.File(
                        dir, System.currentTimeMillis().toString() +
                            "-" + i + "-" +
                            name.replace(Regex("[^A-Za-z0-9._-]"), "_"))
                    if (copyUriToFile(uri.toString(), dest.absolutePath))
                        mapOf("name" to name, "path" to dest.absolutePath)
                    else null
                }
                runOnUiThread { result.success(out) }
            }.start()
            return
        }
        if (action == "pickFiles") {
            if (resultCode != RESULT_OK || data == null) { result.success(null); return }
            val uris = mutableListOf<Uri>()
            val clip = data.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uris.add(it) }
            } else data.data?.let { uris.add(it) }
            result.success(uris.map { uri ->
                mapOf("name" to (displayName(uri) ?: "archive.cbz"),
                      "base64" to (readUri(uri.toString()) ?: ""))
            })
            return
        }
        if (resultCode != RESULT_OK || data?.data == null) {
            result.success(
                if (action == "createFile" ||
                    action == "createFileFromPath") false else null)
            pendingSourcePath = null
            return
        }
        val uri = data.data!!
        when (action) {
            "pickFile" -> result.success(readUri(uri.toString()))
            "createFile" -> {
                var ok = false
                try {
                    contentResolver.openOutputStream(uri)?.use {
                        it.write(Base64.decode(pendingBase64 ?: "", Base64.DEFAULT))
                        ok = true
                    }
                } catch (_: Exception) {}
                result.success(ok)
            }
            "createFileFromPath" -> {
                val source = pendingSourcePath
                pendingSourcePath = null
                Thread {
                    var ok = false
                    try {
                        if (source != null) {
                            contentResolver.openOutputStream(uri)?.use { out ->
                                java.io.FileInputStream(source).use { input ->
                                    input.copyTo(out, 64 * 1024)
                                }
                                ok = true
                            }
                        }
                    } catch (_: Exception) {}
                    runOnUiThread { result.success(ok) }
                }.start()
            }
            "pickFolder" -> {
                try {
                    contentResolver.takePersistableUriPermission(uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                } catch (_: Exception) {}
                result.success(uri.toString())
            }
            else -> result.success(null)
        }
        pendingBase64 = null
    }

    /// Downloads/MangaHub/<subdir>/<name> عبر MediaStore (عام وقابل للنسخ).
    private fun writePublicDownload(subdir: String, name: String, base64: String, mime: String = "application/x-cbz"): String? =
        try {
            if (Build.VERSION.SDK_INT < 29) null else {
                val rel = if (subdir.isEmpty()) "Download/MangaHub"
                          else "Download/MangaHub/$subdir"
                val values = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, name)
                    put(MediaStore.Downloads.MIME_TYPE, mime)
                    put(MediaStore.Downloads.RELATIVE_PATH, rel)
                    put(MediaStore.Downloads.IS_PENDING, 1)
                }
                // إعادة تنزيل نفس الفصل تستبدل الملف لا تكرره
                // باسم «(1)» يتيمًا في مجلد التنزيلات.
                try {
                    contentResolver.delete(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                        MediaStore.Downloads.DISPLAY_NAME + "=? AND " +
                            MediaStore.Downloads.RELATIVE_PATH + "=?",
                        arrayOf(name, rel + "/"))
                } catch (_: Exception) {}
                val uri = contentResolver.insert(
                    MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                if (uri == null) null else {
                    contentResolver.openOutputStream(uri)?.use {
                        it.write(Base64.decode(base64, Base64.DEFAULT))
                    }
                    values.clear()
                    values.put(MediaStore.Downloads.IS_PENDING, 0)
                    contentResolver.update(uri, values, null, null)
                    uri.toString()
                }
            }
        } catch (_: Exception) { null }

    /// كتابة داخل مجلد SAF اختاره المستخدم، مع إنشاء مجلد العمل الفرعي.
    private fun writeToChosenFolder(
        treeUri: String, subdir: String, name: String, base64: String): String? =
        try {
            val tree = Uri.parse(treeUri)
            var parent = DocumentsContract.buildDocumentUriUsingTree(
                tree, DocumentsContract.getTreeDocumentId(tree))
            if (subdir.isNotEmpty()) {
                val existing = listFolderFiles(treeUri)
                    .firstOrNull { it["name"] == subdir }
                parent = if (existing != null) Uri.parse(existing["uri"])
                else DocumentsContract.createDocument(contentResolver, parent,
                    DocumentsContract.Document.MIME_TYPE_DIR, subdir) ?: parent
            }
            val doc = DocumentsContract.createDocument(
                contentResolver, parent, "application/x-cbz", name)
            if (doc == null) null else {
                contentResolver.openOutputStream(doc)?.use {
                    it.write(Base64.decode(base64, Base64.DEFAULT))
                }
                doc.toString()
            }
        } catch (_: Exception) { null }

    /// نسخ content:// إلى ملف محلي بثًّا بمخزن 64KB.
    private fun copyUriToFile(uriString: String, destPath: String): Boolean =
        try {
            val dest = java.io.File(destPath)
            dest.parentFile?.mkdirs()
            contentResolver.openInputStream(Uri.parse(uriString))?.use { input ->
                java.io.FileOutputStream(dest).use { out ->
                    input.copyTo(out, 64 * 1024)
                }
                true
            } ?: false
        } catch (_: Exception) { false }

    /// نسخ ملف محلي إلى Downloads/MangaHub بثًّا (بدل base64).
    private fun writePublicDownloadFromFile(
        subdir: String, name: String, sourcePath: String,
        mime: String = "application/x-cbz"): String? =
        try {
            if (Build.VERSION.SDK_INT < 29) null else {
                val rel = if (subdir.isEmpty()) "Download/MangaHub"
                          else "Download/MangaHub/$subdir"
                val values = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, name)
                    put(MediaStore.Downloads.MIME_TYPE, mime)
                    put(MediaStore.Downloads.RELATIVE_PATH, rel)
                    put(MediaStore.Downloads.IS_PENDING, 1)
                }
                try {
                    contentResolver.delete(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                        MediaStore.Downloads.DISPLAY_NAME + "=? AND " +
                            MediaStore.Downloads.RELATIVE_PATH + "=?",
                        arrayOf(name, rel + "/"))
                } catch (_: Exception) {}
                val uri = contentResolver.insert(
                    MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                if (uri == null) null else {
                    contentResolver.openOutputStream(uri)?.use { out ->
                        java.io.FileInputStream(sourcePath).use { input ->
                            input.copyTo(out, 64 * 1024)
                        }
                    }
                    values.clear()
                    values.put(MediaStore.Downloads.IS_PENDING, 0)
                    contentResolver.update(uri, values, null, null)
                    uri.toString()
                }
            }
        } catch (_: Exception) { null }

    /// نسخ ملف محلي إلى مجلد SAF بثًّا (بدل base64).
    private fun writeToChosenFolderFromFile(
        treeUri: String, subdir: String, name: String,
        sourcePath: String): String? =
        try {
            val tree = Uri.parse(treeUri)
            var parent = DocumentsContract.buildDocumentUriUsingTree(
                tree, DocumentsContract.getTreeDocumentId(tree))
            if (subdir.isNotEmpty()) {
                val existing = listFolderFiles(treeUri)
                    .firstOrNull { it["name"] == subdir }
                parent = if (existing != null) Uri.parse(existing["uri"])
                else DocumentsContract.createDocument(contentResolver, parent,
                    DocumentsContract.Document.MIME_TYPE_DIR, subdir) ?: parent
            }
            val doc = DocumentsContract.createDocument(
                contentResolver, parent, "application/x-cbz", name)
            if (doc == null) null else {
                contentResolver.openOutputStream(doc)?.use { out ->
                    java.io.FileInputStream(sourcePath).use { input ->
                        input.copyTo(out, 64 * 1024)
                    }
                }
                doc.toString()
            }
        } catch (_: Exception) { null }

    private fun displayName(uri: Uri): String? = try {
        contentResolver.query(uri, arrayOf(
            DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
    } catch (_: Exception) { null }

    /// شجرة مجلد كاملة: كل عنصر {name, uri, path, dir}.
    private fun listTree(treeUri: String): List<Map<String, String>> {
        val out = mutableListOf<Map<String, String>>()
        try {
            val tree = Uri.parse(treeUri)
            val rootId = DocumentsContract.getTreeDocumentId(tree)
            fun walk(docId: String, prefix: String, depth: Int) {
                if (depth > 6 || out.size > 20000) return
                val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId)
                contentResolver.query(childrenUri, arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_MIME_TYPE
                ), null, null, null)?.use { cursor ->
                    while (cursor.moveToNext()) {
                        val id = cursor.getString(0) ?: continue
                        val name = cursor.getString(1) ?: continue
                        val mime = cursor.getString(2) ?: ""
                        val isDir = mime == DocumentsContract.Document.MIME_TYPE_DIR
                        val path = if (prefix.isEmpty()) name else "$prefix/$name"
                        out.add(mapOf(
                            "name" to name, "path" to path,
                            "dir" to if (isDir) "1" else "0",
                            "uri" to DocumentsContract
                                .buildDocumentUriUsingTree(tree, id).toString()))
                        if (isDir) walk(id, path, depth + 1)
                    }
                }
            }
            walk(rootId, "", 0)
        } catch (_: Exception) {}
        return out
    }

    private fun createShortcut(key: String, title: String): Boolean = try {
        if (Build.VERSION.SDK_INT < 26) false else {
            val manager = getSystemService(ShortcutManager::class.java)
            if (manager == null || !manager.isRequestPinShortcutSupported) false
            else {
                val intent = Intent(this, MainActivity::class.java).apply {
                    action = Intent.ACTION_VIEW
                    putExtra("openMangaKey", key)
                }
                val info = ShortcutInfo.Builder(this, "manga-" + key.hashCode())
                    .setShortLabel(title.take(24))
                    .setLongLabel(title)
                    .setIcon(Icon.createWithResource(this, R.mipmap.ic_launcher))
                    .setIntent(intent)
                    .build()
                manager.requestPinShortcut(info, null)
            }
        }
    } catch (_: Exception) { false }

    private fun readUri(uriString: String): String? = try {
        contentResolver.openInputStream(Uri.parse(uriString))?.use {
            Base64.encodeToString(it.readBytes(), Base64.NO_WRAP)
        }
    } catch (_: Exception) { null }

    private fun writeToFolder(treeUri: String, name: String, base64: String): Boolean =
        try {
            val tree = Uri.parse(treeUri)
            val parentUri = DocumentsContract.buildDocumentUriUsingTree(
                tree, DocumentsContract.getTreeDocumentId(tree))
            val docUri = DocumentsContract.createDocument(
                contentResolver, parentUri, "application/json", name)
            if (docUri == null) false else {
                contentResolver.openOutputStream(docUri)?.use {
                    it.write(Base64.decode(base64, Base64.DEFAULT))
                }
                true
            }
        } catch (_: Exception) { false }

    private fun listFolderFiles(treeUri: String): List<Map<String, String>> {
        val out = mutableListOf<Map<String, String>>()
        try {
            val tree = Uri.parse(treeUri)
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
                tree, DocumentsContract.getTreeDocumentId(tree))
            contentResolver.query(childrenUri, arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME
            ), null, null, null)?.use { cursor ->
                while (cursor.moveToNext()) {
                    val docId = cursor.getString(0)
                    val name = cursor.getString(1) ?: continue
                    out.add(mapOf("name" to name, "uri" to
                        DocumentsContract.buildDocumentUriUsingTree(tree, docId).toString()))
                }
            }
        } catch (_: Exception) {}
        return out
    }

    private fun biometricAvailable(): Boolean = try {
        BiometricManager.from(this).canAuthenticate(
            BiometricManager.Authenticators.BIOMETRIC_WEAK
        ) == BiometricManager.BIOMETRIC_SUCCESS
    } catch (_: Exception) { false }

    private fun authenticateBiometric(title: String, result: MethodChannel.Result) {
        try {
            val prompt = BiometricPrompt(
                this, ContextCompat.getMainExecutor(this),
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(
                        r: BiometricPrompt.AuthenticationResult
                    ) { result.success(true) }
                    override fun onAuthenticationError(
                        code: Int, msg: CharSequence
                    ) { result.success(false) }
                    override fun onAuthenticationFailed() {}
                })
            val info = BiometricPrompt.PromptInfo.Builder()
                .setTitle(title)
                .setNegativeButtonText("استخدام الرقم السري")
                .setAllowedAuthenticators(
                    BiometricManager.Authenticators.BIOMETRIC_WEAK)
                .build()
            prompt.authenticate(info)
        } catch (_: Exception) { result.success(false) }
    }

    private fun deleteUri(uriString: String): Boolean = try {
        val uri = Uri.parse(uriString)
        try {
            DocumentsContract.deleteDocument(contentResolver, uri)
        } catch (_: Exception) {
            contentResolver.delete(uri, null, null) > 0
        }
    } catch (_: Exception) { false }

    /// نسخ mangahub-backup*.json في Downloads/MangaHub، الأحدث أولًا.
    private fun listPublicBackups(): List<Map<String, String>> {
        val out = mutableListOf<Map<String, String>>()
        if (Build.VERSION.SDK_INT < 29) return out
        try {
            val projection = arrayOf(
                MediaStore.Downloads._ID,
                MediaStore.Downloads.DISPLAY_NAME,
                MediaStore.Downloads.DATE_MODIFIED)
            val selection =
                MediaStore.Downloads.RELATIVE_PATH + " LIKE ? AND " +
                    MediaStore.Downloads.DISPLAY_NAME + " LIKE ?"
            val args = arrayOf("Download/MangaHub%", "mangahub-backup%")
            contentResolver.query(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI, projection,
                selection, args,
                MediaStore.Downloads.DATE_MODIFIED + " DESC"
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val id = cursor.getLong(0)
                    val name = cursor.getString(1) ?: continue
                    val uri = android.content.ContentUris.withAppendedId(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI, id)
                    out.add(mapOf("name" to name, "uri" to uri.toString()))
                }
            }
        } catch (_: Exception) {}
        return out
    }

    private fun setAppIcon(index: Int): Boolean = try {
        val aliases = listOf(
            ".IconBlue", ".IconTeal", ".IconOrange", ".IconPink")
        val chosen = aliases[index.coerceIn(0, aliases.size - 1)]
        for (alias in aliases) {
            packageManager.setComponentEnabledSetting(
                android.content.ComponentName(packageName, packageName + alias),
                if (alias == chosen)
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                else
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP)
        }
        true
    } catch (_: Exception) { false }

    private fun notify(title: String, body: String): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(
                this, Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIF)
            return false
        }
        val manager =
            getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(
                "mangahub", "MangaHub", NotificationManager.IMPORTANCE_DEFAULT))
        }
        val notification = NotificationCompat.Builder(this, "mangahub")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title).setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setAutoCancel(true).build()
        manager.notify((System.currentTimeMillis() % 100000).toInt(), notification)
        return true
    }

    /// إلغاء إشعارات «تنبيه مصادر مانجا هاب» القائمة من نسخ أقدم
    /// فقط (بالعنوان)، دون مساس إشعارات الفصول الجديدة.
    private fun cancelSourceAlerts() {
        try {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE)
                as NotificationManager
            for (active in manager.activeNotifications) {
                val title = active.notification.extras
                    .getCharSequence("android.title")?.toString() ?: ""
                if (title.contains("تنبيه مصادر") ||
                    title.contains("source alert", ignoreCase = true)) {
                    manager.cancel(active.id)
                }
            }
        } catch (_: Exception) {}
    }

    private fun isWifi(): Boolean {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = cm.getNetworkCapabilities(cm.activeNetwork ?: return false)
            ?: return false
        return caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (volumePagingEnabled) {
            when (keyCode) {
                KeyEvent.KEYCODE_VOLUME_DOWN -> {
                    volumeChannel?.invokeMethod("volumeDown", null); return true
                }
                KeyEvent.KEYCODE_VOLUME_UP -> {
                    volumeChannel?.invokeMethod("volumeUp", null); return true
                }
            }
        }
        return super.onKeyDown(keyCode, event)
    }
}
