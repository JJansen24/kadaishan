package cn.fanpian.fanpian

import android.content.ContentUris
import android.content.Context
import android.provider.MediaStore
import java.security.MessageDigest

/** 只有同类型、同长度的候选才读取内容。读取失败、文件变化或中断不产生匹配。 */
class CopyVerifier(private val context: Context) {
    @Volatile private var cancelled: String? = null
    private val buffer = ByteArray(128 * 1024)

    fun cancel(run: String) { cancelled = run }

    // 由独立的串行后台队列调用，逐块处理视频，不把原件传入 Dart。
    fun read(run: String, id: String, expected: Long): String? {
        if (cancelled == run || expected <= 0) return null
        return try {
            val uri = ContentUris.withAppendedId(MediaStore.Files.getContentUri("external"), id.toLong())
            val digest = MessageDigest.getInstance("SHA-256")
            context.contentResolver.openInputStream(uri)?.use { stream ->
                var total = 0L
                while (cancelled != run) {
                    val count = stream.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                    total += count
                    if (total > expected) return null
                }
                if (total != expected || cancelled == run) return null
                android.util.Base64.encodeToString(digest.digest(), android.util.Base64.NO_WRAP)
            }
        } catch (_: Exception) { null }
    }
}
