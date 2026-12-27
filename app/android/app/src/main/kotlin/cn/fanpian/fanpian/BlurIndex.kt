package cn.fanpian.fanpian

import android.content.ContentUris
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.graphics.Bitmap
import android.provider.MediaStore
import com.bumptech.glide.Glide
import com.bumptech.glide.Priority
import com.bumptech.glide.request.FutureTarget
import com.bumptech.glide.signature.ObjectKey
import java.util.concurrent.TimeUnit

/** 仅在独立的串行队列中使用。数据库只保留媒体 ID、版本和分析结果，不保存图片。 */
class BlurIndex(private val context: Context) : SQLiteOpenHelper(
    context, context.noBackupFilesDir.resolve("blur-v1.db").path, null, 2
) {
    @Volatile private var cancelled: String? = null
    fun cancel(run: String) { cancelled = run }

    override fun onCreate(db: SQLiteDatabase) {
        createSmart(db)
        db.execSQL("CREATE TABLE scores (id TEXT PRIMARY KEY, version TEXT NOT NULL, score REAL NOT NULL)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) createSmart(db)
    }

    // 先批量查询历史记录。相册内容有变化时，过期分数按未命中处理。
    fun cached(rows: Map<String, String>): Map<String, Double> {
        if (rows.isEmpty()) return emptyMap()
        val result = mutableMapOf<String, Double>()
        try {
            val params = rows.keys.toTypedArray()
            readableDatabase.rawQuery(
                "SELECT id,version,score FROM scores WHERE id IN (" +
                    params.joinToString(",") { "?" } + ")", params
            ).use { c ->
                while (c.moveToNext()) {
                    val id = c.getString(0)
                    if (rows[id] == c.getString(1)) result[id] = c.getDouble(2)
                }
            }
        } catch (_: Exception) { /* 索引不可用时仍允许检查照片。 */ }
        return result
    }

    private fun save(rows: Map<String, String>, scores: Map<String, Double>) {
        if (scores.isEmpty()) return
        try {
            val db = writableDatabase
            db.beginTransaction()
            try {
                db.compileStatement("INSERT OR REPLACE INTO scores VALUES (?,?,?)").use { insert ->
                    for ((id, score) in scores) {
                        val version = rows[id]?.takeIf { it.isNotEmpty() } ?: continue
                        insert.bindString(1, id)
                        insert.bindString(2, version)
                        insert.bindDouble(3, score)
                        insert.executeInsert()
                    }
                }
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        } catch (_: Exception) { /* 写入失败时下次重新分析。 */ }
    }

    fun measure(run: String, rows: Map<String, String>): Map<String, Double> {
        val requests = Glide.with(context)
        val results = mutableMapOf<String, Double>()
        // 最多两张同时解码，低优先级让出前台浏览所需资源。
        for (pair in rows.entries.chunked(2)) {
            if (cancelled == run) break
            val pending = mutableListOf<Pair<String, FutureTarget<Bitmap>>>()
            try {
                for ((id, version) in pair) {
                    val uri = ContentUris.withAppendedId(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id.toLongOrNull() ?: continue
                    )
                    val target = requests.asBitmap().load(uri)
                        .signature(ObjectKey(version.ifEmpty { run }))
                        .disallowHardwareConfig().priority(Priority.LOW)
                        .skipMemoryCache(true).submit(320, 320)
                    pending.add(id to target)
                }
                for ((id, target) in pending) {
                    if (cancelled == run) break
                    try {
                        val bmp = target.get(5, TimeUnit.SECONDS)
                        if (minOf(bmp.width, bmp.height) < 48) continue
                        results[id] = score(bmp)
                    } catch (_: Exception) { /* 读取失败不缓存，允许下次重试。 */ }
                }
            } finally {
                for ((_, target) in pending) requests.clear(target)
            }
        }
        save(rows, results)
        return results
    }

    private val analyzer by lazy { SmartAnalyzer(context) }

    private fun createSmart(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE IF NOT EXISTS insights (id TEXT PRIMARY KEY, version TEXT NOT NULL, result TEXT NOT NULL)")
    }

    fun finishSmart() = analyzer.finish()

    fun smart(run: String, rows: Map<String, String>, cachedOnly: Boolean): Map<String, String> {
        if (rows.isEmpty()) return emptyMap()
        val result = mutableMapOf<String, String>()
        if (cachedOnly) {
            val params = rows.keys.toTypedArray()
            readableDatabase.rawQuery(
                "SELECT id,version,result FROM insights WHERE id IN (" +
                    params.joinToString(",") { "?" } + ")", params
            ).use { c ->
                while (c.moveToNext()) {
                    val id = c.getString(0)
                    if (rows[id] == c.getString(1)) result[id] = c.getString(2)
                }
            }
            return result
        }
        for ((id, version) in rows) {
            if (cancelled == run) break
            try {
                val value = analyzer.inspect(id.toLong(), version, this) { cancelled == run }
                if (value != null) result[id] = value
            } catch (_: Exception) { /* 无法访问或解码时不保存失败项。 */ }
        }
        val db = writableDatabase
        db.beginTransaction()
        try {
            for ((id,value) in result) {
                val version = rows.getValue(id)
                if (version.endsWith('|') || value.endsWith("|unknown")) continue
                // 相似页只请求画质，不用未做分类的结果覆盖完整分析。
                if (!version.startsWith("q|")) {
                    db.execSQL("INSERT OR REPLACE INTO insights VALUES(?,?,?)", arrayOf(id,version,value))
                }
                if (value.startsWith("photo|")) {
                    db.execSQL("INSERT OR REPLACE INTO scores VALUES(?,?,?)",
                        arrayOf<Any>(id, version.substringAfter('|'), value.split('|')[1].toDouble()))
                }
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        return result
    }

    internal fun exposure(): String {
        var dark = 0
        var white = 0
        var sum = 0.0
        for (v in luma) {
            sum += v
            if (v <= 17) dark++
            if (v >= 245) white++
        }
        val mean = sum / luma.size
        return when {
            mean < 9 && dark > luma.size * .97 -> "black"
            mean < 35 && dark > luma.size * .65 -> "under"
            mean > 224 && white > luma.size * .7 -> "over"
            else -> "ok"
        }
    }

    private val luma = FloatArray(192 * 192)
    private var pixels = IntArray(320 * 320)

    // 与 photo_detail.dart 一样，按区域平均缩到 192 × 192，再计算拉普拉斯能量。
    internal fun score(bmp: Bitmap): Double {
        val w = bmp.width
        val h = bmp.height
        val n = 192
        if (pixels.size < w * h) pixels = IntArray(w * h)
        bmp.getPixels(pixels, 0, w, 0, 0, w, h)
        var sum = 0.0
        var squares = 0.0
        for (y in 0 until n) {
            val top = y * h / n
            val bottom = maxOf(top + 1, (y + 1) * h / n)
            for (x in 0 until n) {
                val left = x * w / n
                val right = maxOf(left + 1, (x + 1) * w / n)
                var red = 0
                var green = 0
                var blue = 0
                for (j in top until bottom) for (i in left until right) {
                    val pixel = pixels[j * w + i]
                    red += (pixel ushr 16) and 255
                    green += (pixel ushr 8) and 255
                    blue += pixel and 255
                }
                val count = (right - left) * (bottom - top)
                val value = .299 * (red / count) + .587 * (green / count) + .114 * (blue / count)
                sum += value
                squares += value * value
                luma[y * n + x] = value.toFloat()
            }
        }
        val mean = sum / luma.size
        if (squares / luma.size - mean * mean < 144) return -1.0
        var energy = 0.0
        for (y in 1 until n - 1) for (x in 1 until n - 1) {
            val i = y * n + x
            val edge = 4 * luma[i] - luma[i - 1] - luma[i + 1] - luma[i - n] - luma[i + n]
            energy += edge * edge
        }
        return energy / ((n - 2) * (n - 2))
    }
}
