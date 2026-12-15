package com.assimilis.hes

import android.content.Context
import android.os.Build
import android.system.Os
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.attribute.BasicFileAttributes
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.zip.GZIPInputStream

/**
 * HES's own Linux: an Ubuntu arm64 root filesystem in the app's private storage, run with proot (no root, no Termux).
 *
 * proot, its loader and their two small libraries ship inside the APK as lib*.so (android/app/src/main/jniLibs), so
 * Android extracts them to nativeLibraryDir, the one place an app may still execute files from (Android 10+ blocks
 * exec from app data). proot then runs every Linux program through its loader, so the Ubuntu files themselves never
 * need exec rights from Android.
 *
 * Layout under filesDir/linux: rootfs/ (Ubuntu), tmp/ (proot's own scratch), ready (marker once unpacked).
 */
object BuiltinLinux {
    private const val MAX_OUT = 16 * 1024 * 1024

    @Volatile private var stage = "idle" // idle | downloading | verifying | unpacking | ready | error
    @Volatile private var progress = 0.0
    @Volatile private var error = ""
    @Volatile private var installing = false

    private fun base(ctx: Context) = File(ctx.filesDir, "linux")
    fun rootfs(ctx: Context) = File(base(ctx), "rootfs")
    private fun marker(ctx: Context) = File(base(ctx), "ready")
    private fun libDir(ctx: Context) = File(ctx.applicationInfo.nativeLibraryDir)
    private fun proot(ctx: Context) = File(libDir(ctx), "libproot.so")
    private fun loader(ctx: Context) = File(libDir(ctx), "libproot-loader.so")

    fun supported(ctx: Context): Boolean =
        Build.SUPPORTED_64_BIT_ABIS.contains("arm64-v8a") && proot(ctx).exists() && loader(ctx).exists()

    fun ready(ctx: Context) = marker(ctx).exists() && File(rootfs(ctx), "bin").exists()

    fun status(ctx: Context): Map<String, Any?> = mapOf(
        "supported" to supported(ctx),
        "ready" to ready(ctx),
        "installing" to installing,
        "stage" to (if (!installing && ready(ctx)) "ready" else stage),
        "progress" to progress,
        "error" to error,
        "rootfs" to rootfs(ctx).absolutePath,
        "abi" to (Build.SUPPORTED_ABIS.firstOrNull() ?: ""),
    )

    /** Downloads [url], checks [sha256], unpacks it as the root filesystem. Runs in the background; poll [status]. */
    fun install(ctx: Context, url: String, sha256: String): Boolean {
        synchronized(this) {
            if (installing) return false
            installing = true
        }
        stage = "downloading"; progress = 0.0; error = ""
        Thread {
            val tmp = File(ctx.cacheDir, "hes-rootfs.tar.gz")
            try {
                if (!supported(ctx)) throw IOException("This phone is not arm64, or this HES build has no built-in Linux.")
                download(url, tmp)
                stage = "verifying"; progress = 0.0
                val got = sha256Of(tmp)
                if (!got.equals(sha256, ignoreCase = true)) throw IOException("The download is damaged (checksum mismatch). Try again.")
                stage = "unpacking"; progress = 0.0
                val staging = File(base(ctx), "rootfs.new")
                deleteTree(staging)
                staging.mkdirs()
                untarGz(tmp, staging)
                prepare(staging)
                deleteTree(rootfs(ctx))
                if (!staging.renameTo(rootfs(ctx))) throw IOException("Could not move the new Linux into place.")
                File(base(ctx), "tmp").mkdirs()
                marker(ctx).writeText(sha256)
                stage = "ready"; progress = 1.0
            } catch (e: Throwable) {
                stage = "error"; error = e.message ?: e.toString()
            } finally {
                tmp.delete()
                installing = false
            }
        }.apply { name = "hes-linux-install"; isDaemon = true }.start()
        return true
    }

