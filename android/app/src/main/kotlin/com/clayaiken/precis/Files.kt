package com.clayaiken.precis

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import java.io.File

/**
 * A file that came with an email, handed on: to another app to open it, or
 * into the phone's Downloads. Android does not let one app open another
 * app's file by its place on disk; the file itself is handed over, by a
 * content address that only the app it is handed to may read.
 */
object Files {
    private fun authority(c: Context) = "${c.packageName}.files"

    /** The file's kind, from the email; else from the end of its name. */
    private fun typeOf(name: String, mime: String): String {
        if (mime.isNotBlank() && mime != "application/octet-stream") return mime
        val ext = name.substringAfterLast('.', "").lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
    }

    /** A content address for a kept file, shown to the other app under the file's own name. */
    private fun addressOf(c: Context, path: String, name: String): Uri {
        var file = File(path)
        // Only the app's own files can be handed over; anything else goes through a copy.
        if (!file.canonicalPath.startsWith(c.filesDir.canonicalPath + File.separator)) {
            val dir = File(c.cacheDir, "open").apply { mkdirs() }
            val copy = File(dir, file.name)
            file.copyTo(copy, overwrite = true)
            file = copy
        }
        return FileProvider.getUriForFile(c, authority(c), file, name.ifBlank { file.name })
    }

    /** Opens the file in whatever app the phone uses for its kind. "opened", or "none" when no app can. */
    fun open(a: Activity, path: String, name: String, mime: String): String {
        val view = Intent(Intent.ACTION_VIEW)
            .setDataAndType(addressOf(a, path, name), typeOf(name, mime))
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return try {
            a.startActivity(view)
            "opened"
        } catch (e: ActivityNotFoundException) {
            "none"
        }
    }

    /** Copies the file into the phone's Downloads. The name it was saved under, or null. */
    fun saveToDownloads(c: Context, path: String, name: String, mime: String): String? {
        if (Build.VERSION.SDK_INT < 29) return null
        val resolver = c.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, typeOf(name, mime))
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val item = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: return null
        try {
            resolver.openOutputStream(item)!!.use { out -> File(path).inputStream().use { it.copyTo(out) } }
            resolver.update(item, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
        } catch (e: Exception) {
            resolver.delete(item, null, null)
            return null
        }
        // Android adds " (1)" and so on when Downloads already has that name.
        resolver.query(item, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) return it.getString(0)
        }
        return name
    }
}
