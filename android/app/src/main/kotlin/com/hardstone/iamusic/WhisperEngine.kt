package com.hardstone.iamusic

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.MappedByteBuffer
import java.nio.channels.FileChannel
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.min
import kotlin.math.sin
import org.tensorflow.lite.Interpreter

/// 本地语音识别引擎（TensorFlow Lite + Whisper）：
/// 解码 → 下混/16kHz 重采样 → 30s 分片 → 80-bin Log-Mel 频谱 →
/// TFLite 推理 → BPE 词表解码。
///
/// 失败分级（与 EmbeddingEngine 对齐）：
/// * 模型/词表装载失败 → error code "model"；
/// * 单曲解码/推理失败 → error code "transcribe"。
class WhisperEngine {
    private val channelName = "ia_music/asr"

    @Volatile
    private var activeModelPath: String? = null

    @Volatile
    private var activeVocabPath: String? = null

    @Volatile
    private var interpreter: Interpreter? = null

    private var melFilters: FloatArray = FloatArray(0)
    private var nMelFilters = 0
    private var nFftBins = 0
    private var tokenToWord: HashMap<Int, String> = HashMap()
    private var tokenEOT = 50257

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, channelName)
            .setMethodCallHandler { call, result ->
                if (call.method != "transcribe") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val path = call.argument<String>("path")
                val modelPath = call.argument<String>("modelPath")
                val vocabPath = call.argument<String>("vocabPath")
                val maxSeconds = call.argument<Int>("maxSeconds") ?: 240
                if (path == null || modelPath == null || vocabPath == null) {
                    result.error("args", "path/modelPath/vocabPath required", null)
                    return@setMethodCallHandler
                }
                Thread {
                    try {
                        val itp = try {
                            ensureReady(modelPath, vocabPath)
                        } catch (e: Throwable) {
                            runOnMain {
                                result.error("model", e.message ?: "whisper load failed", null)
                            }
                            return@Thread
                        }
                        val segments = transcribeTrack(itp, path, maxSeconds)
                        runOnMain { result.success(segments) }
                    } catch (e: Throwable) {
                        runOnMain { result.error("transcribe", e.message ?: "transcribe failed", null) }
                    }
                }.start()
            }
    }

    private fun runOnMain(block: () -> Unit) {
        Handler(Looper.getMainLooper()).post(block)
    }

    @Synchronized
    private fun ensureReady(modelPath: String, vocabPath: String): Interpreter {
        if (activeVocabPath != vocabPath || tokenToWord.isEmpty()) {
            loadFiltersAndVocab(vocabPath)
            activeVocabPath = vocabPath
        }
        val cur = interpreter
        if (cur != null && activeModelPath == modelPath) return cur
        cur?.close()
        val buf = mmapFile(modelPath)
        val opts = Interpreter.Options().apply {
            setNumThreads(Runtime.getRuntime().availableProcessors().coerceIn(2, 4))
        }
        val itp = Interpreter(buf, opts)
        itp.allocateTensors()
        interpreter = itp
        activeModelPath = modelPath
        return itp
    }

    private fun mmapFile(path: String): MappedByteBuffer {
        val file = File(path)
        FileInputStream(file).use { fis ->
            return fis.channel.map(FileChannel.MapMode.READ_ONLY, 0, file.length())
        }
    }

    private fun loadFiltersAndVocab(vocabPath: String) {
        val bytes = File(vocabPath).readBytes()
        val buf = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val magic = buf.int
        if (magic != 0x5553454e) {
            throw IllegalStateException("invalid whisper vocab magic: $magic")
        }
        nMelFilters = buf.int
        nFftBins = buf.int
        val filterCount = nMelFilters * nFftBins
        val filters = FloatArray(filterCount)
        for (i in 0 until filterCount) {
            filters[i] = buf.float
        }
        melFilters = filters

        val nVocab = buf.int
        val map = HashMap<Int, String>(nVocab + 1600)
        for (i in 0 until nVocab) {
            val len = buf.int
            val wordBytes = ByteArray(len)
            buf.get(wordBytes)
            map[i] = String(wordBytes, Charsets.UTF_8)
        }
        // 多语种 Whisper vocab 的 EOT 位于 50257
        tokenEOT = 50257
        tokenToWord = map
    }

    @Synchronized
    private fun transcribeTrack(
        itp: Interpreter,
        path: String,
        maxSeconds: Int
    ): List<Map<String, Any>> {
        val mem = ByteArrayOutputStream()
        val (sr, ch) = PcmDecoder.decodeToPcmStream(path, maxSeconds, mem)
        if (sr <= 0 || ch <= 0) throw IllegalStateException("bad decode format")

        val shorts = ByteBuffer.wrap(mem.toByteArray())
            .order(ByteOrder.LITTLE_ENDIAN)
            .asShortBuffer()
        val srcFrames = shorts.remaining() / ch
        if (srcFrames <= 0) throw IllegalStateException("empty decode output")

        val mono = FloatArray(srcFrames)
        for (i in 0 until srcFrames) {
            var acc = 0f
            for (c in 0 until ch) acc += shorts.get(i * ch + c) / 32768f
            mono[i] = acc / ch
        }

        val dstRate = SAMPLE_RATE
        val totalDst = ((srcFrames.toLong() * dstRate) / sr).toInt().coerceAtLeast(1)
        val resampled = FloatArray(totalDst)
        for (j in resampled.indices) {
            val pos = j.toDouble() * sr / dstRate
            val idx = pos.toInt()
            val frac = (pos - idx).toFloat()
            val a = mono[idx.coerceAtMost(srcFrames - 1)]
            val b = mono[(idx + 1).coerceAtMost(srcFrames - 1)]
            resampled[j] = a + (b - a) * frac
        }

        val chunkSamples = SAMPLE_RATE * CHUNK_SECONDS // 480000
        val segments = ArrayList<Map<String, Any>>()
        val inShape = itp.getInputTensor(0).shape() // [1, 80, 3000]
        val outShape = itp.getOutputTensor(0).shape() // [1, outLen]
        val outLen = outShape.fold(1) { acc, v -> acc * v }
        val inBuf = ByteBuffer.allocateDirect(N_MEL * MEL_LEN * 4).order(ByteOrder.nativeOrder())
        val outBuf = ByteBuffer.allocateDirect(outLen * 4).order(ByteOrder.nativeOrder())

        if (inShape.size != 3 || inShape[1] != N_MEL || inShape[2] != MEL_LEN) {
            throw IllegalStateException("unexpected whisper input shape: ${inShape.contentToString()}")
        }

        var offset = 0
        while (offset < resampled.size) {
            val len = min(chunkSamples, resampled.size - offset)
            val chunk = FloatArray(chunkSamples)
            System.arraycopy(resampled, offset, chunk, 0, len)

            val mel = computeMelSpectrogram(chunk)
            inBuf.rewind()
            for (v in mel) inBuf.putFloat(v)
            inBuf.rewind()
            outBuf.rewind()

            itp.run(inBuf, outBuf)
            outBuf.rewind()

            val sb = StringBuilder()
            for (i in 0 until outLen) {
                val tok = outBuf.int
                if (tok == tokenEOT) break
                if (tok in 0 until tokenEOT) {
                    val word = tokenToWord[tok]
                    if (word != null) sb.append(word)
                }
            }
            val text = sb.toString().trim()
            if (text.isNotEmpty()) {
                val startMs = (offset.toLong() * 1000L) / SAMPLE_RATE
                segments.add(mapOf("startMs" to startMs, "text" to text))
            }
            offset += chunkSamples
        }
        return segments
    }

    private fun computeMelSpectrogram(samples: FloatArray): FloatArray {
        val nSamples = samples.size
        val nLen = nSamples / HOP_LENGTH // 3000
        val data = FloatArray(N_MEL * nLen)
        val hann = FloatArray(N_FFT) { i ->
            (0.5 * (1.0 - cos(2.0 * PI * i / N_FFT))).toFloat()
        }
        val nFft = 1 + N_FFT / 2
        val fftIn = FloatArray(N_FFT)
        val fftOut = FloatArray(N_FFT * 2)

        for (i in 0 until nLen) {
            val offset = i * HOP_LENGTH
            for (j in 0 until N_FFT) {
                fftIn[j] = if (offset + j < nSamples) hann[j] * samples[offset + j] else 0f
            }
            fft(fftIn, fftOut)
            for (j in 0 until N_FFT) {
                val re = fftOut[2 * j]
                val im = fftOut[2 * j + 1]
                fftOut[j] = re * re + im * im
            }
            for (j in 1 until N_FFT / 2) {
                fftOut[j] += fftOut[N_FFT - j]
            }
            for (m in 0 until N_MEL) {
                var sum = 0.0
                val row = m * nFft
                for (k in 0 until nFft) {
                    sum += fftOut[k] * melFilters[row + k]
                }
                if (sum < 1e-10) sum = 1e-10
                data[m * nLen + i] = log10(sum).toFloat()
            }
        }

        var mmax = -1e20
        for (v in data) {
            if (v > mmax) mmax = v.toDouble()
        }
        mmax -= 8.0
        for (i in data.indices) {
            var v = data[i].toDouble()
            if (v < mmax) v = mmax
            data[i] = ((v + 4.0) / 4.0).toFloat()
        }
        return data
    }

    private fun fft(input: FloatArray, output: FloatArray) {
        val n = input.size
        if (n == 1) {
            output[0] = input[0]
            output[1] = 0f
            return
        }
        if (n % 2 == 1) {
            for (k in 0 until n) {
                var re = 0f
                var im = 0f
                for (t in 0 until n) {
                    val angle = (2.0 * PI * k * t / n).toFloat()
                    re += input[t] * cos(angle)
                    im -= input[t] * sin(angle)
                }
                output[2 * k] = re
                output[2 * k + 1] = im
            }
            return
        }
        val half = n / 2
        val even = FloatArray(half) { i -> input[2 * i] }
        val odd = FloatArray(half) { i -> input[2 * i + 1] }
        val evenFft = FloatArray(n)
        val oddFft = FloatArray(n)
        fft(even, evenFft)
        fft(odd, oddFft)
        for (k in 0 until half) {
            val theta = (2.0 * PI * k / n).toFloat()
            val re = cos(theta)
            val im = -sin(theta)
            val reOdd = oddFft[2 * k]
            val imOdd = oddFft[2 * k + 1]
            output[2 * k] = evenFft[2 * k] + re * reOdd - im * imOdd
            output[2 * k + 1] = evenFft[2 * k + 1] + re * imOdd + im * reOdd
            output[2 * (k + half)] = evenFft[2 * k] - re * reOdd + im * imOdd
            output[2 * (k + half) + 1] = evenFft[2 * k + 1] - re * imOdd - im * reOdd
        }
    }

    companion object {
        private const val SAMPLE_RATE = 16000
        private const val N_FFT = 400
        private const val HOP_LENGTH = 160
        private const val N_MEL = 80
        private const val CHUNK_SECONDS = 30
        private const val MEL_LEN = 3000
    }
}
