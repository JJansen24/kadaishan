package cn.fanpian.fanpian

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.MediaStore
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import org.json.JSONObject
import java.io.IOException
import java.io.InterruptedIOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.GeneralSecurityException
import javax.net.ssl.HttpsURLConnection

/** One foreground task per engine. No scheduled work, persisted credential or delete API. */
internal class CloudBackup(private val context: Context, messenger: BinaryMessenger) {
    private val resolver = context.contentResolver
    private val main = Handler(Looper.getMainLooper())
    private val control = MethodChannel(messenger, "cn.fanpian/backup-control")
    private val channel = MethodChannel(messenger, "cn.fanpian/backup",
        StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue())
    @Volatile private var stopped = false
    @Volatile private var closed = false
    @Volatile private var connection: HttpURLConnection? = null
    private var wifi = true
    private var lastUpdate = 0L
    private var lastSeq = 0L
    private val catalog = linkedMapOf<String, JSONObject>()
    private val local = mutableListOf<JSONObject>()
    private var currentToken: String? = null
    private var used = 0L
    private var quota = 0L
    private val flags = Base64.NO_WRAP or Base64.NO_PADDING or Base64.URL_SAFE
    private class Problem(val reason: String) : IOException()

    init {
        control.setMethodCallHandler { call, result ->
            if (call.method == "cancel") cancel()
            result.success(null)
        }
        channel.setMethodCallHandler { call, result ->
            stopped = false
            try {
                if (call.method == "lock") {
                    clear()
                    result.success(null)
                } else {
                    if (Build.VERSION.SDK_INT < 29) throw Problem("version")
                    val code = call.argument<String>("code").orEmpty()
                    if (!code.matches(Regex("FP1-[A-Za-z0-9_-]{43}"))) throw Problem("code")
                    val keys = BackupCrypto(Base64.decode(code.substring(4), flags))
                    if (keys.token != currentToken) clear()
                    wifi = call.argument<Boolean>("wifi") == true
                    result.success(handle(call, keys))
                }
            } catch (e: Exception) {
                val error = when {
                    stopped || closed -> "cancelled"
                    e is Problem -> e.reason
                    e is SecurityException -> "permission"
                    e is GeneralSecurityException || e is IllegalStateException -> "integrity"
                    e is IOException -> "network"
                    else -> "failed"
                }
                result.error(error, null, null)
            }
        }
    }

    private fun clear() {
        currentToken = null
        lastSeq = 0L
        catalog.clear()
        local.clear()
    }

    fun close() {
        closed = true
        cancel()
        control.setMethodCallHandler(null)
        channel.setMethodCallHandler(null)
    }

    private fun cancel() {
        stopped = true
        connection?.let { Thread { it.disconnect() }.start() }
    }

    private fun active() {
        if (closed || stopped) throw InterruptedIOException()
    }