    /** Removes the whole Linux (every installed CLI and its logins). */
    fun reset(ctx: Context) {
        if (installing) throw IOException("Still installing")
        marker(ctx).delete()
        deleteTree(rootfs(ctx))
        deleteTree(File(base(ctx), "rootfs.new"))
        deleteTree(File(base(ctx), "tmp"))
        stage = "idle"; progress = 0.0; error = ""
    }

    private fun download(url: String, to: File) {
        var u = URL(url)
        var conn: HttpURLConnection
        var hops = 0
        while (true) {
            conn = u.openConnection() as HttpURLConnection
            conn.connectTimeout = 20000
            conn.readTimeout = 60000
            conn.instanceFollowRedirects = false
            conn.setRequestProperty("User-Agent", "HES/1 (Android)")
            val code = conn.responseCode
            if (code in 300..399 && hops < 5) {
                val next = conn.getHeaderField("Location") ?: throw IOException("Redirect without a location")
                u = URL(u, next)
                if (u.protocol != "https") throw IOException("Refused a non-https download")
                hops++
                conn.disconnect()
                continue
            }
            if (code != 200) throw IOException("Download failed: HTTP $code")
            break
        }
        val total = conn.contentLengthLong.toDouble()
        conn.inputStream.use { inp ->
            FileOutputStream(to).use { out ->
                val buf = ByteArray(64 * 1024)
                var done = 0L
                while (true) {
                    val n = inp.read(buf)
                    if (n < 0) break
                    out.write(buf, 0, n)
                    done += n
                    if (total > 0) progress = done / total
                }
            }
        }
        conn.disconnect()
    }

