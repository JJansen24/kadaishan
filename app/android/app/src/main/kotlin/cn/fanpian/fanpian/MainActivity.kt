package cn.fanpian.fanpian

import android.provider.MediaStore
import android.content.ContentUris
import android.database.Cursor
import android.media.MediaMetadataRetriever
import android.os.Build
import android.media.ExifInterface
import android.os.SystemClock
import android.util.Log
import android.content.pm.ApplicationInfo
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val channel = MethodChannel(
            messenger, "cn.fanpian/round",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        )
        channel.setMethodCallHandler { call, result ->
            if (call.method !in setOf("read", "albums", "locations")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val start = SystemClock.elapsedRealtime()
                if (call.method == "locations") {
                    result.success(locations(call))
                    return@setMethodCallHandler
                }
                val items = when (call.method) {
                    "albums" -> readAlbums()
                    else -> readRound(call)
                }
                if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
                    Log.d("FanPian", "${call.method} ${items.size} items, ${SystemClock.elapsedRealtime() - start} ms")
                }
                result.success(items)
            } catch (ex: Exception) {
                result.error("media_query", ex.message, null)
            }
        }
    }

    // 一次查询取回本轮所需的元数据。遇到已处理的项目只读 ID，不传回 Flutter。
    private fun readRound(call: MethodCall): List<Map<String, Any?>> {
        val limit = (call.argument<Int>("limit") ?: 16).coerceIn(1, 300)
        val excluded = call.argument<List<String>>("excluded").orEmpty().toHashSet()
        val ids = call.argument<List<String>>("ids").orEmpty()
        val clauses = mutableListOf(
            when (call.argument<String>("filter")) {
                "photo" -> "media_type = 1"
                "video" -> "media_type = 3"
                else -> "media_type IN (1,3)"
            },
            "_size > 0"
        )
        val args = mutableListOf<String>()
        call.argument<String>("album")?.let {
            clauses.add("bucket_id = ?")
            args.add(it)
        }
        if (ids.isNotEmpty()) {
            require(ids.size <= 300)
            clauses.add("_id IN (${ids.joinToString(",") { "?" }})")
            args.addAll(ids)
        }
        call.argument<Number>("since")?.toLong()?.let {
            clauses.add("(datetaken >= ? OR ((datetaken IS NULL OR datetaken = 0) AND date_added >= ?))")
            args.add(it.toString())
            args.add((it / 1000).toString())
        }
        val sort = call.argument<String>("sort")
        val direction = if (sort == "oldest") "ASC" else "DESC"
        val order = when {
            ids.isNotEmpty() || sort == "random" -> "_id DESC"
            sort == "largest" -> "_size DESC, _id DESC"
            else -> "COALESCE(NULLIF(datetaken, 0), date_added * 1000) $direction, _id $direction"
        }
        val rows = ArrayList<Map<String, Any?>>(limit)
        val uri = MediaStore.Files.getContentUri("external")
        fun query(orderBy: String) = contentResolver.query(
            uri, columns, clauses.joinToString(" AND "), args.toTypedArray(), orderBy
        ) ?: error("MediaStore unavailable")
        val cursor = try {
            query(order)
        } catch (ex: IllegalArgumentException) {
            // Some providers allow only plain column names in the order clause.
            if (!order.startsWith("COALESCE")) throw ex
            query("datetaken $direction, _id $direction")
        }
        cursor.use {
            // 从随机位置开始顺序读取，最多绕回一次，避免随机排序整个媒体库。
            val random = sort == "random" && ids.isEmpty()
            val start = if (random && it.count > 0) kotlin.random.Random.nextInt(it.count) else 0
            val offset = call.argument<Int>("offset") ?: 0
            if (offset > 0 && !it.moveToPosition(offset - 1)) return rows
            if (start > 0) it.moveToPosition(start - 1)
            var wrapped = false
            while (rows.size < limit) {
                if (!it.moveToNext()) {
                    if (start == 0 || wrapped || !it.moveToFirst()) break
                    wrapped = true
                }
                if (wrapped && it.position >= start) break
                val id = it.getString(0)
                if (excluded.contains(id)) continue
                rows.add(row(it))
            }
        }
        return rows
    }
    private val columns = arrayOf("_id", "media_type", "width", "height", "duration",
            "datetaken", "date_added", "date_modified", "_size", "_display_name", "orientation")

    private fun row(c: Cursor): Map<String, Any?> {
        val taken = c.getLong(5)
        return mapOf(
            "id" to c.getString(0), "video" to (c.getInt(1) == 3),
            "width" to c.getInt(2), "height" to c.getInt(3),
            "duration" to c.getLong(4),
            "created" to if (taken > 0) taken else c.getLong(6) * 1000,
            "modified" to c.getLong(7), "bytes" to c.getLong(8),
            "title" to c.getString(9), "orientation" to c.getInt(10)
        )
    }

    // 按系统媒体库的 bucket_id 聚合，名称相同的不同文件夹保留各自的 ID。
    private fun readAlbums(): List<Map<String, Any?>> {
        val counts = linkedMapOf<String, Int>()
        val covers = mutableMapOf<String, Map<String, Any?>>()
        val dates = mutableMapOf<String, Long>()
        val cursor = contentResolver.query(MediaStore.Files.getContentUri("external"),
            columns + arrayOf("bucket_id", "bucket_display_name"),
            "media_type IN (1,3) AND _size > 0 AND bucket_id IS NOT NULL", null, "_id DESC")
            ?: error("MediaStore unavailable")
        cursor.use {
            while (it.moveToNext()) {
                val bucket = it.getString(11) ?: continue
                counts[bucket] = (counts[bucket] ?: 0) + 1
                val date = it.getLong(5).takeIf { taken -> taken > 0 } ?: it.getLong(6) * 1000
                if (date <= (dates[bucket] ?: -1L)) continue
                dates[bucket] = date
                covers[bucket] = mapOf("id" to bucket, "name" to (it.getString(12) ?: "未命名"),
                    "cover" to row(it))
            }
        }
        return counts.map { (id, count) -> covers.getValue(id) + ("count" to count) }
    }

    private val isoLocation = Regex("([+-][0-9.]+)([+-][0-9.]+)")

    // 分小批读取原始 EXIF 和视频容器中的坐标。及时关闭每个文件，避免扫描时耗尽描述符。
    private fun locations(call: MethodCall): Map<String, List<Double>> {
        val requests = call.argument<Map<String, Boolean>>("ids").orEmpty()
        require(requests.size <= 32)
        val found = mutableMapOf<String, List<Double>>()
        for ((id, video) in requests) {
            val base = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            val uri = ContentUris.withAppendedId(base, id.toLongOrNull() ?: continue)
            val original = if (Build.VERSION.SDK_INT >= 29) MediaStore.setRequireOriginal(uri) else uri
            try {
                contentResolver.openFileDescriptor(original, "r")?.use { fd ->
                    if (video) {
                        val media = MediaMetadataRetriever()
                        try {
                            media.setDataSource(fd.fileDescriptor)
                            val raw = media.extractMetadata(MediaMetadataRetriever.METADATA_KEY_LOCATION)
                            val values = raw?.let { isoLocation.find(it)?.groupValues }
                            if (values != null) found[id] = listOf(values[1].toDouble(), values[2].toDouble())
                        } finally {
                            media.release()
                        }
                    } else {
                        val exif = ExifInterface(fd.fileDescriptor)
                        val latLong = FloatArray(2)
                        if (exif.getLatLong(latLong)) found[id] = latLong.map { it.toDouble() }
                    }
                }
            } catch (_: Exception) {
                // 某个文件可能损坏、被移除，或当前权限无法读取原始元数据。
            }
        }
        return found
    }
}
