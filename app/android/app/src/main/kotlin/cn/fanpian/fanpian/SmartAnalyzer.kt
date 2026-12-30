package cn.fanpian.fanpian

import android.content.ContentUris
import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import android.provider.MediaStore
import com.bumptech.glide.Glide
import com.bumptech.glide.Priority
import com.bumptech.glide.load.engine.DiskCacheStrategy
import com.bumptech.glide.signature.ObjectKey
import com.google.zxing.BinaryBitmap
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.detector.Detector
import java.util.concurrent.TimeUnit

/** 使用相同的串行队列处理。缓存中不保存照片、截图文字、二维码内容或视频帧。 */
internal class SmartAnalyzer(private val context: Context) {
    private var pets: PetClassifier? = null
    private var petUnavailable = false

    fun finish() {
        pets?.close()
        pets = null
        petUnavailable = false
    }

    fun inspect(id: Long, version: String, index: BlurIndex, stopped: () -> Boolean): String? {
        val type = version.substringBefore('|')
        if (type == "v") return video(id, stopped)
        val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
        val requests = Glide.with(context)
        val size = if (type == "s") 640 else 320
        val target = requests.asBitmap().load(uri).signature(ObjectKey(version))
            .diskCacheStrategy(DiskCacheStrategy.NONE)
            .disallowHardwareConfig().priority(Priority.LOW).skipMemoryCache(true).submit(size, size)
        try {
            val bmp = target.get(5, TimeUnit.SECONDS)
            if (stopped() || minOf(bmp.width, bmp.height) < 48) return null
            if (type == "s") return screen(bmp)
            val edge = index.score(bmp)
            val exposure = index.exposure()
            val scene = if (type == "p" && exposure != "black" && !petUnavailable) {
                try {
                    val model = pets ?: PetClassifier(context).also { pets = it }
                    model.classify(bmp)
                } catch (_: Exception) {
                    petUnavailable = true
                    ""
                } catch (_: LinkageError) {
                    petUnavailable = true
                    ""
                }
            } else ""
            val tag = when {
                scene == "猫咪" || scene == "狗狗" -> "pet"
                petUnavailable && type == "p" -> "unknown"
                else -> "other"
            }
            return "photo|$edge|$exposure|$scene|$tag"
        } finally {
            requests.clear(target)
        }
    }

    private fun screen(bmp: Bitmap): String {
        val w = bmp.width
        val h = bmp.height
        val rgb = IntArray(w * h)
        bmp.getPixels(rgb, 0, w, 0, 0, w, h)
        // 只定位二维码的三个定位点，不解码、打开或记录内容。
        try {
            Detector(BinaryBitmap(HybridBinarizer(RGBLuminanceSource(w, h, rgb))).blackMatrix).detect()
            return "qr"
        } catch (_: com.google.zxing.ReaderException) { }
        if (h < w) return "screen"
        var runs = 0
        var height = 0
        var banner = 0
        for (y in h / 10 until h * 9 / 10) {
            var bubble = 0
            var accent = 0
            for (x in 0 until w) {
                val p = rgb[y * w + x]
                val r = p ushr 16 and 255
                val g = p ushr 8 and 255
                val b = p and 255
                if (x in w / 3..w * 86 / 100 && g > 155 && g - r > 52 && g - b > 58 && r > 60) bubble++
                if (x in w * 28 / 100..w * 72 / 100 && (g > 150 && r < 64 && g - b > 40 ||
                        b > 195 && r < 60 && b - g > 50)) accent++
            }
            if (bubble > w / 10) height++ else {
                if (height in h / 90..h / 5) runs++
                height = 0
            }
            if (y < h / 3 && accent in w / 16..w / 4) banner++
        }
        // 这些只作为待核对的版式提示，不判断凭证有效性。
        return when {
            runs >= 2 -> "chat"
            banner in h / 32..h / 8 -> "receipt"
            else -> "screen"
        }
    }

    private fun video(id: Long, stopped: () -> Boolean): String? {
        val uri = ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id)
        val reader = MediaMetadataRetriever()
        try {
            reader.setDataSource(context, uri)
            val duration = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()?.takeIf { it > 0 } ?: return null
            val frames = mutableListOf<String>()
            var dark = 0
            for (fraction in listOf(15, 50, 85)) {
                if (stopped()) return null
                val us = duration * fraction * 10
                val frame = if (Build.VERSION.SDK_INT >= 27) {
                    reader.getScaledFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST, 96, 96)
                } else {
                    reader.getFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                } ?: return null
                val tiny = Bitmap.createScaledBitmap(frame, 9, 8, true)
                if (tiny !== frame) frame.recycle()
                val rgb = IntArray(72)
                tiny.getPixels(rgb, 0, 9, 0, 0, 9, 8)
                tiny.recycle()
                var hash = 0L
                var sum = 0
                var bright = 0
                var prev = 0
                for ((i,p) in rgb.withIndex()) {
                    val y = ((p ushr 16 and 255) * 77 + (p ushr 8 and 255) * 150 + (p and 255) * 29) shr 8
                    if (i % 9 != 0) hash = (hash shl 1) or (if (prev > y) 1L else 0L)
                    prev = y
                    sum += y
                    if (y > 35) bright++
                }
                if (sum < 72 * 12 && bright < 3) dark++
                frames.add(hash.toString())
            }
            return if (dark == 3) "darkVideo" else "video|" + frames.joinToString("|")
        } finally {
            reader.release()
        }
    }
}
