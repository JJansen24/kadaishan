package cn.fanpian.fanpian

import com.bumptech.glide.Glide
import com.bumptech.glide.GlideBuilder
import com.bumptech.glide.load.engine.DiskCacheStrategy
import com.bumptech.glide.load.engine.cache.InternalCacheDiskCacheFactory
import com.bumptech.glide.request.RequestOptions
import io.flutter.app.FlutterApplication
import java.io.File
import java.util.concurrent.Executors

/**
 * 限制 Glide 对本机相册照片的冗余磁盘重复缓存：
 * - 手机相册原件本就在本地闪存，且 Flutter 层已维护按字节受限的 LRU 内存缓存；
 * - 默认 Glide 会将 2,000+ 张缩略图二次拷贝到私有 cacheDir（默认高达 250 MB）；
 * - 这里在插件首次初始化 Glide 前将默认策略设为不落盘、磁盘上限锁死为 8 MB，
 *   并在后台静默清理覆盖安装遗留的大体积旧缓存目录。
 */
class FanPianApplication : FlutterApplication() {
    @Suppress("VisibleForTests")
    override fun onCreate() {
        try {
            val builder = GlideBuilder()
                .setDiskCache(InternalCacheDiskCacheFactory(this, 8L * 1024 * 1024))
                .setDefaultRequestOptions(
                    RequestOptions().diskCacheStrategy(DiskCacheStrategy.NONE)
                )
            Glide.init(this, builder)
        } catch (_: Throwable) {
            // 若运行环境不允许自定义初始化，不影响应用正常启动
        }
        super.onCreate()
        Executors.newSingleThreadExecutor().execute {
            purgeLegacyDiskCache()
        }
    }

    private fun purgeLegacyDiskCache() {
        try {
            val glideDir = File(cacheDir, "image_manager_disk_cache")
            if (glideDir.exists() && dirSize(glideDir) > 8L * 1024 * 1024) {
                glideDir.deleteRecursively()
            }
            // 清理 photo_manager ScopedCache 可能遗留的 pm_* 临时副本
            cacheDir.listFiles()?.forEach { file ->
                if (file.name.startsWith("pm_")) {
                    file.deleteRecursively()
                }
            }
        } catch (_: Throwable) {
            // 后台清理异常静默忽略
        }
    }

    private fun dirSize(dir: File): Long {
        if (!dir.exists()) return 0L
        if (dir.isFile) return dir.length()
        var total = 0L
        dir.listFiles()?.forEach { total += dirSize(it) }
        return total
    }
}
