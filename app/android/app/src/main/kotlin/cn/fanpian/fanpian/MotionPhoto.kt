package cn.fanpian.fanpian

import android.content.ContentUris
import android.content.Context
import android.media.MediaPlayer
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.util.LruCache
import java.io.DataInputStream
import java.io.FileInputStream

/** 只读访问相册文件，静止卡片只检查头部和偏移处的 MP4 标识，并缓存精确偏移免去播放时重扫。 */
internal class MotionPhoto(private val context: Context) {
    private val lengths = Regex("""(?:MicroVideoOffset|(?:Item:|GItem:)Length)\s*(?:=\s*["']|>)([0-9]{1,12})""")
    private val active = Regex("""(?:MicroVideo|MotionPhoto)\s*(?:=\s*["']|>)1""")

    // 缓存已探测到的内嵌视频字节范围：[fileSize, start, length]，避免长按播放时重扫 XMP/32MB 文件。
    private val rangeCache = LruCache<String, LongArray>(512)

    // 探测和播放都直接访问原件，播放器只读取内嵌片段的字节范围。
    fun read(id: String, player: MediaPlayer? = null): Boolean {
        val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id.toLong())
        val descriptor = context.contentResolver.openFileDescriptor(uri, "r") ?: return false
        ParcelFileDescriptor.AutoCloseInputStream(descriptor).use { input ->
            val size = input.channel.size()
            if (size < 64) return false

            val cached = rangeCache.get(id)
            if (cached != null && cached[0] == size) {
                player?.setDataSource(input.fd, cached[1], cached[2])
                return true
            }

            val header = ByteArray(minOf(size, 128L * 1024).toInt())
            DataInputStream(input).readFully(header)
            val xmp = String(header, Charsets.ISO_8859_1)
            if (!active.containsMatchIn(xmp) && !xmp.contains("MicroVideoOffset") &&
                !xmp.contains("MotionPhoto_Data") && !xmp.contains("Semantic=\"MotionPhoto\"")) return false
            for (match in lengths.findAll(xmp)) {
                val length = match.groupValues[1].toLong()
                if (length !in 32 until size || length > 128L * 1024 * 1024) continue
                val start = size - length
                if (!hasMovie(input, start)) continue
                val clipLen = size - start
                rangeCache.put(id, longArrayOf(size, start, clipLen))
                player?.setDataSource(input.fd, start, clipLen)
                return true
            }
            // 个别导出文件的 XMP 长度已失效，只在明确标记为动态照片时分块寻找视频头。
            val buffer = ByteArray(64 * 1024)
            var offset = maxOf(2L, size - 32L * 1024 * 1024)
            while (offset < size - 16) {
                input.channel.position(offset)
                val n = input.read(buffer)
                if (n < 16) break
                for (i in 4..n-4) {
                    if (buffer[i] == 102.toByte() && buffer[i+1] == 116.toByte() &&
                        buffer[i+2] == 121.toByte() && buffer[i+3] == 112.toByte()) {
                        val start = offset + i - 4
                        if (start > 16 && hasMovie(input, start)) {
                            val clipLen = size - start
                            rangeCache.put(id, longArrayOf(size, start, clipLen))
                            player?.setDataSource(input.fd, start, clipLen)
                            return true
                        }
                    }
                }
                offset += n - 8
            }
        }
        return false
    }

    private fun hasMovie(input: FileInputStream, start: Long): Boolean {
        input.channel.position(start)
        val data = DataInputStream(input)
        val boxLength = data.readInt()
        return boxLength in 16..4096 && start + boxLength < input.channel.size() &&
            data.readInt() == 0x66747970 // ftyp
    }
}
