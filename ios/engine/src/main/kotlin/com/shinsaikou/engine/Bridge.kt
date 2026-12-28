package com.shinsaikou.engine

/**
 * The one class the app talks to, by name and signature: `ios/SaikouJVM` registers the natives and
 * calls the three entry points. Everything crosses as bytes of JSON, except request and response
 * bodies and pixels, which cross as they are.
 */
object Bridge {
    /** The engine's answer to call [id]. */
    @JvmStatic
    external fun complete(id: Long, reply: ByteArray)

    @JvmStatic
    external fun emit(event: ByteArray)

    /** Asks the app to make an HTTP request. The answer comes to [fetchResult] with the same [id]. */
    @JvmStatic
    external fun fetch(id: Long, request: ByteArray, body: ByteArray?)

    @JvmStatic
    external fun fetchCancel(id: Long)

    @JvmStatic
    external fun imageSize(data: ByteArray): IntArray?

    /** 1 when the image is opaque, 0 when something shows through it, -1 when it can't be read. */
    @JvmStatic
    external fun imageDecode(data: ByteArray, width: Int, height: Int, pixels: IntArray): Int

    @JvmStatic
    external fun imageEncode(pixels: IntArray, width: Int, height: Int, format: Int, quality: Int): ByteArray?

    @JvmStatic
    external fun drawImage(
        target: IntArray, width: Int, height: Int, matrix: FloatArray, clip: IntArray,
        source: IntArray, sourceWidth: Int, sourceHeight: Int, from: FloatArray, to: FloatArray, alpha: Int, smooth: Boolean,
    )

    @JvmStatic
    external fun drawPath(
        target: IntArray, width: Int, height: Int, matrix: FloatArray, clip: IntArray,
        path: FloatArray, color: Int, pen: FloatArray,
    )

    @JvmStatic
    external fun drawText(
        target: IntArray, width: Int, height: Int, matrix: FloatArray, clip: IntArray,
        text: String, x: Float, y: Float, file: String?, family: String?, font: FloatArray, color: Int, pen: FloatArray,
    )

    @JvmStatic
    external fun textAdvances(text: String, file: String?, family: String?, font: FloatArray): FloatArray

    @JvmStatic
    external fun fontMetrics(file: String?, family: String?, font: FloatArray): FloatArray

    @JvmStatic
    external fun hasGlyph(text: String, file: String?, family: String?, font: FloatArray): Boolean

    @JvmStatic
    external fun scriptOpen(): Long

    /** `=` and the result as JSON, or `!` and what went wrong. */
    @JvmStatic
    external fun scriptEvaluate(script: Long, text: String, name: String): String

    @JvmStatic
    external fun scriptClose(script: Long)

    private lateinit var engine: Engine

    /** Starts the engine. Null when it runs, else why it doesn't. Must not wait on the network. */
    @JvmStatic
    fun start(config: ByteArray): String? = try {
        val phone = PhoneTransport()
        engine = Engine(
            config = EngineJson.decodeFromString(config.decodeToString()),
            transport = phone,
            graphics = PhoneGraphics,
            scripts = PhoneScripts,
            emit = ::emit,
        )
        transport = phone
        null
    } catch (e: Throwable) {
        e.printStackTrace()
        e.toString()
    }

    private lateinit var transport: PhoneTransport

    @JvmStatic
    fun call(id: Long, request: ByteArray) {
        engine.rpc.call(request) { complete(id, it) }
    }

    @JvmStatic
    fun fetchResult(id: Long, result: ByteArray, body: ByteArray?) {
        transport.answer(id, result, body)
    }
}
