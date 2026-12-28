package com.shinsaikou.engine

import com.shinsaikou.engine.Platform.Font
import com.shinsaikou.engine.Platform.Pen

/** Draws with the phone's own graphics, through [Bridge]. */
internal object PhoneGraphics : Platform.Graphics {
    private fun Font.numbers() = floatArrayOf(size, if (bold) 1f else 0f, if (italic) 1f else 0f, spacing, widen)

    private fun Pen.numbers() =
        floatArrayOf(style.toFloat(), width, cap.toFloat(), join.toFloat(), miter, if (smooth) 1f else 0f)

    override fun size(data: ByteArray): IntArray? = Bridge.imageSize(data)

    override fun decode(data: ByteArray, width: Int, height: Int, pixels: IntArray): Boolean =
        Bridge.imageDecode(data, width, height, pixels) == 1

    override fun encode(pixels: IntArray, width: Int, height: Int, format: Int, quality: Int): ByteArray? =
        Bridge.imageEncode(pixels, width, height, format, quality)

    override fun drawImage(
        target: IntArray, width: Int, height: Int, matrix: FloatArray, clip: IntArray,
        source: IntArray, sourceWidth: Int, sourceHeight: Int, from: FloatArray, to: FloatArray, alpha: Int, smooth: Boolean,
    ) = Bridge.drawImage(target, width, height, matrix, clip, source, sourceWidth, sourceHeight, from, to, alpha, smooth)

    override fun drawPath(target: IntArray, width: Int, height: Int, matrix: FloatArray, clip: IntArray, path: FloatArray, pen: Pen) =
        Bridge.drawPath(target, width, height, matrix, clip, path, pen.color, pen.numbers())

    override fun drawText(
        target: IntArray, width: Int, height: Int, matrix: FloatArray, clip: IntArray,
        text: String, x: Float, y: Float, font: Font, pen: Pen,
    ) = Bridge.drawText(
        target, width, height, matrix, clip, text, x, y, font.file, font.family, font.numbers(), pen.color, pen.numbers(),
    )

    override fun advances(text: String, font: Font): FloatArray =
        Bridge.textAdvances(text, font.file, font.family, font.numbers())

    override fun metrics(font: Font): FloatArray = Bridge.fontMetrics(font.file, font.family, font.numbers())

    override fun hasGlyph(text: String, font: Font): Boolean =
        Bridge.hasGlyph(text, font.file, font.family, font.numbers())
}
