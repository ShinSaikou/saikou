package com.shinsaikou.engine

import com.shinsaikou.engine.Platform.Font
import com.shinsaikou.engine.Platform.Pen
import java.awt.AlphaComposite
import java.awt.BasicStroke
import java.awt.Color
import java.awt.Graphics2D
import java.awt.RenderingHints
import java.awt.font.FontRenderContext
import java.awt.geom.AffineTransform
import java.awt.geom.Path2D
import java.awt.image.BufferedImage
import java.awt.image.DataBufferInt
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import javax.imageio.ImageIO
import java.awt.Font as AwtFont

/** Draws with the desktop's own graphics, so tests run without a phone. */
internal object DesktopGraphics : Platform.Graphics {
    private fun picture(pixels: IntArray, width: Int, height: Int): BufferedImage {
        val image = BufferedImage(width, height, BufferedImage.TYPE_INT_ARGB_PRE)
        pixels.copyInto((image.raster.dataBuffer as DataBufferInt).data)
        return image
    }

    private fun draw(target: IntArray, width: Int, height: Int, matrix: FloatArray, clip: IntArray, body: (Graphics2D) -> Unit) {
        val image = picture(target, width, height)
        val graphics = image.createGraphics()
        graphics.clipRect(clip[0], clip[1], clip[2] - clip[0], clip[3] - clip[1])
        graphics.transform(AffineTransform(matrix))
        body(graphics)
        graphics.dispose()
        (image.raster.dataBuffer as DataBufferInt).data.copyInto(target)
    }

    override fun size(data: ByteArray): IntArray? {
        val input = ImageIO.createImageInputStream(ByteArrayInputStream(data))
        val reader = ImageIO.getImageReaders(input).asSequence().firstOrNull() ?: return null
        reader.input = input
        val type = when (reader.formatName.lowercase()) {
            "jpeg", "jpg" -> 1
            "png" -> 2
            "gif" -> 4
            else -> 0
        }
        return intArrayOf(reader.getWidth(0), reader.getHeight(0), type)
    }

    override fun decode(data: ByteArray, width: Int, height: Int, pixels: IntArray): Boolean {
        val image = ImageIO.read(ByteArrayInputStream(data))
        draw(pixels, width, height, floatArrayOf(1f, 0f, 0f, 1f, 0f, 0f), intArrayOf(0, 0, width, height)) {
            it.drawImage(image, 0, 0, width, height, null)
        }
        return !image.colorModel.hasAlpha()
    }

    override fun encode(pixels: IntArray, width: Int, height: Int, format: Int, quality: Int): ByteArray {
        val opaque = pixels.all { it ushr 24 == 0xff }
        val jpeg = format == Platform.Graphics.JPEG || format == Platform.Graphics.WEBP && opaque
        val image = BufferedImage(width, height, if (jpeg) BufferedImage.TYPE_INT_RGB else BufferedImage.TYPE_INT_ARGB)
        image.createGraphics().apply { drawImage(picture(pixels, width, height), 0, 0, null) }.dispose()
        return ByteArrayOutputStream().also { ImageIO.write(image, if (jpeg) "jpg" else "png", it) }.toByteArray()
    }

    override fun drawImage(
        target: IntArray, width: Int, height: Int, matrix: FloatArray, clip: IntArray,
        source: IntArray, sourceWidth: Int, sourceHeight: Int, from: FloatArray, to: FloatArray, alpha: Int, smooth: Boolean,
    ) = draw(target, width, height, matrix, clip) { graphics ->
        if (alpha < 255) graphics.composite = AlphaComposite.getInstance(AlphaComposite.SRC_OVER, alpha / 255f)
        if (smooth) graphics.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR)
        graphics.clip(java.awt.geom.Rectangle2D.Float(to[0], to[1], to[2] - to[0], to[3] - to[1]))
        val across = (to[2] - to[0]) / (from[2] - from[0])
        val down = (to[3] - to[1]) / (from[3] - from[1])
        val place = AffineTransform(across, 0f, 0f, down, to[0] - from[0] * across, to[1] - from[1] * down)
        graphics.drawImage(picture(source, sourceWidth, sourceHeight), place, null)
    }

    private fun Graphics2D.use(pen: Pen) {
        color = Color(pen.color(), true)
        stroke = BasicStroke(maxOf(pen.width(), 0f), pen.cap(), pen.join(), maxOf(pen.miter(), 1f))
        if (pen.smooth()) setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON)
    }

    override fun drawPath(target: IntArray, width: Int, height: Int, matrix: FloatArray, clip: IntArray, path: FloatArray, pen: Pen) =
        draw(target, width, height, matrix, clip) { graphics ->
            val shape = Path2D.Float()
            var at = 0
            while (at < path.size) {
                when (path[at].toInt()) {
                    0 -> shape.moveTo(path[at + 1], path[at + 2]).also { at += 3 }
                    1 -> shape.lineTo(path[at + 1], path[at + 2]).also { at += 3 }
                    2 -> shape.quadTo(path[at + 1], path[at + 2], path[at + 3], path[at + 4]).also { at += 5 }
                    3 -> shape.curveTo(path[at + 1], path[at + 2], path[at + 3], path[at + 4], path[at + 5], path[at + 6]).also { at += 7 }
                    else -> shape.closePath().also { at += 1 }
                }
            }
            graphics.use(pen)
            if (pen.style() != 1) graphics.fill(shape)
            if (pen.style() != 0) graphics.draw(shape)
        }

    private fun Font.awt(): AwtFont {
        val style = (if (bold()) AwtFont.BOLD else 0) or (if (italic()) AwtFont.ITALIC else 0)
        val base = file()?.let { AwtFont.createFont(AwtFont.TRUETYPE_FONT, java.io.File(it)) } ?: AwtFont(family() ?: "SansSerif", style, 1)
        return base.deriveFont(style, size())
    }

    private val context = FontRenderContext(null, true, true)

    override fun drawText(
        target: IntArray, width: Int, height: Int, matrix: FloatArray, clip: IntArray,
        text: String, x: Float, y: Float, font: Font, pen: Pen,
    ) = draw(target, width, height, matrix, clip) { graphics ->
        val shape = font.awt().createGlyphVector(context, text).getOutline(x, y)
        graphics.use(pen)
        if (pen.style() != 1) graphics.fill(shape)
        if (pen.style() != 0) graphics.draw(shape)
    }

    override fun advances(text: String, font: Font): FloatArray {
        val awt = font.awt()
        return FloatArray(text.length) { awt.getStringBounds(text, it, it + 1, context).width.toFloat() + font.spacing() * font.size() }
    }

    override fun metrics(font: Font): FloatArray =
        font.awt().getLineMetrics("Hg", context).let { floatArrayOf(it.ascent, it.descent, it.leading) }

    override fun hasGlyph(text: String, font: Font): Boolean = font.awt().canDisplayUpTo(text) == -1
}
