package com.mononote.mononote

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.mononote/android_files"
        private const val REQUEST_OPEN_DOCUMENT = 9101
        private const val REQUEST_CREATE_DOCUMENT = 9102
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingPickerResult: MethodChannel.Result? = null
    private var pendingPickerMode: Int = 0
    private var pendingSuggestedName: String = "note.md"

    override fun onCreate(savedInstanceState: Bundle?) {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                handleMethodCall(call, result)
            }
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAppStoragePath" -> {
                result.success(filesDir.absolutePath)
            }
            "openMarkdownDocument" -> {
                launchDocumentPicker(
                    mode = REQUEST_OPEN_DOCUMENT,
                    result = result,
                    intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                    }
                )
            }
            "pickSaveDocument" -> {
                val suggestedName = call.argument<String>("suggestedName") ?: "note.md"
                val mimeType = call.argument<String>("mimeType") ?: "text/markdown"
                pendingSuggestedName = suggestedName
                launchDocumentPicker(
                    mode = REQUEST_CREATE_DOCUMENT,
                    result = result,
                    intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = mimeType
                        putExtra(Intent.EXTRA_TITLE, suggestedName)
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                    }
                )
            }
            "readDocumentBytes" -> {
                val uriString = call.argument<String>("uri")
                if (uriString.isNullOrBlank()) {
                    result.error("INVALID_URI", "Missing document URI.", null)
                    return
                }
                executor.execute {
                    try {
                        val bytes = readBytes(Uri.parse(uriString))
                        mainHandler.post { result.success(bytes) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("READ_FAILED", e.message ?: "Unable to read document.", null)
                        }
                    }
                }
            }
            "writeDocumentBytes" -> {
                val uriString = call.argument<String>("uri")
                val bytes = call.argument<ByteArray>("bytes")
                if (uriString.isNullOrBlank() || bytes == null) {
                    result.error("INVALID_ARGS", "Missing URI or content bytes.", null)
                    return
                }
                executor.execute {
                    try {
                        writeBytes(Uri.parse(uriString), bytes)
                        mainHandler.post { result.success(true) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("WRITE_FAILED", e.message ?: "Unable to write document.", null)
                        }
                    }
                }
            }
            "shareFile" -> {
                val fileName = call.argument<String>("fileName") ?: "note.md"
                val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null) {
                    result.error("INVALID_ARGS", "Missing share payload bytes.", null)
                    return
                }
                executor.execute {
                    try {
                        val safeName = File(fileName).name.ifBlank { "note" }
                        val sharedDir = File(cacheDir, "shared").apply { mkdirs() }
                        val outFile = File(sharedDir, safeName)
                        outFile.writeBytes(bytes)
                        val shareUri = FileProvider.getUriForFile(
                            this,
                            "${packageName}.fileprovider",
                            outFile
                        )
                        mainHandler.post {
                            val shareIntent = Intent(Intent.ACTION_SEND).apply {
                                type = mimeType
                                putExtra(Intent.EXTRA_STREAM, shareUri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(Intent.createChooser(shareIntent, safeName))
                            result.success(true)
                        }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("SHARE_FAILED", e.message ?: "Unable to share file.", null)
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun launchDocumentPicker(
        mode: Int,
        result: MethodChannel.Result,
        intent: Intent
    ) {
        if (pendingPickerResult != null) {
            result.error("PICKER_BUSY", "Another file picker is already active.", null)
            return
        }
        pendingPickerResult = result
        pendingPickerMode = mode
        try {
            startActivityForResult(intent, mode)
        } catch (e: Exception) {
            pendingPickerResult = null
            pendingPickerMode = 0
            result.error("PICKER_UNAVAILABLE", e.message ?: "No document picker available.", null)
        }
    }

    @Deprecated("Required for Activity result compatibility with FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQUEST_OPEN_DOCUMENT && requestCode != REQUEST_CREATE_DOCUMENT) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pendingPickerResult
        val mode = pendingPickerMode
        pendingPickerResult = null
        pendingPickerMode = 0
        if (result == null) return

        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            result.success(null)
            return
        }

        val uri = data.data!!
        persistUriPermission(uri)

        if (mode == REQUEST_CREATE_DOCUMENT) {
            executor.execute {
                val name = queryDisplayName(uri) ?: pendingSuggestedName
                mainHandler.post {
                    result.success(mapOf("uri" to uri.toString(), "name" to name))
                }
            }
            return
        }

        executor.execute {
            try {
                val bytes = readBytes(uri)
                val name = queryDisplayName(uri) ?: uri.lastPathSegment ?: "note.md"
                mainHandler.post {
                    result.success(
                        mapOf(
                            "uri" to uri.toString(),
                            "name" to name,
                            "bytes" to bytes
                        )
                    )
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("READ_FAILED", e.message ?: "Failed to read selected file.", null)
                }
            }
        }
    }

    private fun persistUriPermission(uri: Uri) {
        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        try {
            contentResolver.takePersistableUriPermission(uri, flags)
        } catch (_: SecurityException) {
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
            } catch (_: SecurityException) {
                // Provider only supports session-scoped permissions.
            }
        }
    }

    private fun readBytes(uri: Uri): ByteArray {
        val stream = contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("Content provider returned no stream for $uri")
        return stream.use { it.readBytes() }
    }

    private fun writeBytes(uri: Uri, bytes: ByteArray) {
        val stream = try {
            contentResolver.openOutputStream(uri, "wt")
        } catch (_: Exception) {
            contentResolver.openOutputStream(uri, "w")
        } ?: throw IllegalStateException("Content provider denied write access for $uri")
        stream.use {
            it.write(bytes)
            it.flush()
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0) {
                    val value = cursor.getString(index)
                    if (!value.isNullOrBlank()) return File(value).name
                }
            }
        }
        return null
    }

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }
}
