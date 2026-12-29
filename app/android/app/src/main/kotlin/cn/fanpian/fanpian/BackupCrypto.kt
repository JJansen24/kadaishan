package cn.fanpian.fanpian

import java.io.DataInputStream
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** FP1: device-only 256-bit random recovery secret, never a user password. */
internal class BackupCrypto(private val secret: ByteArray) {
    private val random = SecureRandom()
    private fun mac(key: ByteArray, input: ByteArray) = Mac.getInstance("HmacSHA256").apply {
        init(SecretKeySpec(key, "HmacSHA256"))
    }.doFinal(input)
    private fun derive(name: String) = mac(secret, "FanPian/v1/$name".toByteArray())
    val token = hex(derive("access"))
    private val identity = derive("identity")
    private val key = SecretKeySpec(derive("content"), "AES")

    init { require(secret.size == 32) }

    fun id(metadata: ByteArray) = hex(mac(identity, metadata))

    fun seal(plain: ByteArray, label: String): ByteArray {
        val nonce = ByteArray(12).also(random::nextBytes)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(128, nonce))
        cipher.updateAAD(label.toByteArray())
        return nonce + cipher.doFinal(plain)
    }

    fun open(block: ByteArray, label: String): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, block, 0, 12))
        cipher.updateAAD(label.toByteArray())
        return cipher.doFinal(block, 12, block.size - 12)
    }

    // Bound memory for large videos. Each block authenticates its file, length
    // and ordinal. A partial restore stays unpublished until the full hash matches.
    fun transfer(source: InputStream, dest: OutputStream, upload: Boolean, id: String,
                 size: Long, expected: String, progress: (Long) -> Unit): String {
        val plain = MessageDigest.getInstance("SHA-256")
        val wire = MessageDigest.getInstance("SHA-256")
        val stream = DataInputStream(source)
        var sent = 0L
        while (sent < size) {
            val n = minOf(size - sent, BLOCK.toLong()).toInt()
            val input = ByteArray(if (upload) n else n + 28)
            stream.readFully(input)
            val label = "FP1/$id/$size/$sent"
            val output = if (upload) seal(input, label) else open(input, label)
            plain.update(if (upload) input else output)
            wire.update(if (upload) output else input)
            if (sent + n == size) check(stream.read() == -1 && hex(plain.digest()) == expected)
            dest.write(output)
            sent += n
            progress(sent)
        }
        return hex(wire.digest())
    }

    companion object {
        const val BLOCK = 1024 * 1024
        fun wireSize(bytes: Long) = bytes + ((bytes + BLOCK - 1) / BLOCK) * 28
        fun hex(data: ByteArray) = data.joinToString("") { "%02x".format(it) }
        fun digest(source: InputStream, checkActive: () -> Unit): String {
            val hash = MessageDigest.getInstance("SHA-256")
            val buffer = ByteArray(256 * 1024)
            while (true) {
                checkActive()
                val n = source.read(buffer)
                if (n < 0) break
                hash.update(buffer, 0, n)
            }
            return hex(hash.digest())
        }
    }
}
