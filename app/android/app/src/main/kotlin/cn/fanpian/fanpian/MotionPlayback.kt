package cn.fanpian.fanpian

import android.media.AudioAttributes
import android.media.MediaPlayer
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.Surface
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

/** 全应用最多一个实况解码器。纹理归主线程，文件访问和播放器生命周期归工作线程。 */
internal class MotionPlayback(engine: FlutterEngine, private val photo: MotionPhoto) {
    private val textures: TextureRegistry = engine.renderer
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "cn.fanpian/live")
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("FanpianLive")
    private val worker by lazy { thread.start(); Handler(thread.looper) }
    private var current: Session? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "play" -> {
                    current?.stop()
                    val id = call.argument<String>("id")!!
                    val session = Session(
                        call.argument<Number>("token")!!.toLong(),
                        call.argument<Boolean>("sound") ?: true
                    )
                    current = session
                    result.success(session.texture.id())
                    worker.post { session.play(id) }
                }
                "stop" -> {
                    if (current?.token == (call.arguments as Number).toLong()) current?.stop()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        current?.stop()
        if (thread.isAlive) thread.quitSafely()
    }

    private inner class Session(val token: Long, val sound: Boolean) {
        val texture = textures.createSurfaceTexture()
        private val surface = Surface(texture.surfaceTexture())
        private var player: MediaPlayer? = null
        @Volatile private var stopped = false

        fun play(id: String) {
            if (stopped) return
            try {
                val p = MediaPlayer()
                player = p
                if (!photo.read(id, p)) {
                    send("failed")
                    return
                }
                if (stopped) return
                p.setSurface(surface)
                p.setAudioAttributes(AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build())
                val volume = if (sound) 1f else 0f
                p.setVolume(volume, volume)
                p.setOnErrorListener { _, _, _ -> send("failed"); true }
                p.setOnCompletionListener { send("ended") }
                p.setOnInfoListener { _, info, _ ->
                    if (info == MediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START) send("frame")
                    false
                }
                p.setOnPreparedListener {
                    if (!stopped) {
                        try { it.start() } catch (_: IllegalStateException) { send("failed") }
                    }
                }
                p.prepareAsync()
            } catch (_: Exception) {
                send("failed")
            }
        }

        private fun send(event: String) {
            val data = if (event == "frame" && !stopped) {
                listOf(token, player?.videoWidth ?: 0, player?.videoHeight ?: 0)
            } else listOf(token)
            main.post {
                if (current === this) channel.invokeMethod(event, data)
            }
        }

        fun stop() {
            current = null
            stopped = true
            worker.post {
                player?.release()
                player = null
                surface.release()
                main.post { texture.release() }
            }
        }
    }
}
