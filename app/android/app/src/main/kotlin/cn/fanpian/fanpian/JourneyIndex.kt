package cn.fanpian.fanpian

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

/** 只存分组标签，不存精确坐标。空标签代表已成功读取但没有定位。 */
class JourneyIndex(context: Context) : SQLiteOpenHelper(
    context, context.noBackupFilesDir.resolve("journey-v1.db").path, null, 1
) {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE labels (id TEXT PRIMARY KEY, version TEXT NOT NULL, area TEXT NOT NULL, caption TEXT NOT NULL)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        db.execSQL("DROP TABLE labels")
        onCreate(db)
    }

    fun read(ids: List<String>): Map<String, List<String>> {
        if (ids.isEmpty()) return emptyMap()
        val result = mutableMapOf<String, List<String>>()
        readableDatabase.rawQuery(
            "SELECT id,version,area,caption FROM labels WHERE id IN (${ids.joinToString(",") { "?" }})",
            ids.toTypedArray()
        ).use { c ->
            while (c.moveToNext()) result[c.getString(0)] = listOf(c.getString(1),c.getString(2),c.getString(3))
        }
        return result
    }

    fun save(records: List<List<String>>) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            for (r in records) {
                db.replaceOrThrow("labels",null,ContentValues().apply {
                    put("id", r[0])
                    put("version", r[1])
                    put("area", r[2])
                    put("caption", r[3])
                })
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }
}
