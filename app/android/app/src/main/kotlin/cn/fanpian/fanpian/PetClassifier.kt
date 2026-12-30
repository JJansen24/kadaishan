package cn.fanpian.fanpian

import android.content.Context
import android.graphics.Bitmap
import org.tensorflow.lite.Interpreter
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt

/** 只在用户主动检查照片时创建。复用一次推理返回场景和猫狗类别，图片与模型输出不写磁盘。 */
internal class PetClassifier(context: Context) : AutoCloseable {
    private val engine: Interpreter
    private val pixels = IntArray(224 * 224)
    private val input = ByteBuffer.allocateDirect(224 * 224 * 3).order(ByteOrder.nativeOrder())
    private val output = arrayOf(ByteArray(1000))
    private val colors: ByteArray

    init {
        val bytes = context.assets.open("efficientnet_lite0.tflite").use { it.readBytes() }
        val model = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        model.put(bytes).rewind()
        engine = Interpreter(model, Interpreter.Options().setNumThreads(1))
        // 模型元数据的 RGB 均值为 127，标准差为 128，再映射到输入量化范围。
        val q = engine.getInputTensor(0).quantizationParams()
        colors = ByteArray(256) { component ->
            ((component - 127) / (128f * q.scale) + q.zeroPoint)
                .roundToInt().coerceIn(0, 255).toByte()
        }
    }

    fun classify(image: Bitmap): String {
        val scaled = Bitmap.createScaledBitmap(image, 224, 224, true)
        scaled.getPixels(pixels, 0, 224, 0, 0, 224, 224)
        if (scaled !== image) scaled.recycle()
        input.rewind()
        for (pixel in pixels) {
            input.put(colors[pixel ushr 16 and 255])
            input.put(colors[pixel ushr 8 and 255])
            input.put(colors[pixel and 255])
        }
        input.rewind()
        engine.run(input, output)
        // 随模型提供的 labels_without_background.txt，索引从 0 开始。
        var pet = 0
        var best = -1
        var top = -1
        for ((index, raw) in output[0].withIndex()) {
            val prob = raw.toInt() and 255
            if (prob > best) {
                best = prob
                top = index
            }
            if (index in 151..268 || index in 281..285) pet += prob
        }
        return when {
            top in 151..268 && pet >= 128 -> "狗狗"
            top in 281..285 && pet >= 128 -> "猫咪"
            best < 65 -> ""
            top in 924..969 || top == 504 -> "美食"
            top in 970..980 -> "风景"
            top in 7..24 || top in 80..100 || top in 127..146 -> "鸟类"
            top in 984..989 -> "花草"
            else -> ""
        }
    }

    override fun close() = engine.close()
}
