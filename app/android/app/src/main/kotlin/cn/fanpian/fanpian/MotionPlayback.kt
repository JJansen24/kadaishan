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

/**
 * 全应用最多一个实况解码器。纹理归主线程，文件访问和播放器生命周期归工作线程。
 *
 * 支持静默预热（warm）与原地暂停复用（pause + seekTo(0)），长按触发时直接 start()
 * 跳过 MediaPlayer 冷启动与解码器初始化，做到毫秒级开动；闲置 15 秒或切页立即释放。
 */
internal class MotionPlayback(engine: FlutterEngine, private val photo: MotionPhoto) {
    private val textures: TextureRegistry = engine.renderer
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "cn.fanpian/live")
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("FanpianLive")
    private val worker by lazy { thread.start(); Handler(thread.looper) }
    private var current: Session? = null
    private val idleRelease = Runnable {
        val s = current
        if (s != null && !s.wantPlay) {
            s.release()
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "play" -> {
                    main.removeCallbacks(idleRelease)
                    val id = call.argument<String>("id")!!
                    val token = call.argument<Number>("token")!!.toLong()
                    val sound = call.argument<Boolean>("sound") ?: true
                    val existing = current
                    if (existing != null && existing.mediaId == id && !existing.released && !existing.failed) {
                        // 命中已预热或刚播完待命的同一实况，零冷启直接复播。
                        existing.activate(token, sound)
                        result.success(existing.texture.id())
                    } else {
                        existing?.release()
                        val session = Session(id, token, sound, autoPlay = true)
                        current = session
                        result.success(session.texture.id())
                        session.prepare()
                    }
                }
                "volume" -> {
                    val token = call.argument<Number>("token")!!.toLong()
                    current?.updateSound(token, call.argument<Boolean>("sound")!!)
                    result.success(null)
                }
                "freeze", "resume" -> {
                    val token = (call.arguments as Number).toLong()
                    current?.setPaging(token, call.method == "freeze")
                    result.success(null)
                }
                "stop", "discard" -> {
                    val token = (call.arguments as Number).toLong()
                    val s = current
                    if (s != null && s.token == token) {
                        if (call.method == "discard") {
                            // 已翻离的页面无需回到首帧，直接在工作线程释放。
                            s.release()
                        } else {
                            s.pauseAndStandby()
                            scheduleIdleRelease()
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** 必须在主线程调用：静默预热当前实况照片的解码器（不播放、不出声）。 */
    fun warm(id: String) {
        val existing = current
        if (existing != null && !existing.released) {
            if (existing.mediaId == id && !existing.failed) {
                if (!existing.wantPlay) scheduleIdleRelease()
                return
            }
            if (existing.wantPlay) return
            existing.release()
        }
        val session = Session(id, token = 0L, sound = false, autoPlay = false)
        current = session
        session.prepare()
        scheduleIdleRelease()
    }

    /** 必须在主线程调用：离开页面时立即释放非播放状态的预热解码器。 */
    fun cool(id: String?) {
        val existing = current ?: return
        if (existing.wantPlay) return
        if (id == null || existing.mediaId == id) {
            main.removeCallbacks(idleRelease)
            existing.release()
        }
    }

    private fun scheduleIdleRelease() {
        main.removeCallbacks(idleRelease)
        main.postDelayed(idleRelease, 15_000L)
    }

    fun close() {
        main.removeCallbacks(idleRelease)
        channel.setMethodCallHandler(null)
        current?.release()
        if (thread.isAlive) thread.quitSafely()
    }

    private inner class Session(
        val mediaId: String,
        @Volatile var token: Long,
        @Volatile var sound: Boolean,
        autoPlay: Boolean
    ) {
        val texture = textures.createSurfaceTexture()
        private val surface = Surface(texture.surfaceTexture())
        private var player: MediaPlayer? = null
        @Volatile var wantPlay: Boolean = autoPlay
        @Volatile var released: Boolean = false
        @Volatile var failed: Boolean = false
        private var prepared = false
        private var hasRenderedOnce = false
        private var frameSentForToken = -1L
        private var videoW = 0
        private var videoH = 0

        fun prepare() {
            worker.post {
                if (released) return@post
                try {
                    val p = MediaPlayer()
                    player = p
                    if (!photo.read(mediaId, p)) {
                        markFailed()
                        return@post
                    }
                    if (released) return@post
                    p.setSurface(surface)
                    p.setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                            .build()
                    )
                    applyVolume(p)
                    p.setOnVideoSizeChangedListener { _, w, h ->
                        if (w > 0 && h > 0) {
                            videoW = w
                            videoH = h
                        }
                    }
                    p.setOnErrorListener { _, _, _ ->
                        markFailed()
                        true
                    }
                    p.setOnCompletionListener {
                        if (released || !wantPlay) return@setOnCompletionListener
                        val activeToken = token
                        wantPlay = false
                        // 播完静默归零待命，再次点按/长按可零冷启重播。
                        try {
                            it.seekTo(0)
                        } catch (_: Exception) {
                        }
                        send("ended", activeToken)
                        main.post { scheduleIdleRelease() }
                    }
                    p.setOnInfoListener { _, info, _ ->
                        if (info == MediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START && !released) {
                            hasRenderedOnce = true
                            if (wantPlay) emitFrame(token)
                        }
                        false
                    }
                    p.setOnPreparedListener { mp ->
                        if (released) return@setOnPreparedListener
                        prepared = true
                        if (mp.videoWidth > 0 && mp.videoHeight > 0) {
                            videoW = mp.videoWidth
                            videoH = mp.videoHeight
                        }
                        if (wantPlay) {
                            startInternal(mp, token)
                        }
                    }
                    p.prepareAsync()
                } catch (_: Exception) {
                    markFailed()
                }
            }
        }

        fun activate(newToken: Long, enableSound: Boolean) {
            token = newToken
            sound = enableSound
            wantPlay = true
            worker.post {
                if (released) return@post
                val p = player ?: return@post
                applyVolume(p)
                if (prepared) {
                    startInternal(p, newToken)
                }
            }
        }

        // 同一会话直接调音量，切换静音时不重新 seek 或重建纹理。
        fun updateSound(activeToken: Long, enabled: Boolean) {
            if (released || token != activeToken || !wantPlay) return
            sound = enabled
            worker.post {
                if (released || token != activeToken || !wantPlay || !prepared) return@post
                player?.let { applyVolume(it) }
            }
        }

        // 翻页只暂停，不归零、不解绑 Surface。取消手势时从当前帧继续。
        fun setPaging(activeToken: Long, paging: Boolean) {
            worker.post {
                if (released || !wantPlay || token != activeToken || !prepared) return@post
                val p = player ?: return@post
                try {
                    if (paging) {
                        if (p.isPlaying) p.pause()
                    } else if (!p.isPlaying) {
                        p.start()
                    }
                } catch (_: Exception) {
                    markFailed()
                }
            }
        }

        fun pauseAndStandby() {
            wantPlay = false
            worker.post {
                if (released) return@post
                val p = player ?: return@post
                if (!prepared) return@post
                try {
                    if (p.isPlaying) p.pause()
                    if (p.currentPosition > 0) p.seekTo(0)
                } catch (_: Exception) {
                    markFailed()
                }
            }
        }

        private fun startInternal(p: MediaPlayer, activeToken: Long) {
            if (released || !wantPlay || token != activeToken) return
            try {
                applyVolume(p)
                if (hasRenderedOnce && p.currentPosition > 80) {
                    p.setOnSeekCompleteListener { mp ->
                        mp.setOnSeekCompleteListener(null)
                        if (released || !wantPlay || token != activeToken) return@setOnSeekCompleteListener
                        try {
                            mp.start()
                            emitFrame(activeToken)
                        } catch (_: Exception) {
                            markFailed()
                        }
                    }
                    p.seekTo(0)
                } else {
                    p.start()
                    if (hasRenderedOnce) {
                        // 二次重播时部分 Android ROM 不再重复发 MEDIA_INFO_VIDEO_RENDERING_START，
                        // 首帧纹理已就绪，直接通知 Dart 立刻上屏。
                        emitFrame(activeToken)
                    } else {
                        // 兜底：极个别 ROM 首次起播漏报 INFO 时，120ms 后确认已起播则补发首帧。
                        worker.postDelayed({
                            if (released || !wantPlay || token != activeToken || frameSentForToken == activeToken) return@postDelayed
                            try {
                                if (p.isPlaying) {
                                    hasRenderedOnce = true
                                    emitFrame(activeToken)
                                }
                            } catch (_: Exception) {
                            }
                        }, 120L)
                    }
                }
            } catch (_: Exception) {
                markFailed()
            }
        }

        private fun applyVolume(p: MediaPlayer) {
            val vol = if (sound) 1f else 0f
            try {
                p.setVolume(vol, vol)
            } catch (_: Exception) {
            }
        }

        private fun markFailed() {
            failed = true
            val shouldNotify = wantPlay
            val activeToken = token
            wantPlay = false
            if (shouldNotify && activeToken != 0L) {
                send("failed", activeToken)
            }
            main.post {
                if (current === this) release()
            }
        }

        private fun emitFrame(activeToken: Long) {
            if (released || !wantPlay || token != activeToken || frameSentForToken == activeToken) return
            frameSentForToken = activeToken
            val w = if (videoW > 0) videoW else (player?.videoWidth ?: 0)
            val h = if (videoH > 0) videoH else (player?.videoHeight ?: 0)
            val data = listOf(activeToken, w, h)
            main.post {
                if (current === this && !released && wantPlay && token == activeToken) {
                    channel.invokeMethod("frame", data)
                }
            }
        }

        private fun send(event: String, activeToken: Long) {
            val data = listOf(activeToken)
            main.post {
                if (current === this && !released && token == activeToken) {
                    channel.invokeMethod(event, data)
                }
            }
        }

        fun release() {
            if (released) return
            released = true
            wantPlay = false
            if (current === this) current = null
            worker.post {
                try {
                    player?.setOnSeekCompleteListener(null)
                    player?.release()
                } catch (_: Exception) {
                }
                player = null
                try {
                    surface.release()
                } catch (_: Exception) {
                }
                main.post { texture.release() }
            }
        }
    }
}
