package cn.fanpian.fanpian

import android.app.Activity
import android.content.ClipData
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.os.Build
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** 通过系统分享面板授权单个 URI。归档只写本次新建的副本。 */
internal class MediaActions(private val activity: Activity, messenger: BinaryMessenger) {
    private val resolver = activity.contentResolver
    private val files = MediaStore.Files.getContentUri("external")

    init {
        MethodChannel(messenger, "cn.fanpian/actions").setMethodCallHandler { call, result ->
            if (call.method == "map") {
                try {
                    val lat = requireNotNull(call.argument<Double>("lat"))
                    val lng = requireNotNull(call.argument<Double>("lng"))
                    require(lat in -90.0..90.0 && lng in -180.0..180.0)
                    val point = android.net.Uri.parse("geo:$lat,$lng?q=$lat,$lng")
                    activity.startActivity(Intent(Intent.ACTION_VIEW, point))
                    result.success(null)
                } catch (e: Exception) {
                    result.error("map", e.message, null)
                }
                return@setMethodCallHandler
            }
            if (call.method != "share") return@setMethodCallHandler result.notImplemented()
            try {
                val video = call.argument<Boolean>("video") == true
                val uri = ContentUris.withAppendedId(if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                    else MediaStore.Images.Media.EXTERNAL_CONTENT_URI, call.argument<String>("id")!!.toLong())
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = if (video) "video/*" else "image/*"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    clipData = ClipData.newRawUri("media", uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                activity.startActivity(Intent.createChooser(send, "分享至"))
                result.success(null)
            } catch (e: Exception) {
                result.error("share",e.message,null)
            }
        }
        MethodChannel(messenger, "cn.fanpian/archive", io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            if (call.method == "supportsCreation") {
                result.success(Build.VERSION.SDK_INT >= 29)
                return@setMethodCallHandler
            }
            if (call.method != "copy") return@setMethodCallHandler result.notImplemented()
            try {
                result.success(copy(call.argument<String>("id")!!,call.argument<String>("album")!!))
            } catch (e: Exception) {
                result.error("copy",e.message,null)
            }
        }
    }

    private fun copy(id: String, album: String): Boolean {
        check(Build.VERSION.SDK_INT >= 29)
        val destination = if (album.startsWith("new:")) {
            val name = album.removePrefix("new:")
            require(name.isNotBlank() && name.length <= 48 && name == name.trim() &&
                !name.startsWith('.') && !name.endsWith('.') &&
                name.none { it.code < 32 || it in "/\\:*?\"<>|" })
            "Pictures/$name/" to MediaStore.VOLUME_EXTERNAL_PRIMARY
        } else resolver.query(files, arrayOf("relative_path","volume_name"),
            "bucket_id = ? AND media_type IN (1,3)", arrayOf(album), null)?.use {
            check(it.moveToFirst())
            it.getString(0) to it.getString(1)
        } ?: error("album unavailable")
        val source = ContentUris.withAppendedId(files, id.toLong())
        val values = ContentValues()
        val collection = resolver.query(source, arrayOf("media_type","_display_name","mime_type","bucket_id","datetaken"),
            null, null, null)?.use {
            check(it.moveToFirst())
            if (it.getString(3) == album) return false
            values.put("_display_name", it.getString(1))
            values.put("mime_type", it.getString(2))
            if (it.getLong(4) > 0) values.put("datetaken", it.getLong(4))
            values.put("relative_path",destination.first)
            values.put("is_pending",1)
            when (it.getInt(0)) {
                1 -> MediaStore.Images.Media.getContentUri(destination.second)
                3 -> MediaStore.Video.Media.getContentUri(destination.second)
                else -> error("invalid media")
            }
        } ?: error("source unavailable")
        val target = resolver.insert(collection, values) ?: error("unsupported folder")
        try {
            val fd = resolver.openFileDescriptor(source,"r")!!
            val expected = fd.statSize
                android.os.ParcelFileDescriptor.AutoCloseInputStream(fd).use { input ->
                    resolver.openOutputStream(target)!!.use { output ->
                        val written = input.copyTo(output,128 * 1024)
                        check(written > 0 && (expected < 0 || expected == written))
                    }
                }
            check(resolver.update(target, ContentValues().apply { put("is_pending",0) },null,null) == 1)
            return true
        } catch (e: Exception) {
            resolver.delete(target,null,null)
            throw e
        }
    }
}