    private fun network() {
        active()
        if (!wifi) return
        val cm = context.getSystemService(ConnectivityManager::class.java)
        if (cm.getNetworkCapabilities(cm.activeNetwork)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) != true)
            throw Problem("wifi")
    }

    private fun request(path: String, keys: BackupCrypto, operation: (HttpsURLConnection) -> Unit) {
        network()
        val client = URL("https://jansenq.top/fanpian-api/v1/$path").openConnection() as HttpsURLConnection
        connection = client
        try {
            client.connectTimeout = 15000
            client.readTimeout = 75000
            client.instanceFollowRedirects = false
            client.useCaches = false
            client.setRequestProperty("Authorization", "Bearer ${keys.token}")
            client.setRequestProperty("Accept-Encoding", "identity")
            active()
            operation(client)
        } finally {
            connection = null
            client.disconnect()
        }
    }

    private fun checkStatus(client: HttpURLConnection, expected: Int) {
        when (client.responseCode) {
            expected -> return
            401,403 -> throw Problem("code")
            413,507 -> throw Problem("full")
            423,409 -> throw Problem("busy")
            else -> throw Problem("server")
        }
    }

    private fun load(keys: BackupCrypto): Map<String,Any> {
        clear()
        pull(keys, 0L)
        currentToken = keys.token
        return summary()
    }

    private fun pull(keys: BackupCrypto, startCursor: Long) {
        var cursor = startCursor
        while (true) {
            var count = 0
            request("list/$cursor", keys) { client ->
                checkStatus(client, 200)
                val response = JSONObject(client.inputStream.bufferedReader().use { it.readText() })
                quota = response.getLong("quota")
                used = response.getLong("used")
                val rows = response.getJSONArray("rows")
                count = rows.length()
                for (i in 0 until count) {
                    val row = rows.getJSONArray(i)
                    val seq = row.getLong(0)
                    check(seq > cursor)
                    cursor = seq
                    val id = row.getString(1)
                    val meta = keys.open(Base64.decode(row.getString(2), flags), "meta/$id")
                    check(keys.id(meta) == id)
                    val info = JSONObject(String(meta, Charsets.UTF_8))
                    check(BackupCrypto.wireSize(info.getLong("size")) == row.getLong(3))
                    catalog[id] = info.put("remoteId", id)
                }
            }
            if (count < 256) break
        }
        lastSeq = cursor
    }

    private fun openReadable(uri: android.net.Uri): java.io.InputStream {
        val hasLocation = context.checkSelfPermission(Manifest.permission.ACCESS_MEDIA_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (hasLocation) {
            try {
                resolver.openInputStream(MediaStore.setRequireOriginal(uri))?.let { return it }
            } catch (_: UnsupportedOperationException) {
                // 部分媒体或机型不支持 setRequireOriginal，回退普通读取流。
            } catch (_: SecurityException) {
                // 位置权限受限时回退普通读取流，不阻断用户主动备份。
            }
        }
        return resolver.openInputStream(uri) ?: throw java.io.FileNotFoundException()
    }

    private fun summary(): Map<String, Any> = mapOf(
        "used" to used, "quota" to quota,
        "albums" to catalog.values.groupBy { it.getString("album") }.map { (name, items) ->
            mapOf("name" to name, "count" to items.size, "bytes" to items.sumOf { it.getLong("size") })
        }
    )

    private fun handle(call: MethodCall, keys: BackupCrypto): Any {
        if (call.method == "connect") return load(keys)
        if (currentToken != keys.token) throw Problem("code")
        val albums = call.argument<List<String>>("albums").orEmpty().toSet()
        if (call.method == "plan") {
            local.clear()
            val fields = arrayOf("_id","media_type","_display_name","mime_type","_size",
                "datetaken","bucket_id","bucket_display_name","date_modified")
            resolver.query(MediaStore.Files.getContentUri("external"), fields,
                "media_type IN (1,3) AND _size > 0", null, "_id DESC")?.use { c ->
                while (c.moveToNext()) {
                    active()
                    if (c.getString(6) !in albums) continue
                    val video = c.getInt(1) == 3
                    local.add(JSONObject().put("local", c.getLong(0)).put("video", video)
                        .put("name",c.getString(2) ?: "media-${c.getLong(0)}")
                        .put("mime",c.getString(3) ?: if (video) "video/mp4" else "image/jpeg")
                        .put("size",c.getLong(4)).put("date",c.getLong(5))
                        .put("album", c.getString(7) ?: "未命名")
                        .put("bucket", c.getString(6)).put("modified",c.getLong(8)))
                }
            } ?: throw Problem("permission")
            return mapOf("count" to local.size,"bytes" to local.sumOf { it.getLong("size") },
                "location" to (context.checkSelfPermission(Manifest.permission.ACCESS_MEDIA_LOCATION) == PackageManager.PERMISSION_GRANTED))
        }
        val upload = call.method == "upload"
        check(upload || call.method == "restore")
        val batch = if (upload) local else catalog.values.filter { it.getString("album") in albums }
        if (batch.isEmpty()) throw Problem("empty")
        var skipped = 0
        var failed = 0
        var done = 0
        var bytes = 0L
        val total = batch.sumOf { it.getLong("size") }
        var reason = ""
        lastUpdate = 0L
        for (item in batch) {
            val size = item.getLong("size")
            fun update(offset: Long) {
                active()
                val now = SystemClock.elapsedRealtime()
                if (offset > 0L && now - lastUpdate < 160) return
                network()
                lastUpdate = now
                val progress = mapOf("index" to done + skipped + failed + 1, "total" to batch.size,
                    "bytes" to bytes + offset, "size" to total)
                main.post { if (!closed) control.invokeMethod("progress", progress) }
            }
            try {
                network()
                update(0)
                val changed = if (upload) upload(item, keys, ::update) else restore(item, keys, ::update)
                if (changed) done++ else skipped++
            } catch (e: Exception) {
                reason = when {
                    stopped || closed -> "cancelled"
                    e is Problem -> e.reason
                    e is SecurityException -> "permission"
                    e is GeneralSecurityException || e is IllegalStateException -> "integrity"
                    e is java.io.FileNotFoundException -> "file"
                    e is IOException -> "network"
                    else -> "failed"
                }
                if (reason != "file") break
                failed++
            }
            bytes += size
        }
        val remaining = batch.size - done - skipped
        local.clear()
        return summary() + mapOf("done" to done, "skipped" to skipped,
            "remaining" to remaining,
            "reason" to reason)
    }


    private fun upload(row: JSONObject, keys: BackupCrypto, progress: (Long) -> Unit): Boolean {
        val uri = ContentUris.withAppendedId(MediaStore.Files.getContentUri("external"), row.getLong("local"))
        resolver.query(uri,arrayOf("bucket_id","date_modified","_size"),null,null,null)?.use {
            if (!it.moveToFirst() || it.getString(0) != row.getString("bucket") ||
                it.getLong(1) != row.getLong("modified") || it.getLong(2) != row.getLong("size"))
                throw java.io.FileNotFoundException()
        } ?: throw java.io.FileNotFoundException()
        fun source() = openReadable(uri)
        val hash = source().use { BackupCrypto.digest(it, ::active) }
        val info = JSONObject()
        for (key in listOf("name","album","size","video","date","mime")) info.put(key, row.get(key))
        info.put("hash", hash)
        val meta = info.toString().toByteArray()
        val id = keys.id(meta)
        if (id in catalog) return false
        val size = info.getLong("size")
        val length = BackupCrypto.wireSize(size)
        if (length + used > quota) throw Problem("full")
        var existed = false
        request(id, keys) { client ->
            client.requestMethod = "PUT"
            client.doOutput = true
            client.setFixedLengthStreamingMode(length)
            client.setRequestProperty("Content-Type", "application/octet-stream")
            client.setRequestProperty("X-FP-Meta", Base64.encodeToString(keys.seal(meta, "meta/$id"), flags))
            val digest = source().use { input ->
                client.outputStream.buffered(128*1024).use { out ->
                    keys.transfer(input, out, true, id, size, hash, progress)
                }
            }
            if (client.responseCode == 409) {
                existed = true
                return@request
            }
            checkStatus(client, 201)
            val result = JSONObject(client.inputStream.bufferedReader().use { it.readText() })
            check(result.getString("sha") == digest)
        }
        if (existed) {
            pull(keys, lastSeq)
            if (id in catalog) return false
            throw Problem("busy")
        }
        catalog[id] = info.put("remoteId",id)
        used += length
        return true
    }

    private fun restore(info: JSONObject, keys: BackupCrypto, progress:(Long) -> Unit): Boolean {
        val id = info.getString("remoteId")
        val size = info.getLong("size")
        val hash = info.getString("hash")
        val video = info.getBoolean("video")
        val collection = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val folder = info.getString("album").replace('/', '_').replace('\\','_').trim('.').ifBlank { "相簿" }
        val path = "DCIM/翻篇恢复/$folder/"
        val name = info.getString("name").replace('/', '_').replace('\\', '_').ifBlank { "media-${id.take(12)}" }
        val previous = resolver.query(collection, arrayOf("_id"), "relative_path=? AND _size=?",
            arrayOf(path,size.toString()),null)?.use {
            while (it.moveToNext()) {
                val uri = ContentUris.withAppendedId(collection,it.getLong(0))
                val actual = try {
                    openReadable(uri).use { src -> BackupCrypto.digest(src, ::active) }
                } catch (_: java.io.FileNotFoundException) {
                    null
                }
                if (actual == hash) return@use true
            }
            false
        }
        if (previous == true) return false
        if (context.filesDir.usableSpace < size + 100_000_000) throw Problem("storage")
        val values = ContentValues().apply {
            put("_display_name", name)
            put("relative_path", path)
            put("mime_type", info.getString("mime"))
            if (info.getLong("date") > 0) put("datetaken",info.getLong("date"))
            put("is_pending",1)
        }
        val target = resolver.insert(collection, values) ?: throw Problem("storage")
        try {
            request(id,keys) { client ->
                checkStatus(client,200)
                check(client.contentLengthLong == BackupCrypto.wireSize(size))
                val digest = client.inputStream.use { src ->
                    val stream = resolver.openOutputStream(target) ?: throw Problem("storage")
                    stream.buffered(128*1024).use { out ->
                        keys.transfer(src,out,false,id,size,hash,progress)
                    }
                }
                check(client.getHeaderField("X-Content-SHA256") == digest)
            }
            active()
            check(resolver.update(target,ContentValues().apply { put("is_pending",0) },null,null) == 1)
        } catch (e: Exception) {
            resolver.delete(target,null,null)
            throw e
        }
        return true
    }
}
