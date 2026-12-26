package cn.fanpian.fanpian

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

/** 本机离线足迹索引：缓存分组标签及拍摄经纬度（仅存本机 noBackupFilesDir）。空标签代表已成功读取但没有定位。 */
class JourneyIndex(context: Context) : SQLiteOpenHelper(
    context, context.noBackupFilesDir.resolve("journey-v1.db").path, null, 2
) {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            "CREATE TABLE labels (" +
                "id TEXT PRIMARY KEY, " +
                "version TEXT NOT NULL, " +
                "area TEXT NOT NULL, " +
                "caption TEXT NOT NULL, " +
                "lat TEXT NOT NULL DEFAULT '', " +
                "lng TEXT NOT NULL DEFAULT '')"
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) {
            db.execSQL("ALTER TABLE labels ADD COLUMN lat TEXT NOT NULL DEFAULT ''")
            db.execSQL("ALTER TABLE labels ADD COLUMN lng TEXT NOT NULL DEFAULT ''")
        }
    }

    fun read(ids: List<String>): Map<String, List<String>> {
        if (ids.isEmpty()) return emptyMap()
        val result = mutableMapOf<String, List<String>>()
        readableDatabase.rawQuery(
            "SELECT id,version,area,caption,lat,lng FROM labels WHERE id IN (${ids.joinToString(",") { "?" }})",
            ids.toTypedArray()
        ).use { c ->
            while (c.moveToNext()) {
                result[c.getString(0)] = listOf(
                    c.getString(1),
                    c.getString(2),
                    c.getString(3),
                    c.getString(4).orEmpty(),
                    c.getString(5).orEmpty(),
                )
            }
        }
        return result
    }

    fun save(records: List<List<String>>) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            for (r in records) {
                db.replaceOrThrow("labels", null, ContentValues().apply {
                    put("id", r[0])
                    put("version", r[1])
                    put("area", r[2])
                    put("caption", r[3])
                    put("lat", r.getOrNull(4).orEmpty())
                    put("lng", r.getOrNull(5).orEmpty())
                })
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }
}
