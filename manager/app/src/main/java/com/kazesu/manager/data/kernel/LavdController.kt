package com.kazesu.manager.data.kernel

import android.app.Application
import android.os.Build
import com.kazesu.manager.data.model.LavdState
import com.topjohnwu.superuser.Shell
import java.io.File
import java.security.MessageDigest

/** Explicit, non-persistent LAVD sessions. The root supervisor outlives the UI. */
internal class LavdController(private val application: Application) {
    private val root = "/data/adb/kazetune-lavd"
    private val staging = File(application.filesDir, "lavd")

    private fun quote(value: String) = "'" + value.replace("'", "'\\''") + "'"

    private fun command(shell: Shell, text: String): List<String> {
        val result = shell.newJob().add(text).exec()
        check(result.isSuccess) {
            (result.err + result.out).joinToString("\n").take(1200)
                .ifBlank { "LAVD command failed" }
        }
        return result.out
    }

    private fun controller(): File {
        check(staging.isDirectory || staging.mkdirs()) { "Cannot prepare LAVD files" }
        return File(staging, "control.sh").also { file ->
            application.assets.open("lavd/control.sh").use { input ->
                file.outputStream().use { input.copyTo(it) }
            }
        }
    }

    private fun bundled(): Boolean = "arm64-v8a" in Build.SUPPORTED_ABIS && runCatching {
        application.assets.open("lavd/scx_lavd.sha256").use { it.read() != -1 }
    }.getOrDefault(false)

    fun read(shell: Shell): LavdState {
        val lines = command(shell, "/system/bin/sh ${quote(controller().path)} status")
        return LavdState(
            supported = "supported" in lines,
            bundled = bundled(),
            owned = "owned" in lines,
            active = "active" in lines,
            scheduler = lines.firstOrNull { it.startsWith("name=") }?.removePrefix("name=").orEmpty(),
        )
    }

    fun start(shell: Shell) {
        val current = read(shell)
        check(current.supported && current.bundled) { "This build has no compatible LAVD payload" }
        check(!current.active && !current.owned) { "A scheduler is already running" }
        val expected = application.assets.open("lavd/scx_lavd.sha256").bufferedReader()
            .use { it.readText().trim() }
        check(expected.matches(Regex("[0-9a-f]{64}"))) { "Invalid LAVD payload digest" }
        val binary = File(staging, "scx_lavd")
        application.assets.open("lavd/scx_lavd").use { input ->
            binary.outputStream().use { input.copyTo(it) }
        }
        val digest = MessageDigest.getInstance("SHA-256")
        binary.inputStream().use { input ->
            val buffer = ByteArray(65536)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        check(digest.digest().joinToString("") { "%02x".format(it) } == expected) {
            "LAVD payload verification failed"
        }
        val script = controller()
        command(shell, "/system/bin/sh ${quote(script.path)} start ${quote(binary.path)} ${quote(expected)}")
    }

    fun stop(shell: Shell) {
        // The installed supervisor and payload remain paired across APK updates.
        command(shell, "/system/bin/sh '$root/control.sh' stop")
    }
}
