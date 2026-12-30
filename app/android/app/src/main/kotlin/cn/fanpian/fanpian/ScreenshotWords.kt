package cn.fanpian.fanpian

import android.content.ContentUris
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.provider.MediaStore
import com.bumptech.glide.Glide
import com.bumptech.glide.Priority
import com.bumptech.glide.load.engine.DiskCacheStrategy
import com.bumptech.glide.signature.ObjectKey
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import java.util.concurrent.TimeUnit

/** 仅在用户开启后逐张识别。与照片分类在同一后台队列串行执行。 */
internal class ScreenshotWords(private val app: Context) {
    private val file = app.noBackupFilesDir.resolve("screenshot-words.db")
    private val index = object : SQLiteOpenHelper(app, file.path, null, 1) {
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL("CREATE TABLE words (id TEXT PRIMARY KEY, version TEXT NOT NULL, body TEXT NOT NULL)")
        }
        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
    }
    private var reader: TextRecognizer? = null
    private val spaces = Regex("\\s+")

    // 识别正文留在私有数据库。上层只把 ID 和版本同时命中的项目显示出来。
    fun versions(query: String): Map<String, String> {
        if (!file.exists()) return emptyMap()
        val hits = mutableMapOf<String, String>()
        val terms = query.trim().lowercase().split(spaces).filter { it.isNotEmpty() }.take(12)
        val filter = if (terms.isEmpty()) "" else " WHERE " + terms.joinToString(" AND ") { "instr(body, ?) > 0" }
        index.readableDatabase.rawQuery("SELECT id,version FROM words$filter", terms.toTypedArray()).use {
            while (it.moveToNext()) hits[it.getString(0)] = it.getString(1)
        }
        return hits
    }

    fun read(rows: Map<String, String>): List<String> {
        val done = mutableListOf<String>()
        val model = reader ?: TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build()).also { reader = it }
        for ((id, version) in rows) {
            if (!version.startsWith("s|") || version.endsWith('|')) continue
            val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id.toLongOrNull() ?: continue)
            val requests = Glide.with(app)
            val target = requests.asBitmap().load(uri).signature(ObjectKey(version))
                .diskCacheStrategy(DiskCacheStrategy.NONE).disallowHardwareConfig()
                .priority(Priority.LOW).skipMemoryCache(true).submit(1080, 1920)
            try {
                val image = InputImage.fromBitmap(target.get(6, TimeUnit.SECONDS), 0)
                val text = Tasks.await(model.process(image)).text
                val body = text.take(16000).lowercase().replace(spaces, "")
                val doc = if (listOf("居民身份证", "护照", "驾驶证", "行驶证").any(body::contains)) "证件" else ""
                index.writableDatabase.execSQL("INSERT OR REPLACE INTO words VALUES(?,?,?)",
                    arrayOf(id, version, body + doc))
                done.add(id)
            } catch (_: Exception) {
                // 无权限、损坏、识别失败均允许下次重试。
            } finally {
                requests.clear(target)
            }
        }
        return done
    }

    fun close() {
        reader?.close()
        reader = null
        index.close()
    }

    fun clear() {
        close()
        if (file.exists()) check(SQLiteDatabase.deleteDatabase(file))
    }
}