    private fun sha256Of(f: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        f.inputStream().use { i ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = i.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    // ── tar.gz (ustar / GNU long names / pax paths), symlinks and hard links kept ──

    private fun untarGz(file: File, into: File) {
        val total = file.length().toDouble()
        val counted = CountingStream(BufferedInputStream(file.inputStream(), 256 * 1024))
        GZIPInputStream(counted, 64 * 1024).use { gz ->
            val hdr = ByteArray(512)
            var longName: String? = null
            var longLink: String? = null
            var paxPath: String? = null
            var paxLink: String? = null
            val hardLinks = mutableListOf<Pair<File, File>>()
            while (true) {
                if (!readFully(gz, hdr)) break
                if (hdr.all { it.toInt() == 0 }) break
                var name = str(hdr, 0, 100)
                val prefix = str(hdr, 345, 155)
                if (prefix.isNotEmpty() && hdr[257].toInt() == 'u'.code) name = "$prefix/$name"
                val mode = oct(hdr, 100, 8).toInt()
                val size = oct(hdr, 124, 12)
                val type = hdr[156].toInt().toChar()
                var link = str(hdr, 157, 100)
                when (type) {
                    'L' -> { longName = String(readData(gz, size), Charsets.UTF_8).trimEnd('\u0000'); continue }
                    'K' -> { longLink = String(readData(gz, size), Charsets.UTF_8).trimEnd('\u0000'); continue }
                    'x' -> {
                        val pax = parsePax(readData(gz, size))
                        paxPath = pax["path"]; paxLink = pax["linkpath"]
                        continue
                    }
                    'g' -> { skip(gz, size); continue }
                }
                name = paxPath ?: longName ?: name
                link = paxLink ?: longLink ?: link
                longName = null; longLink = null; paxPath = null; paxLink = null
                val rel = name.removePrefix("./").trimEnd('/')
                if (rel.isEmpty()) { skip(gz, size); continue }
                if (rel.startsWith("/") || rel.split('/').any { it == ".." }) {
                    // A path that climbs out of the rootfs. Only possible with a bad archive: skip it. (No canonicalPath
                    // here: it would follow the rootfs's absolute symlinks into Android's own filesystem.)
                    skip(gz, size); continue
                }
                val out = File(into, rel)
                out.parentFile?.mkdirs()
                when (type) {
                    '5' -> { out.mkdirs(); chmod(out, mode or 0b111_000_000) }
                    '2' -> {
                        deleteIfExists(out)
                        Os.symlink(link, out.path)
                    }
                    '1' -> if (!link.split('/').any { it == ".." }) hardLinks += out to File(into, link.removePrefix("./"))
                    '0', '\u0000', '7' -> {
                        deleteIfExists(out)
                        FileOutputStream(out).use { o -> copyN(gz, o, size) }
                        chmod(out, mode or 0b110_000_000)
                    }
                    else -> skip(gz, size) // devices, fifos: proot binds the real /dev
                }
                skipPadding(gz, size)
                if (total > 0) progress = counted.count / total
            }
            for ((dst, src) in hardLinks) {
                runCatching {
                    deleteIfExists(dst)
                    if (Files.isSymbolicLink(src.toPath())) Os.symlink(Files.readSymbolicLink(src.toPath()).toString(), dst.path)
                    else { src.copyTo(dst, overwrite = true); chmod(dst, Os.stat(src.path).st_mode and 0b111_111_111) }
                }
            }
        }
    }

    private class CountingStream(private val i: InputStream) : InputStream() {
        var count = 0L
        override fun read(): Int = i.read().also { if (it >= 0) count++ }
        override fun read(b: ByteArray, off: Int, len: Int): Int = i.read(b, off, len).also { if (it > 0) count += it }
        override fun close() = i.close()
    }

    private fun str(b: ByteArray, off: Int, len: Int): String {
        var end = off
        while (end < off + len && b[end].toInt() != 0) end++
        return String(b, off, end - off, Charsets.UTF_8)
    }

    private fun oct(b: ByteArray, off: Int, len: Int): Long {
        if (b[off].toInt() and 0x80 != 0) { // GNU base-256 for big sizes
            var v = 0L
            for (i in off + 1 until off + len) v = (v shl 8) or (b[i].toLong() and 0xff)
            return v
        }
        val s = str(b, off, len).trim().trim('\u0000')
        return if (s.isEmpty()) 0 else s.toLong(8)
    }

    private fun parsePax(data: ByteArray): Map<String, String> {
        val m = HashMap<String, String>()
        var i = 0
        while (i < data.size) {
            var sp = i
            while (sp < data.size && data[sp] != ' '.code.toByte()) sp++
            val len = String(data, i, sp - i).toIntOrNull() ?: break
            if (len <= 0 || i + len > data.size) break
            val rec = String(data, sp + 1, len - (sp - i) - 2, Charsets.UTF_8)
            val eq = rec.indexOf('=')
            if (eq > 0) m[rec.substring(0, eq)] = rec.substring(eq + 1)
            i += len
        }
        return m
    }

    private fun readFully(i: InputStream, b: ByteArray): Boolean {
        var off = 0
        while (off < b.size) {
            val n = i.read(b, off, b.size - off)
            if (n < 0) return false
            off += n
        }
        return true
    }

    private fun readData(i: InputStream, size: Long): ByteArray {
        if (size > 1024 * 1024) throw IOException("Header record too large")
        val b = ByteArray(size.toInt())
        if (!readFully(i, b)) throw IOException("Archive ended early")
        skipPadding(i, size)
        return b
    }

    private fun copyN(i: InputStream, o: FileOutputStream, size: Long) {
        val buf = ByteArray(64 * 1024)
        var left = size
        while (left > 0) {
            val n = i.read(buf, 0, minOf(buf.size.toLong(), left).toInt())
            if (n < 0) throw IOException("Archive ended early")
            o.write(buf, 0, n)
            left -= n
        }
    }

    private fun skip(i: InputStream, size: Long) {
        var left = size
        val buf = ByteArray(64 * 1024)
        while (left > 0) {
            val n = i.read(buf, 0, minOf(buf.size.toLong(), left).toInt())
            if (n < 0) throw IOException("Archive ended early")
            left -= n
        }
        skipPadding(i, size)
    }

    private fun skipPadding(i: InputStream, size: Long) {
        val pad = ((512 - (size % 512)) % 512).toInt()
        if (pad > 0) {
            val b = ByteArray(pad)
            readFully(i, b)
        }
    }

    private fun chmod(f: File, mode: Int) = runCatching { Os.chmod(f.path, mode and 0b111_111_111) }

    private fun deleteIfExists(f: File) {
        runCatching { Files.deleteIfExists(f.toPath()) }
    }

    /** Deletes a tree without ever following a symlink (the rootfs is full of absolute links). */
    fun deleteTree(dir: File) {
        val p = dir.toPath()
        if (!Files.exists(p, LinkOption.NOFOLLOW_LINKS)) return
        Files.walkFileTree(p, object : SimpleFileVisitor<Path>() {
            override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                runCatching { file.toFile().setWritable(true) }
                Files.deleteIfExists(file); return FileVisitResult.CONTINUE
            }
            override fun preVisitDirectory(d: Path, attrs: BasicFileAttributes): FileVisitResult {
                runCatching { Os.chmod(d.toString(), 0b111_000_000) }
                return FileVisitResult.CONTINUE
            }
            override fun visitFileFailed(file: Path, exc: IOException): FileVisitResult {
                runCatching { Files.deleteIfExists(file) }; return FileVisitResult.CONTINUE
            }
            override fun postVisitDirectory(d: Path, exc: IOException?): FileVisitResult {
                Files.deleteIfExists(d); return FileVisitResult.CONTINUE
            }
        })
    }

    /** What a fresh Ubuntu needs to work under proot on Android. */
    private fun prepare(r: File) {
        File(r, "etc").mkdirs()
        File(r, "etc/resolv.conf").apply { delete(); writeText("nameserver 1.1.1.1\nnameserver 8.8.8.8\n") }
        File(r, "etc/hosts").writeText("127.0.0.1 localhost\n::1 localhost ip6-localhost ip6-loopback\n")
        File(r, "etc/apt/apt.conf.d").mkdirs()
        // apt drops to the _apt user for downloads; under proot's fake root that user cannot write anywhere.
        File(r, "etc/apt/apt.conf.d/01-hes").writeText("APT::Sandbox::User \"root\";\nAcquire::Retries \"3\";\n")
        File(r, "tmp").apply { mkdirs(); chmod(this, 0b111_111_111) }
        File(r, "root/.hes").mkdirs()
        ensureQuietGroups(r)
        // Android hides some of /proc from apps; programs that read them (Node's os.cpus(), uptime, top) get these.
        val fake = File(r, "proc-fake").apply { mkdirs() }
        File(fake, "loadavg").writeText("0.12 0.07 0.02 2/165 765\n")
        File(fake, "uptime").writeText("124.08 932.80\n")
        File(fake, "version").writeText("Linux version 6.1.0-hes (hes@android) #1 SMP PREEMPT\n")
        File(fake, "stat").writeText(
            "cpu  1957 0 2877 93280 262 342 254 87 0 0\n" +
                (0 until Runtime.getRuntime().availableProcessors()).joinToString("") { "cpu$it 200 0 300 9000 30 40 30 10 0 0\n" } +
                "intr 0\nctxt 0\nbtime 0\nprocesses 0\nprocs_running 1\nprocs_blocked 0\nsoftirq 0 0 0 0 0 0 0 0 0 0 0\n")
        File(fake, "vmstat").writeText("nr_free_pages 100000\n")
    }

    /** Eliminates "groups: cannot find name for group ID ..." spam on Android GIDs inside proot. */
    private fun ensureQuietGroups(r: File) {
        runCatching {
            val profDir = File(r, "etc/profile.d").apply { mkdirs() }
            val quiet = File(profDir, "00-hes-quiet.sh")
            val content = "groups() { command groups \"\$@\" 2>/dev/null || true; }\n"
            if (!quiet.exists() || quiet.readText() != content) quiet.writeText(content)

            val groupFile = File(r, "etc/group")
            val existing = if (groupFile.exists()) groupFile.readText() else ""
            val seenGids = Regex(":x:(\\d+):").findAll(existing).mapNotNull { it.groupValues[1].toIntOrNull() }.toMutableSet()
            val toAdd = StringBuilder()
            val gids = runCatching {
                File("/proc/self/status").readLines()
                    .firstOrNull { it.startsWith("Groups:") }
                    ?.removePrefix("Groups:")
                    ?.trim()
                    ?.split(Regex("\\s+"))
                    ?.mapNotNull { it.toIntOrNull() }
                    .orEmpty()
            }.getOrDefault(emptyList())
            for (g in gids) {
                if (g > 0 && seenGids.add(g)) {
                    toAdd.append("aid_$g:x:$g:root\n")
                }
            }
            if (toAdd.isNotEmpty()) {
                groupFile.appendText((if (existing.endsWith("\n") || existing.isEmpty()) "" else "\n") + toAdd.toString())
            }
        }
    }

    private fun readable(path: String) = runCatching { File(path).inputStream().use { it.read() }; true }.getOrDefault(false)

    private val envNonce = AtomicInteger(1)

    /**
     * Writes sensitive environment variables to an owner-only (`0600`) ephemeral file inside `rootfs/tmp/`
     * so secrets (`CLAUDE_CODE_OAUTH_TOKEN`, `GEMINI_API_KEY`, etc.) NEVER appear in `/proc/<pid>/cmdline`
     * or `top`/`ps` argv. The shell sources and unlinks it immediately on entry.
     */
    private fun stageEnvFile(ctx: Context, env: Map<String, String>): Pair<File?, String?> {
        val valid = env.filterKeys { it.matches(Regex("[A-Za-z_][A-Za-z0-9_]*")) }
        if (valid.isEmpty()) return null to null
        val tmpDir = File(rootfs(ctx), "tmp").apply { mkdirs() }
        val name = ".hes_env_${System.currentTimeMillis()}_${envNonce.getAndIncrement()}.sh"
        val hostFile = File(tmpDir, name)
        val sb = StringBuilder()
        for ((k, v) in valid) {
            val escaped = v.replace("'", "'\"'\"'")
            sb.append("export ").append(k).append("='").append(escaped).append("'\n")
        }
        hostFile.writeText(sb.toString())
        chmod(hostFile, 0b110_000_000) // 0600 owner-read/write only
        return hostFile to "/tmp/$name"
    }

    /** The proot command line that runs `/bin/bash -lc <script>` inside the rootfs (zero secrets in argv). */
    private fun command(ctx: Context, script: String, guestEnvPath: String?): List<String> {
        val r = rootfs(ctx).absolutePath
        val cmd = mutableListOf(
            proot(ctx).absolutePath,
            "--kill-on-exit", "--link2symlink", "--sysvipc", "-0",
            "-r", r,
            "-b", "/dev", "-b", "/proc", "-b", "/sys",
            "-b", "/dev/urandom:/dev/random",
            "-b", "$r/tmp:/dev/shm",
        )
        for (n in listOf("loadavg", "stat", "uptime", "version", "vmstat")) {
            if (!readable("/proc/$n")) { cmd += "-b"; cmd += "$r/proc-fake/$n:/proc/$n" }
        }
        cmd += listOf("-w", "/root", "/usr/bin/env", "-i",
            "HOME=/root", "USER=root", "LANG=C.UTF-8", "TERM=xterm-256color", "TMPDIR=/tmp", "SHELL=/bin/bash",
            "PATH=/root/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
            "HES_LINUX=1")
        val wrappedScript = if (guestEnvPath != null) {
            "if [ -f '$guestEnvPath' ]; then . '$guestEnvPath'; rm -f '$guestEnvPath'; fi\n$script"
        } else {
            script
        }
        cmd += listOf("/bin/bash", "-lc", wrappedScript)
        return cmd
    }

    private fun builder(ctx: Context, script: String, env: Map<String, String>): Pair<ProcessBuilder, File?> {
        ensureQuietGroups(rootfs(ctx))
        val tmp = File(base(ctx), "tmp").apply { mkdirs() }
        val (hostEnv, guestEnv) = stageEnvFile(ctx, env)
        val pb = ProcessBuilder(command(ctx, script, guestEnv))
        val e = pb.environment()
        e.clear()
        e["PROOT_LOADER"] = loader(ctx).absolutePath
        e["PROOT_TMP_DIR"] = tmp.absolutePath
        e["LD_LIBRARY_PATH"] = libDir(ctx).absolutePath
        e["HOME"] = ctx.filesDir.absolutePath
        e["PATH"] = "/system/bin"
        e["ANDROID_ROOT"] = System.getenv("ANDROID_ROOT") ?: "/system"
        e["ANDROID_DATA"] = System.getenv("ANDROID_DATA") ?: "/data"
        pb.directory(ctx.filesDir)
        return pb to hostEnv
    }

    private fun pidOf(p: Process): Int {
        return runCatching {
            val f = p.javaClass.getDeclaredField("pid")
            f.isAccessible = true
            f.getInt(p)
        }.getOrDefault(-1)
    }

    private fun killTree(p: Process, pidFile: File? = null) {
        val pids = LinkedHashSet<Int>()
        pidFile?.let { f ->
            runCatching {
                if (f.exists()) {
                    f.readText().trim().split(Regex("\\s+")).mapNotNull { it.toIntOrNull() }.forEach { pids.add(it) }
                }
            }
        }
        val prootPid = pidOf(p)
        if (prootPid > 0) {
            pids.add(prootPid)
            // Find any direct children of proot via /proc/<pid>/stat
            runCatching {
                File("/proc").listFiles()?.forEach { entry ->
                    val child = entry.name.toIntOrNull() ?: return@forEach
                    val stat = runCatching { File(entry, "stat").readText() }.getOrNull() ?: return@forEach
                    val afterName = stat.substringAfterLast(") ", "")
                    val ppid = afterName.split(' ').getOrNull(1)?.toIntOrNull() ?: return@forEach
                    if (ppid == prootPid) pids.add(child)
                }
            }
        }
        for (pid in pids) {
            runCatching { Os.kill(pid, 15) } // SIGTERM
        }
        runCatching { p.destroy() }
        if (!runCatching { p.waitFor(1500, TimeUnit.MILLISECONDS) }.getOrDefault(true)) {
            for (pid in pids) {
                runCatching { Os.kill(pid, 9) } // SIGKILL
            }
            runCatching { p.destroyForcibly() }
            runCatching { p.waitFor(1000, TimeUnit.MILLISECONDS) }
        }
        runCatching { pidFile?.delete() }
    }

    /** Runs [script] with bash in the rootfs, [stdin] fed in; returns stdout, stderr and the exit code. Blocking. */
    fun run(ctx: Context, script: String, stdin: String?, timeoutSec: Int, env: Map<String, String>): Map<String, Any?> {
        if (!ready(ctx)) throw IOException("The built-in Linux is not installed yet")
        val (pb, hostEnv) = builder(ctx, script, env)
        val p = pb.start()
        val out = ByteArrayOutputStream()
        val err = ByteArrayOutputStream()
        val tOut = pump(p.inputStream, out)
        val tErr = pump(p.errorStream, err)
        Thread {
            runCatching { p.outputStream.use { o -> if (stdin != null) o.write(stdin.toByteArray(Charsets.UTF_8)) } }
        }.apply { isDaemon = true }.start()
        val finished = try {
            p.waitFor(timeoutSec.toLong(), TimeUnit.SECONDS)
        } finally {
            runCatching { hostEnv?.delete() }
        }
        if (!finished) {
            killTree(p)
        }
        tOut.join(3000); tErr.join(3000)
        return mapOf(
            "stdout" to out.toString("UTF-8"),
            "stderr" to err.toString("UTF-8").takeLast(20000),
            "exitCode" to (if (finished) p.exitValue() else -1),
            "timedOut" to !finished,
        )
    }

    private fun pump(i: InputStream, into: ByteArrayOutputStream): Thread = Thread {
        runCatching {
            i.use {
                val buf = ByteArray(32 * 1024)
                while (true) {
                    val n = it.read(buf)
                    if (n < 0) break
                    synchronized(into) { if (into.size() < MAX_OUT) into.write(buf, 0, minOf(n, MAX_OUT - into.size())) }
                }
            }
        }
    }.apply { isDaemon = true; start() }

    // ── Terminal sessions: real resizable PTY (Python pty + SIGWINCH, fallback to `script`), polled by xterm ──

    private class Session(val p: Process, val ctlFile: File?, val pidFile: File?, val envFile: File?) {
        val buf = StringBuilder()
        @Volatile var done = false
    }
    private val sessions = ConcurrentHashMap<Int, Session>()
    private val nextId = AtomicInteger(1)

    /**
     * Python PTY wrapper inside Ubuntu so interactive TUIs (`agy`, `claude`, `vim`, `htop`) get a real
     * controlling terminal with proper rows/cols, instant live resizing, and clean SIGTERM child-group teardown.
     */
    private const val PTY_PY = """
import os, sys, pty, select, fcntl, termios, struct, signal
ctl = sys.argv[1]
cols = int(sys.argv[2])
rows = int(sys.argv[3])
cmd = sys.argv[4]
pid_file = sys.argv[5] if len(sys.argv) > 5 else ''
master, slave = pty.openpty()
def apply_size():
    try:
        c, r = cols, rows
        if os.path.exists(ctl):
            parts = open(ctl).read().strip().split()
            if len(parts) == 2:
                c, r = max(20, int(parts[0])), max(6, int(parts[1]))
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH', r, c, 0, 0))
    except Exception:
        pass
apply_size()
pid = os.fork()
if pid == 0:
    os.setsid()
    os.close(master)
    fcntl.ioctl(slave, termios.TIOCSCTTY, 0)
    os.dup2(slave, 0); os.dup2(slave, 1); os.dup2(slave, 2)
    if slave > 2: os.close(slave)
    os.execvp('/bin/bash', ['/bin/bash', '-lc', cmd])
os.close(slave)
if pid_file:
    try:
        with open(pid_file, 'w') as pf:
            pf.write(f'{os.getpid()} {pid}\n')
    except Exception:
        pass
def cleanup(signum=None, frame=None):
    try: os.killpg(os.getpgid(pid), signal.SIGTERM)
    except Exception: pass
    try: os.kill(pid, signal.SIGKILL)
    except Exception: pass
    sys.exit(0)
signal.signal(signal.SIGTERM, cleanup)
signal.signal(signal.SIGHUP, cleanup)
def on_resize(signum, frame):
    apply_size()
    try: os.killpg(os.getpgid(pid), signal.SIGWINCH)
    except Exception: pass
signal.signal(signal.SIGUSR1, on_resize)
last_mtime = 0.0
stdin_fd = sys.stdin.fileno()
stdout_fd = sys.stdout.fileno()
while True:
    try:
        if os.path.exists(ctl):
            mt = os.path.getmtime(ctl)
            if mt != last_mtime:
                last_mtime = mt
                apply_size()
                try: os.killpg(os.getpgid(pid), signal.SIGWINCH)
                except Exception: pass
    except Exception:
        pass
    try:
        rlist, _, _ = select.select([master, stdin_fd], [], [], 0.2)
    except InterruptedError:
        continue
    except Exception:
        break
    if master in rlist:
        try:
            data = os.read(master, 8192)
            if not data: break
            os.write(stdout_fd, data)
        except OSError:
            break
    if stdin_fd in rlist:
        try:
            data = os.read(stdin_fd, 4096)
            if not data: break
            os.write(master, data)
        except OSError:
            break
try:
    os.killpg(os.getpgid(pid), signal.SIGTERM)
except Exception:
    pass
try:
    _, st = os.waitpid(pid, 0)
    sys.exit(os.waitstatus_to_exitcode(st))
except Exception:
    sys.exit(0)
"""

    fun shellStart(ctx: Context, command: String, env: Map<String, String>, cols: Int = 80, rows: Int = 24): Int {
        if (!ready(ctx)) throw IOException("The built-in Linux is not installed yet")
        val id = nextId.getAndIncrement()
        val c = cols.coerceIn(20, 300)
        val r = rows.coerceIn(6, 120)
        val hesDir = File(rootfs(ctx), "root/.hes").apply { mkdirs() }
        val ptyScript = File(hesDir, "pty_bridge.py")
        if (!ptyScript.exists() || ptyScript.length() != PTY_PY.length.toLong()) {
            ptyScript.writeText(PTY_PY)
        }
        val ctlHost = File(hesDir, "pty-$id.size").apply { writeText("$c $r") }
        val ctlGuest = "/root/.hes/pty-$id.size"
        val pidHost = File(hesDir, "pty-$id.pid")
        val pidGuest = "/root/.hes/pty-$id.pid"
        val q = command.replace("'", "'\\''")
        val launch =
            "export COLUMNS=$c LINES=$r COLORTERM=truecolor; " +
                "if command -v python3 >/dev/null 2>&1; then " +
                "exec python3 /root/.hes/pty_bridge.py '$ctlGuest' $c $r '$q' '$pidGuest'; " +
                "else stty cols $c rows $r 2>/dev/null; exec script -qfec '$q' /dev/null; fi"
        val (pb, hostEnv) = builder(ctx, launch, env)
        val p = pb.redirectErrorStream(true).start()
        val s = Session(p, ctlHost, pidHost, hostEnv)
        sessions[id] = s
        Thread {
            runCatching {
                val reader = p.inputStream.reader(Charsets.UTF_8)
                val cb = CharArray(4096)
                while (true) {
                    val n = reader.read(cb)
                    if (n < 0) break
                    synchronized(s.buf) {
                        s.buf.append(cb, 0, n)
                        if (s.buf.length > 400_000) s.buf.delete(0, s.buf.length - 300_000)
                    }
                }
            }
            p.waitFor()
            runCatching { ctlHost.delete() }
            runCatching { pidHost.delete() }
            runCatching { hostEnv?.delete() }
            s.done = true
        }.apply { isDaemon = true; name = "hes-linux-shell-$id" }.start()
        return id
    }

    fun shellResize(id: Int, cols: Int, rows: Int) {
        val s = sessions[id] ?: return
        val c = cols.coerceIn(20, 300)
        val r = rows.coerceIn(6, 120)
        runCatching { s.ctlFile?.writeText("$c $r") }
    }

    fun shellRead(id: Int): Map<String, Any?> {
        val s = sessions[id] ?: return mapOf("text" to "", "done" to true, "exitCode" to -1)
        val t = synchronized(s.buf) { s.buf.toString().also { s.buf.setLength(0) } }
        val code = if (s.done) runCatching { s.p.exitValue() }.getOrDefault(-1) else null
        if (s.done && t.isEmpty()) sessions.remove(id)
        return mapOf("text" to t, "done" to s.done, "exitCode" to code)
    }

    fun shellWrite(id: Int, text: String) {
        val s = sessions[id] ?: throw IOException("That session has ended")
        synchronized(s) {
            s.p.outputStream.write(text.toByteArray(Charsets.UTF_8))
            s.p.outputStream.flush()
        }
    }

    fun activeShellCount(): Int = sessions.values.count { !it.done && it.p.isAlive }

    fun shellStop(id: Int) {
        sessions.remove(id)?.let { s ->
            s.done = true
            runCatching { s.ctlFile?.delete() }
            runCatching { s.envFile?.delete() }
            runCatching { s.p.outputStream.close() }
            Thread { killTree(s.p, s.pidFile) }.apply { isDaemon = true; name = "hes-linux-kill-$id" }.start()
        }
    }

    /** Stops every active Built-in Linux terminal session and reaps its proot/PTY child processes. */
    fun shellStopAll(): Int {
        val ids = sessions.keys.toList()
        var killed = 0
        for (id in ids) {
            sessions.remove(id)?.let { s ->
                killed++
                s.done = true
                runCatching { s.ctlFile?.delete() }
                runCatching { s.envFile?.delete() }
                runCatching { s.p.outputStream.close() }
                Thread { killTree(s.p, s.pidFile) }.apply { isDaemon = true }.start()
            }
        }
        return killed
    }
}
