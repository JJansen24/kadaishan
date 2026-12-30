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

private const val ENABLE_CLOUD = false

class MainActivity : FlutterActivity() {
    private val motionReader by lazy { MotionPhoto(applicationContext) }
    private val motionCache = android.util.LruCache<String, Boolean>(30000)
    private var playback: MotionPlayback? = null
    private var backup: CloudBackup? = null

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        backup?.close()
        backup = null
        playback?.close()
        playback = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MediaActions(this, messenger)
        TouchFeedback(this, messenger)
        // Experimental channel stays unregistered in public builds.
        if (ENABLE_CLOUD) backup = CloudBackup(applicationContext, messenger)
        val motion = motionReader
        playback = MotionPlayback(flutterEngine, motion)
        MethodChannel(messenger, "cn.fanpian/motion",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "probe" -> {
                    try {
                        result.success(motion.read(call.arguments as String))
                    } catch (_: Exception) {
                        result.success(null)
                    }
                }
                "warm" -> {
                    val id = call.arguments as? String
                    if (id != null) runOnUiThread { playback?.warm(id) }
                    result.success(null)
                }
                "cool" -> {
                    val id = call.arguments as? String
                    runOnUiThread { playback?.cool(id) }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        // 专项整理独立于首页、实况和足迹的读取队列。
        val copies = CopyVerifier(applicationContext)
        val words by lazy { ScreenshotWords(applicationContext) }
        val blur by lazy { BlurIndex(applicationContext) }
        MethodChannel(messenger, "cn.fanpian/blur", io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            try {
                val rows = call.argument<Map<String, String>>("rows").orEmpty()
                when (call.method) {
                    "insights", "inspect" -> result.success(blur.smart(
                        call.argument<String>("run")!!, rows, call.method == "insights"))
                    "finishSmart" -> {
                        blur.finishSmart()
                        result.success(null)
                    }
                    "textIndex" -> result.success(words.versions(call.argument<String>("query").orEmpty()))
                    "textRead" -> result.success(words.read(rows))
                    "textClose" -> { words.close(); result.success(null) }
                    "textClear" -> { words.clear(); result.success(null) }
                    "cached" -> result.success(blur.cached(rows))
                    "measure" -> result.success(blur.measure(call.argument<String>("run")!!, rows))
                    else -> result.notImplemented()
                }
            } catch (ex: Exception) {
                result.error("blur", ex.message, null)
            }
        }
        MethodChannel(messenger, "cn.fanpian/review").setMethodCallHandler { call, result ->
            if (call.method == "cancel") {
                val run = call.arguments as String
                copies.cancel(run)
                blur.cancel(run)
                result.success(null)
            } else result.notImplemented()
        }
        MethodChannel(messenger, "cn.fanpian/catalog", io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "page" -> result.success(mediaPage(call.argument<String>("before"), true,
                        call.argument<Number>("since")?.toLong()))
                    "catalogStamp" -> result.success(catalogStamp())
                    "catalogIds" -> result.success(catalogIds())
                    "arrivals" -> {
                        val since = call.argument<Number>("since")!!.toLong()
                        val folders = call.argument<List<String>>("albums").orEmpty().toSet()
                        val ids = mutableListOf<String>()
                        contentResolver.query(MediaStore.Files.getContentUri("external"), arrayOf("_id", "bucket_id"),
                            "media_type IN (1,3) AND _size > 0 AND date_added >= ? AND date_added <= ?",
                            arrayOf(since.toString(), (System.currentTimeMillis()/1000).toString()), null)?.use { c ->
                            while (c.moveToNext()) if (c.getString(1) !in folders) ids.add(c.getString(0))
                        } ?: error("MediaStore unavailable")
                        result.success(ids)
                    }
                    "digest" -> result.success(copies.read(call.argument<String>("run")!!,
                        call.argument<String>("id")!!, call.argument<Number>("bytes")!!.toLong()))
                    "protected" -> {
                        val albums = call.argument<List<String>>("albums").orEmpty().toSet()
                        val ids = mutableListOf<String>()
                        contentResolver.query(MediaStore.Files.getContentUri("external"), arrayOf("_id", "bucket_id"),
                            "media_type IN (1,3) AND _size > 0", null, null)?.use { c ->
                            while (c.moveToNext()) if (c.getString(1) in albums) ids.add(c.getString(0))
                        } ?: error("MediaStore unavailable")
                        result.success(ids)
                    }
                    else -> result.notImplemented()
                }
            } catch (ex: Exception) {
                result.error("catalog", ex.message, null)
            }
        }
        val index = JourneyIndex(applicationContext)
        // 给索引单独的串行工作队列，读取 EXIF 不会阻挡整理页取下一轮。
        MethodChannel(messenger, "cn.fanpian/index",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "places" -> {
                        // 仅回传匹配当前已授权媒体版本的地点名，不把坐标交给搜索。
                        val rows = call.argument<Map<String, String>>("rows").orEmpty()
                        val places = mutableMapOf<String, String>()
                        for ((id, saved) in index.read(rows.keys.toList())) {
                            if (saved[0] == "geo4:" + rows[id] && saved[1].isNotEmpty()) {
                                places[id] = saved[1] + " " + saved[2]
                            }
                        }
                        result.success(places)
                    }
                    "page" -> result.success(indexPage(index, call.argument<String>("before")))
                    "locations" -> result.success(locations(call))
                    "save" -> {
                        index.save(call.argument<List<List<String>>>("rows").orEmpty())
                        result.success(null)
                    }
                    "clear" -> {
                        index.writableDatabase.delete("labels", null, null)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (ex: Exception) {
                result.error("index", ex.message, null)
            }
        }
        MethodChannel(messenger,"cn.fanpian/types",io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            try {
                when(call.method) {
                    "summary" -> result.success(summary(call))
                    "motion", "suggestion" -> result.success(readRound(call))
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("filter",e.message,null) }
        }
        val channel = MethodChannel(
            messenger, "cn.fanpian/round",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        )
        channel.setMethodCallHandler { call, result ->
            if (call.method !in setOf("read", "albums", "browse", "storage", "sizes", "details", "onThisDay", "appStorage", "clearAppCache")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val start = SystemClock.elapsedRealtime()
                val items = when (call.method) {
                    "appStorage" -> {
                        result.success(appStorageBreakdown())
                        return@setMethodCallHandler
                    }
                    "clearAppCache" -> {
                        clearAppCaches()
                        result.success(appStorageBreakdown())
                        return@setMethodCallHandler
                    }
                    "onThisDay" -> readOnThisDay(call)
                    "details" -> {
                        result.success(mediaDetails(call))
                        return@setMethodCallHandler
                    }
                    "sizes" -> {
                        val sizes = mutableMapOf<String, Long>()
                        val uri = MediaStore.Files.getContentUri("external")
                        // 仅查询本次待删除项的实际大小，不解码照片，不遍历整个媒体库。
                        call.argument<List<String>>("ids").orEmpty().chunked(300).forEach { ids ->
                            val query = "_id IN (${ids.joinToString(",") { "?" }})"
                            contentResolver.query(uri, arrayOf("_id", "_size"), query, ids.toTypedArray(), null)?.use {
                                while (it.moveToNext()) sizes[it.getString(0)] = it.getLong(1)
                            }
                        }
                        result.success(sizes)
                        return@setMethodCallHandler
                    }
                    "storage" -> {
                        val disk = android.os.StatFs(android.os.Environment.getDataDirectory().absolutePath)
                        result.success(mapOf("total" to disk.totalBytes, "available" to disk.availableBytes))
                        return@setMethodCallHandler
                    }
                    "albums" -> readAlbums()
                    "browse" -> {
                        var count = 0
                        val rows = readRound(call) { count = it }
                        result.success(mapOf("total" to count, "items" to rows))
                        return@setMethodCallHandler
                    }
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

    private fun special(c: Cursor): String? {
        val name = c.getString(9).orEmpty().lowercase()
        val folder = c.getString(columns.size).orEmpty().lowercase()
        val tag = "$folder/$name"
        if (c.getInt(1) == 3) return if ("screenrec" in tag || "screen_rec" in tag ||
            "screen rec" in tag || "录屏" in tag || "屏幕录制" in tag) "recording" else null
        return when {
            name.endsWith(".gif") || c.getString(11).equals("image/gif", ignoreCase = true) -> "gif"
            "screenshot" in tag || "screen_shot" in tag || "截屏" in tag || "截图" in tag -> "screenshot"
            "selfie" in tag || "自拍" in tag || "_front" in name -> "selfie"
            else -> null
        }
    }

    private fun motionKey(c: Cursor) = "${c.getString(0)}:${c.getLong(7)}:${c.getLong(8)}"
    private fun live(c: Cursor): Boolean {
        val key = motionKey(c)
        motionCache.get(key)?.let { return it }
        val found = try { motionReader.read(c.getString(0)) } catch (_:Exception) { return false }
        motionCache.put(key,found)
        return found
    }

    // 展开菜单只读元数据，实况仅在主动选择时探测原件。
    private fun summary(call:MethodCall): Map<String,Any> {
        val counts = mutableMapOf<String,Int>()
        val covers = mutableMapOf<String,Any>()
        val excluded = call.argument<List<String>>("excluded").orEmpty().toHashSet()
        val screenshotBefore = call.argument<Number>("screenshotBefore")?.toLong() ?: 0L
        val recordingBefore = call.argument<Number>("recordingBefore")?.toLong() ?: 0L
        val album = call.argument<String>("album")
        val where = "media_type IN (1,3) AND _size > 0" + if(album==null) "" else " AND bucket_id = ?"
        contentResolver.query(MediaStore.Files.getContentUri("external"), columns + "bucket_display_name",
            where,album?.let { arrayOf(it) },"_id DESC")!!.use { c ->
            fun count(key:String) {
                counts[key] = (counts[key] ?: 0) + 1
                if (key !in covers) covers[key] = row(c)
            }
            var complete = true
            while(c.moveToNext()) {
                count("all")
                if(c.getInt(1)==3) count("video") else {
                    count("photo")
                    when (motionCache.get(motionKey(c))) {
                        true -> count("motion")
                        null -> complete = false
                        else -> Unit
                    }
                }
                val kind = special(c)
                kind?.let { count(it) }
                if (c.getString(0) in excluded) continue
                val taken = c.getLong(5).takeIf { it > 0 } ?: c.getLong(6) * 1000
                if (taken > 0 && kind == "screenshot" && taken < screenshotBefore) count("oldScreens")
                if (taken > 0 && kind == "recording" && taken < recordingBefore) count("oldRecordings")
                if (c.getInt(1) == 3 && c.getLong(8) > largeVideoBytes) count("largeVideos")
            }
            if (!complete) counts["motion"] = -1
        }
        return mapOf("counts" to counts,"covers" to covers)
    }

    private val largeVideoBytes = 200L * 1024 * 1024

    // 一次查询取回本轮所需的元数据。遇到已处理的项目只读 ID，不传回 Flutter。
    private fun readRound(call: MethodCall, onCount: ((Int) -> Unit)? = null): List<Map<String, Any?>> {
        val limit = (call.argument<Int>("limit") ?: 16).coerceIn(1, 300)
        val excluded = call.argument<List<String>>("excluded").orEmpty().toHashSet()
        val ids = call.argument<List<String>>("ids").orEmpty()
        val filter = call.argument<String>("filter")
        val suggestion = if (call.method == "suggestion") call.argument<String>("suggestion") else null
        val specialized = filter in setOf("recording","gif","screenshot","selfie") || suggestion == "softPhotos"
        val clauses = mutableListOf(
            when (call.argument<String>("filter")) {
                "photo", "screenshot", "selfie", "gif", "motion" -> "media_type = 1"
                "video", "recording" -> "media_type = 3"
                else -> "media_type IN (1,3)"
            },
            "_size > 0"
        )
        if (suggestion == "largeVideos") clauses.add("_size > $largeVideoBytes")
        if (suggestion == "oldScreens" || suggestion == "oldRecordings") {
            clauses.add("(datetaken > 0 OR date_added > 0)")
        }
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
        call.argument<Number>("until")?.toLong()?.let {
            clauses.add("(datetaken < ? AND datetaken > 0 OR ((datetaken IS NULL OR datetaken = 0) AND date_added < ?))")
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
            uri, if (specialized) columns + "bucket_display_name" else columns, clauses.joinToString(" AND "), args.toTypedArray(), orderBy
        ) ?: error("MediaStore unavailable")
        val cursor = try {
            query(order)
        } catch (ex: IllegalArgumentException) {
            // Some providers allow only plain column names in the order clause.
            if (!order.startsWith("COALESCE")) throw ex
            query("datetaken $direction, _id $direction")
        }
        cursor.use {
            // 浏览不排除已整理的项目。一次查询同时返回筛选后的总数和当前页。
            if (onCount != null) {
                onCount(it.count)
                val offset = call.argument<Int>("offset") ?: 0
                if (offset >= it.count) return rows
                if (offset > 0) it.moveToPosition(offset - 1)
                while (rows.size < limit && it.moveToNext()) rows.add(row(it))
                return rows
            }
            // 从随机位置开始顺序读取，最多绕回一次，避免随机排序整个媒体库。
            val random = sort == "random" && ids.isEmpty()
            val start = if (random && it.count > 0) kotlin.random.Random.nextInt(it.count) else 0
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
                if (suggestion == "softPhotos") {
                    if (special(it) in setOf("screenshot", "gif") || minOf(it.getInt(2),it.getInt(3)) < 480) continue
                } else if (specialized && special(it) != filter) continue
                if (filter == "motion" && !live(it)) continue
                rows.add(row(it))
            }
        }
        return rows
    }
    private val columns = arrayOf("_id", "media_type", "width", "height", "duration",
            "datetaken", "date_added", "date_modified", "_size", "_display_name", "orientation", "mime_type")

    private fun row(c: Cursor): Map<String, Any?> {
        val taken = c.getLong(5)
        return mapOf(
            "id" to c.getString(0), "video" to (c.getInt(1) == 3),
            "width" to c.getInt(2), "height" to c.getInt(3),
            "duration" to c.getLong(4),
            "created" to if (taken > 0) taken else c.getLong(6) * 1000,
            "modified" to c.getLong(7), "bytes" to c.getLong(8),
            "title" to c.getString(9), "orientation" to c.getInt(10), "mime" to c.getString(11)
        )
    }

    // 扫描媒体库中历年同月同日拍摄的照片和视频，只对命中行构造返回对象。
    private fun readOnThisDay(call: MethodCall): List<Map<String, Any?>> {
        val targetMonth = (call.argument<Int>("month") ?: return emptyList()).coerceIn(1, 12)
        val targetDay = (call.argument<Int>("day") ?: return emptyList()).coerceIn(1, 31)
        val cal = java.util.Calendar.getInstance()
        val uri = MediaStore.Files.getContentUri("external")
        val rows = mutableListOf<Map<String, Any?>>()
        contentResolver.query(
            uri,
            columns,
            "media_type IN (1,3) AND _size > 0",
            null,
            "_id DESC"
        )?.use { c ->
            while (c.moveToNext()) {
                val taken = c.getLong(5)
                val ts = if (taken > 0) taken else c.getLong(6) * 1000
                if (ts <= 0) continue
                cal.timeInMillis = ts
                if (cal.get(java.util.Calendar.MONTH) + 1 == targetMonth &&
                    cal.get(java.util.Calendar.DAY_OF_MONTH) == targetDay
                ) {
                    rows.add(row(c))
                }
            }
        }
        rows.sortByDescending { (it["created"] as Long?) ?: 0L }
        return rows
    }

    // 按系统媒体库的 bucket_id 聚合，名称相同的不同文件夹保留各自的 ID。
    private fun readAlbums(): List<Map<String, Any?>> {
        val counts = linkedMapOf<String, Int>()
        val covers = mutableMapOf<String, Map<String, Any?>>()
        val dates = mutableMapOf<String, Long>()
        val cursor = contentResolver.query(MediaStore.Files.getContentUri("external"),
            columns + arrayOf("bucket_id", "bucket_display_name") +
                (if (Build.VERSION.SDK_INT >= 29) arrayOf("relative_path", "volume_name") else emptyArray<String>()),
            "media_type IN (1,3) AND _size > 0 AND bucket_id IS NOT NULL", null, "_id DESC")
            ?: error("MediaStore unavailable")
        cursor.use {
            while (it.moveToNext()) {
                val bucket = it.getString(columns.size) ?: continue
                counts[bucket] = (counts[bucket] ?: 0) + 1
                val date = it.getLong(5).takeIf { taken -> taken > 0 } ?: it.getLong(6) * 1000
                if (date <= (dates[bucket] ?: -1L)) continue
                dates[bucket] = date
                covers[bucket] = mapOf("id" to bucket, "name" to (it.getString(columns.size + 1) ?: "未命名"),
                    "path" to if (Build.VERSION.SDK_INT >= 29 && it.getString(columns.size + 3) == "external_primary")
                        it.getString(columns.size + 2) else null,
                    "cover" to row(it))
            }
        }
        return counts.map { (id, count) -> covers.getValue(id) + ("count" to count) }
    }

    // generation 仅在同一卷、同一个媒体库版本内有效。部分授权和多卷均使用原分页。
    private fun catalogStamp(): Map<String, Any>? {
        if (Build.VERSION.SDK_INT < 30) return null
        val read = if (Build.VERSION.SDK_INT >= 33)
            listOf("android.permission.READ_MEDIA_IMAGES", "android.permission.READ_MEDIA_VIDEO")
        else listOf("android.permission.READ_EXTERNAL_STORAGE")
        if (read.any { checkSelfPermission(it) != android.content.pm.PackageManager.PERMISSION_GRANTED }) return null
        val volume = MediaStore.VOLUME_EXTERNAL_PRIMARY
        if (MediaStore.getExternalVolumeNames(this) != setOf(volume)) return null
        return mapOf("version" to MediaStore.getVersion(this, volume),
            "generation" to MediaStore.getGeneration(this, volume))
    }

    // 变更流不包含删除记录，只读取一列 ID 核对当前仍然可见的项目。
    private fun catalogIds(): LongArray {
        val cursor = contentResolver.query(MediaStore.Files.getContentUri("external"), arrayOf("_id"),
            "media_type IN (1,3) AND _size > 0", null, "_id DESC") ?: error("MediaStore unavailable")
        return cursor.use { c -> LongArray(c.count) { check(c.moveToNext()); c.getLong(0) } }
    }

    // 以 ID 为游标，不使用越来越大的 OFFSET，也不反复对全库拍摄时间排序。
    private fun mediaPage(before: String?, catalog: Boolean, since: Long? = null): List<Map<String, Any?>> {
        val fields = if (catalog) columns + arrayOf("bucket_display_name", "bucket_id") else columns
        val selection = "media_type IN (1,3) AND _size > 0" +
            (if (before == null) "" else " AND _id < ?") +
            (if (since == null) "" else " AND generation_modified > ?")
        val args = listOfNotNull(before, since?.toString()).takeIf { it.isNotEmpty() }?.toTypedArray()
        val uri = MediaStore.Files.getContentUri("external")
        fun legacy() = contentResolver.query(uri, fields, selection, args, "_id DESC")
        val cursor = if (Build.VERSION.SDK_INT >= 30) try {
            contentResolver.query(uri, fields, android.os.Bundle().apply {
                putString(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION, selection)
                putStringArray(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
                putString(android.content.ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "_id DESC")
                putInt(android.content.ContentResolver.QUERY_ARG_LIMIT, 480)
            }, null)
        } catch (_: IllegalArgumentException) {
            legacy()
        } else legacy()
        if (cursor == null) error("MediaStore unavailable")
        val rows = mutableListOf<Map<String, Any?>>()
        cursor.use {
            while (rows.size < 480 && it.moveToNext()) {
                val item = row(it)
                rows.add(if (!catalog) item else item + mapOf(
                    "kind" to special(it), "album" to it.getString(columns.size + 1),
                    "folder" to it.getString(columns.size), "added" to it.getLong(6)
                ))
            }
        }
        return rows
    }

    private fun indexPage(index: JourneyIndex, before: String?): Map<String, Any?> {
        val rows = mediaPage(before, false)
        val saved = index.read(rows.map { it.getValue("id") as String })
        val items = mutableListOf<Map<String, Any?>>()
        var reused = 0
        for (r in rows) {
            val previous = saved[r["id"]]
            val version = "${r["modified"]}:${r["bytes"]}:${r["created"]}:${r["video"]}"
            // 升级城市匹配算法时（geo4），无 GPS 记录继续免重扫复用；
            // 旧 geo3 且已有坐标的有定位记录直接透传 lat/lng 供 Dart 侧零 IO 毫秒重算新地名。
            val placeVersion = "geo4:$version"
            val noGps = previous != null && previous[1].isEmpty() &&
                (previous[0] == version || previous[0] == "city2:$version" ||
                    previous[0] == "geo3:$version" || previous[0] == placeVersion)
            if (previous == null || (!noGps && previous[0] != placeVersion)) {
                val extra = mutableMapOf<String, Any?>("version" to placeVersion)
                val cachedLat = previous?.getOrNull(3)?.toDoubleOrNull()
                val cachedLng = previous?.getOrNull(4)?.toDoubleOrNull()
                if (previous != null && previous[0] == "geo3:$version" &&
                    cachedLat != null && cachedLng != null) {
                    extra["lat"] = cachedLat
                    extra["lng"] = cachedLng
                }
                items.add(r + extra)
            } else {
                reused++
                if (previous[1].isNotEmpty()) {
                    val lat = previous.getOrNull(3)?.toDoubleOrNull()
                    val lng = previous.getOrNull(4)?.toDoubleOrNull()
                    val extra = mutableMapOf<String, Any?>(
                        "area" to previous[1],
                        "caption" to previous[2],
                    )
                    if (lat != null && lng != null) {
                        extra["lat"] = lat
                        extra["lng"] = lng
                    }
                    items.add(r + extra)
                }
            }
        }
        return mapOf("items" to items, "before" to rows.lastOrNull()?.get("id"), "reused" to reused)
    }

    // 单张预览元信息：读取文件名、大小、MIME、位置坐标与相机型号。
    private fun mediaDetails(call: MethodCall): Map<String, Any?> {
        val id = call.argument<String>("id") ?: return emptyMap()
        val video = call.argument<Boolean>("video") == true
        val out = mutableMapOf<String, Any?>()
        val filesUri = MediaStore.Files.getContentUri("external")
        contentResolver.query(
            filesUri,
            arrayOf("_display_name", "_size", "mime_type", "bucket_display_name"),
            "_id = ?",
            arrayOf(id),
            null
        )?.use { c ->
            if (c.moveToFirst()) {
                out["title"] = c.getString(0)
                out["bytes"] = c.getLong(1)
                out["mime"] = c.getString(2)
                out["folder"] = c.getString(3)
            }
        }
        val numId = id.toLongOrNull() ?: return out
        val base = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val uri = ContentUris.withAppendedId(base, numId)
        val original = if (Build.VERSION.SDK_INT >= 29) MediaStore.setRequireOriginal(uri) else uri
        try {
            val descriptor = try {
                contentResolver.openFileDescriptor(original, "r")
            } catch (e: Exception) {
                // 未授权位置时仍从脱敏文件读取拍摄参数、时长和尺寸。
                if (original == uri) throw e
                contentResolver.openFileDescriptor(uri, "r")
            }
            descriptor?.use { fd ->
                if (video) {
                    val media = MediaMetadataRetriever()
                    try {
                        media.setDataSource(fd.fileDescriptor)
                        fun number(key: Int) = media.extractMetadata(key)?.toIntOrNull()
                        number(MediaMetadataRetriever.METADATA_KEY_DURATION)?.takeIf { it > 0 }?.let {
                            out["duration"] = it
                        }
                        val w = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                        val h = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                        if (w != null && h != null && w > 0 && h > 0) {
                            val rotated = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) in listOf(90, 270)
                            out["width"] = if (rotated) h else w
                            out["height"] = if (rotated) w else h
                        }
                        val raw = media.extractMetadata(MediaMetadataRetriever.METADATA_KEY_LOCATION)
                        val values = raw?.let { isoLocation.find(it)?.groupValues }
                        if (values != null) {
                            out["lat"] = values[1].toDouble()
                            out["lng"] = values[2].toDouble()
                        }
                    } finally {
                        media.release()
                    }
                } else {
                    val exif = ExifInterface(fd.fileDescriptor)
                    val latLong = FloatArray(2)
                    if (exif.getLatLong(latLong)) {
                        out["lat"] = latLong[0].toDouble()
                        out["lng"] = latLong[1].toDouble()
                    }
                    val make = exif.getAttribute(ExifInterface.TAG_MAKE)?.trim().orEmpty()
                    val model = exif.getAttribute(ExifInterface.TAG_MODEL)?.trim().orEmpty()
                    val camera = when {
                        model.isEmpty() -> make
                        make.isEmpty() || model.lowercase().startsWith(make.lowercase()) -> model
                        else -> "$make $model"
                    }
                    if (camera.isNotEmpty()) out["camera"] = camera
                    for (tag in listOf("FNumber", "ExposureTime", "FocalLength", "ISOSpeedRatings")) {
                        exif.getAttributeDouble(tag, 0.0).takeIf { it.isFinite() && it > 0 }?.let { out[tag] = it }
                    }
                }
            }
        } catch (_: Exception) {
            // 权限不足或文件无 EXIF 时保留基础媒体库字段。
        }
        return out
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
                    var point = emptyList<Double>()
                    if (video) {
                        val media = MediaMetadataRetriever()
                        try {
                            media.setDataSource(fd.fileDescriptor)
                            val raw = media.extractMetadata(MediaMetadataRetriever.METADATA_KEY_LOCATION)
                            val values = raw?.let { isoLocation.find(it)?.groupValues }
                            if (values != null) point = listOf(values[1].toDouble(), values[2].toDouble())
                        } finally {
                            media.release()
                        }
                    } else {
                        val exif = ExifInterface(fd.fileDescriptor)
                        val latLong = FloatArray(2)
                        if (exif.getLatLong(latLong)) point = latLong.map { it.toDouble() }
                    }
                    found[id] = point
                }
            } catch (_: Exception) {
                // 某个文件可能损坏、被移除，或当前权限无法读取原始元数据。
            }
        }
        return found
    }

    private fun dirBytes(file: java.io.File?): Long {
        if (file == null || !file.exists()) return 0L
        if (file.isFile) return file.length()
        var sum = 0L
        file.listFiles()?.forEach { sum += dirBytes(it) }
        return sum
    }

    // 统计应用私有目录各项体积：可清理缓存（含地图瓦片、图片缓存与临时副本）vs 业务索引数据。
    private fun appStorageBreakdown(): Map<String, Any> {
        val cacheRoot = applicationContext.cacheDir
        val mapCache = dirBytes(java.io.File(cacheRoot, "fm_cache"))
        val totalCache = dirBytes(cacheRoot)
        val imageCache = (totalCache - mapCache).coerceAtLeast(0L)
        val dataRoot = applicationContext.filesDir?.parentFile
        val indexBytes = dirBytes(applicationContext.filesDir) +
            dirBytes(applicationContext.noBackupFilesDir) +
            dirBytes(if (dataRoot != null) java.io.File(dataRoot, "databases") else null) +
            dirBytes(if (dataRoot != null) java.io.File(dataRoot, "shared_prefs") else null)
        val versionName = try {
            packageManager.getPackageInfo(packageName, 0).versionName ?: ""
        } catch (_: Throwable) {
            ""
        }
        return mapOf(
            "cacheBytes" to totalCache,
            "mapCacheBytes" to mapCache,
            "imageCacheBytes" to imageCache,
            "indexBytes" to indexBytes,
            "totalBytes" to (totalCache + indexBytes),
            "versionName" to versionName,
        )
    }

    // 清理可重建缓存（Glide 缩略图缓存、地图瓦片缓存、photo_manager 临时副本），绝不影响本机索引与用户配置。
    private fun clearAppCaches() {
        try {
            com.bumptech.glide.Glide.get(applicationContext).clearDiskCache()
        } catch (_: Throwable) {
        }
        applicationContext.cacheDir?.listFiles()?.forEach { child ->
            try {
                child.deleteRecursively()
            } catch (_: Throwable) {
            }
        }
    }
}
