// 对应 Dart：flutter/lib/src/file_reader.dart、file_reader_io.dart、file_reader_stub.dart；iOS：FileReader.swift
// 按路径读本地文件。
//
// 与 Dart 的不可直译处：
// - Dart 靠条件导入区分 io 与 Web；Android 恒能按路径读文件，没有 stub 一支，[ImFileReader.canReadFiles] 恒为 true（同 iOS）。
// - Dart 的 `File.openRead()` 流改成 `InputStream`（OkHttp 的请求体在自己的线程上阻塞地读），
//   上传层每次读 [ImFileReader.CHUNK_SIZE] 字节（与 dart:io 默认块大小相同）；
//   与 Dart 一样惰性打开：文件打不开的错误在第一次读时抛。
// - `java.io.File.length()` 文件不存在时返回 0；这里照 Dart 抛 `FileNotFoundException`。
package io.github.guokit.im

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.InputStream

internal object ImFileReader {
    /** 当前平台能否按路径读文件。 */
    const val canReadFiles: Boolean = true

    /** 每次读多少字节。 */
    const val CHUNK_SIZE: Int = 65536

    /** 读整个文件。 */
    suspend fun readFileBytes(path: String): ByteArray = withContext(Dispatchers.IO) { File(path).readBytes() }

    /** 文件字节数。 */
    suspend fun fileLength(path: String): Long = withContext(Dispatchers.IO) {
        val f = File(path)
        if (!f.isFile) throw FileNotFoundException(path)
        f.length()
    }

    /** 打开文件流，边读边传，不整个读进内存。读完或出错后由读的一方关闭。 */
    fun openFile(path: String): InputStream = LazyFileInputStream(path)
}

/** 第一次读时才打开文件（对应 Dart `openRead` 的惰性）；没读过就关闭不会打开文件。 */
private class LazyFileInputStream(private val path: String) : InputStream() {
    private var inner: FileInputStream? = null
    private var closed = false

    private fun stream(): FileInputStream {
        if (closed) throw java.io.IOException("流已关闭")
        return inner ?: FileInputStream(path).also { inner = it }
    }

    override fun read(): Int = stream().read()

    override fun read(b: ByteArray, off: Int, len: Int): Int = stream().read(b, off, len)

    override fun close() {
        closed = true
        inner?.close()
        inner = null
    }
}
