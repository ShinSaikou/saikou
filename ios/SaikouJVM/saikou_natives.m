// What the engine asks of the phone besides the network: images, drawing, text and scripts. The
// signatures are the ones com.shinsaikou.engine.Bridge declares, and what the numbers mean is
// written down in com.shinsaikou.engine.Platform.
//
// Pixels cross as Java int arrays of premultiplied ARGB. Drawing works on the array itself, between
// GetPrimitiveArrayCritical and its release, so nothing in between may call Java or wait. Decoding
// and encoding take long, so they work on a copy.
#import "saikou_natives.h"

#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <JavaScriptCore/JavaScriptCore.h>

static const CGBitmapInfo premultiplied = (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host;
static const CGBitmapInfo without_alpha = (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Host;

static CGColorSpaceRef colours(void) {
    static CGColorSpaceRef space;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); });
    return space;
}

static NSData *data_from(JNIEnv *env, jbyteArray array) {
    NSUInteger length = (NSUInteger)(*env)->GetArrayLength(env, array);
    NSMutableData *data = [NSMutableData dataWithLength:length];
    (*env)->GetByteArrayRegion(env, array, 0, (jsize)length, data.mutableBytes);
    return data;
}

static NSString *string_from(JNIEnv *env, jstring text) {
    if (!text) return nil;
    const jchar *characters = (*env)->GetStringChars(env, text, NULL);
    if (!characters) return nil;
    NSString *copy = [NSString stringWithCharacters:characters length:(NSUInteger)(*env)->GetStringLength(env, text)];
    (*env)->ReleaseStringChars(env, text, characters);
    return copy;
}

static jstring string_to(JNIEnv *env, NSString *text) {
    NSUInteger length = text.length;
    unichar *characters = malloc((length ? length : 1) * sizeof(unichar));
    if (!characters) return NULL;
    [text getCharacters:characters range:NSMakeRange(0, length)];
    jstring made = (*env)->NewString(env, characters, (jsize)length);
    free(characters);
    return made;
}

static jfloatArray floats_to(JNIEnv *env, const jfloat *values, jsize count) {
    jfloatArray array = (*env)->NewFloatArray(env, count);
    if (array) (*env)->SetFloatArrayRegion(env, array, 0, count, values);
    return array;
}

// --- images ----------------------------------------------------------------------------------

// The index of an image's type in Platform.Graphics.TYPES.
static jint type_index(CFStringRef type) {
    static NSDictionary<NSString *, NSNumber *> *types;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        types = @{
            @"public.jpeg": @1, @"public.png": @2, @"org.webmproject.webp": @3, @"com.compuserve.gif": @4,
            @"public.avif": @5, @"public.avis": @5, @"public.heic": @6, @"public.heif": @6, @"public.heics": @6,
            @"public.jpeg-xl": @7,
        };
    });
    return type ? types[(__bridge NSString *)type].intValue : 0;
}

static jintArray JNICALL image_size(JNIEnv *env, jclass cls, jbyteArray bytes) {
    @autoreleasepool {
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data_from(env, bytes), NULL);
        if (!source) return NULL;
        NSDictionary *found = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
        jint size[] = {
            [found[(__bridge NSString *)kCGImagePropertyPixelWidth] intValue],
            [found[(__bridge NSString *)kCGImagePropertyPixelHeight] intValue],
            type_index(CGImageSourceGetType(source)),
        };
        CFRelease(source);
        if (size[0] <= 0 || size[1] <= 0) return NULL;
        jintArray array = (*env)->NewIntArray(env, 3);
        if (array) (*env)->SetIntArrayRegion(env, array, 0, 3, size);
        return array;
    }
}

static jint JNICALL image_decode(JNIEnv *env, jclass cls, jbyteArray bytes, jint width, jint height, jintArray pixels) {
    @autoreleasepool {
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data_from(env, bytes), NULL);
        if (!source) return -1;
        CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
        CFRelease(source);
        if (!image) return -1;
        size_t count = (size_t)width * (size_t)height;
        uint32_t *copy = calloc(count, sizeof *copy);
        CGContextRef context = copy ? CGBitmapContextCreate(copy, (size_t)width, (size_t)height, 8, (size_t)width * 4, colours(), premultiplied) : NULL;
        jint opaque = -1;
        if (context) {
            CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
            CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
            CGContextRelease(context);
            // Asked of the pixels: many a PNG has an alpha channel and never uses it.
            uint32_t all = 0xff000000;
            for (size_t i = 0; i < count; i++) all &= copy[i];
            opaque = all == 0xff000000;
            (*env)->SetIntArrayRegion(env, pixels, 0, (jsize)count, (const jint *)copy);
        }
        CGImageRelease(image);
        free(copy);
        return opaque;
    }
}

static void free_pixels(void *info, const void *data, size_t size) {
    free((void *)data);
}

static jbyteArray JNICALL image_encode(JNIEnv *env, jclass cls, jintArray pixels, jint width, jint height, jint format, jint quality) {
    @autoreleasepool {
        size_t count = (size_t)width * (size_t)height;
        uint32_t *copy = malloc((count ? count : 1) * sizeof *copy);
        if (!copy) return NULL;
        (*env)->GetIntArrayRegion(env, pixels, 0, (jsize)count, (jint *)copy);
        BOOL jpeg = format == 0;
        if (format == 2) {
            // The phone reads WebP and can't write it.
            uint32_t all = 0xff000000;
            for (size_t i = 0; i < count; i++) all &= copy[i];
            jpeg = all == 0xff000000;
        }
        CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, copy, count * 4, free_pixels);
        CGImageRef image = CGImageCreate((size_t)width, (size_t)height, 8, 32, (size_t)width * 4, colours(),
                                         jpeg ? without_alpha : premultiplied, provider, NULL, false, kCGRenderingIntentDefault);
        CGDataProviderRelease(provider);
        if (!image) return NULL;
        NSMutableData *data = [NSMutableData data];
        CGImageDestinationRef out = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
                                                                     jpeg ? CFSTR("public.jpeg") : CFSTR("public.png"), 1, NULL);
        BOOL written = NO;
        if (out) {
            NSDictionary *options = jpeg ? @{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @(quality / 100.0)} : @{};
            CGImageDestinationAddImage(out, image, (__bridge CFDictionaryRef)options);
            written = CGImageDestinationFinalize(out);
            CFRelease(out);
        }
        CGImageRelease(image);
        if (!written || data.length > INT32_MAX) return NULL;
        jbyteArray array = (*env)->NewByteArray(env, (jsize)data.length);
        if (array) (*env)->SetByteArrayRegion(env, array, 0, (jsize)data.length, data.bytes);
        return array;
    }
}

// --- drawing ---------------------------------------------------------------------------------

typedef struct { jfloat style, width, cap, join, miter, smooth; } pen;

static void set_pen(CGContextRef context, jint argb, pen pen) {
    CGFloat colour[] = {
        ((argb >> 16) & 0xff) / 255.0, ((argb >> 8) & 0xff) / 255.0, (argb & 0xff) / 255.0, ((argb >> 24) & 0xff) / 255.0,
    };
    CGContextSetFillColorSpace(context, colours());
    CGContextSetStrokeColorSpace(context, colours());
    CGContextSetFillColor(context, colour);
    CGContextSetStrokeColor(context, colour);
    CGContextSetShouldAntialias(context, pen.smooth != 0);
    // Zero is Android's word for the thinnest line there is.
    CGContextSetLineWidth(context, pen.width > 0 ? pen.width : 1);
    CGContextSetLineCap(context, (CGLineCap)pen.cap);
    CGContextSetLineJoin(context, (CGLineJoin)pen.join);
    CGContextSetMiterLimit(context, pen.miter);
}

static CGPathDrawingMode mode(pen pen) {
    return pen.style == 0 ? kCGPathFill : pen.style == 1 ? kCGPathStroke : kCGPathFillStroke;
}

// A context over `pixels` with y pointing down, clipped and moved as the canvas is.
static CGContextRef open_canvas(void *pixels, jint width, jint height, const jfloat *m, const jint *clip) {
    CGContextRef context = CGBitmapContextCreate(pixels, (size_t)width, (size_t)height, 8, (size_t)width * 4, colours(), premultiplied);
    if (!context) return NULL;
    CGContextTranslateCTM(context, 0, height);
    CGContextScaleCTM(context, 1, -1);
    CGContextClipToRect(context, CGRectMake(clip[0], clip[1], clip[2] - clip[0], clip[3] - clip[1]));
    CGContextConcatCTM(context, CGAffineTransformMake(m[0], m[1], m[2], m[3], m[4], m[5]));
    return context;
}

// Runs `body` with a context over the canvas's own pixels.
static void draw(JNIEnv *env, jintArray target, jint width, jint height, jfloatArray matrix, jintArray clip,
                 void (^body)(CGContextRef context)) {
    jfloat m[6];
    jint c[4];
    (*env)->GetFloatArrayRegion(env, matrix, 0, 6, m);
    (*env)->GetIntArrayRegion(env, clip, 0, 4, c);
    void *pixels = (*env)->GetPrimitiveArrayCritical(env, target, NULL);
    if (!pixels) return;
    CGContextRef context = open_canvas(pixels, width, height, m, c);
    if (context) {
        body(context);
        CGContextRelease(context);
    }
    (*env)->ReleasePrimitiveArrayCritical(env, target, pixels, 0);
}

static void JNICALL draw_image(JNIEnv *env, jclass cls, jintArray target, jint width, jint height, jfloatArray matrix, jintArray clip,
                               jintArray source, jint source_width, jint source_height, jfloatArray from, jfloatArray to, jint alpha,
                               jboolean smooth) {
    @autoreleasepool {
        jfloat f[4], t[4];
        (*env)->GetFloatArrayRegion(env, from, 0, 4, f);
        (*env)->GetFloatArrayRegion(env, to, 0, 4, t);
        CGRect cut = CGRectMake(f[0], f[1], f[2] - f[0], f[3] - f[1]);
        CGRect place = CGRectMake(0, 0, t[2] - t[0], t[3] - t[1]);
        CGFloat x = t[0], y = t[3];
        draw(env, target, width, height, matrix, clip, ^(CGContextRef context) {
            void *pixels = (*env)->GetPrimitiveArrayCritical(env, source, NULL);
            if (!pixels) return;
            CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, pixels, (size_t)source_width * (size_t)source_height * 4, NULL);
            CGImageRef whole = CGImageCreate((size_t)source_width, (size_t)source_height, 8, 32, (size_t)source_width * 4, colours(),
                                             premultiplied, provider, NULL, smooth, kCGRenderingIntentDefault);
            CGImageRef part = whole ? CGImageCreateWithImageInRect(whole, cut) : NULL;
            if (part) {
                CGContextSetAlpha(context, alpha / 255.0);
                CGContextSetInterpolationQuality(context, smooth ? kCGInterpolationHigh : kCGInterpolationNone);
                // Tiles laid side by side would show a seam with soft edges.
                CGContextSetShouldAntialias(context, false);
                // An image is drawn upwards from its lower left corner.
                CGContextTranslateCTM(context, x, y);
                CGContextScaleCTM(context, 1, -1);
                CGContextDrawImage(context, place, part);
            }
            CGImageRelease(part);
            CGImageRelease(whole);
            CGDataProviderRelease(provider);
            (*env)->ReleasePrimitiveArrayCritical(env, source, pixels, JNI_ABORT);
        });
    }
}

static void JNICALL draw_path(JNIEnv *env, jclass cls, jintArray target, jint width, jint height, jfloatArray matrix, jintArray clip,
                              jfloatArray steps, jint colour, jfloatArray pen_numbers) {
    @autoreleasepool {
        pen pen;
        (*env)->GetFloatArrayRegion(env, pen_numbers, 0, 6, (jfloat *)&pen);
        jsize count = (*env)->GetArrayLength(env, steps);
        NSMutableData *copy = [NSMutableData dataWithLength:(NSUInteger)count * sizeof(jfloat)];
        (*env)->GetFloatArrayRegion(env, steps, 0, count, copy.mutableBytes);
        const jfloat *s = copy.bytes;
        CGMutablePathRef path = CGPathCreateMutable();
        for (jsize i = 0; i < count;) {
            const jfloat *p = s + i + 1;
            switch ((int)s[i]) {
                case 0: CGPathMoveToPoint(path, NULL, p[0], p[1]); i += 3; break;
                case 1: CGPathAddLineToPoint(path, NULL, p[0], p[1]); i += 3; break;
                case 2: CGPathAddQuadCurveToPoint(path, NULL, p[0], p[1], p[2], p[3]); i += 5; break;
                case 3: CGPathAddCurveToPoint(path, NULL, p[0], p[1], p[2], p[3], p[4], p[5]); i += 7; break;
                default: CGPathCloseSubpath(path); i += 1; break;
            }
        }
        draw(env, target, width, height, matrix, clip, ^(CGContextRef context) {
            set_pen(context, colour, pen);
            CGContextAddPath(context, path);
            CGContextDrawPath(context, mode(pen));
        });
        CGPathRelease(path);
    }
}

// --- text ------------------------------------------------------------------------------------

typedef struct { jfloat size, bold, italic, spacing, widen; } font_numbers;

// A font file an extension brings along, read once.
static CGFontRef font_file(NSString *path) {
    static NSCache<NSString *, id> *fonts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ fonts = [NSCache new]; });
    id font = [fonts objectForKey:path];
    if (!font) {
        CGDataProviderRef provider = CGDataProviderCreateWithFilename(path.fileSystemRepresentation);
        if (!provider) return NULL;
        font = CFBridgingRelease(CGFontCreateWithDataProvider(provider));
        CGDataProviderRelease(provider);
        if (font) [fonts setObject:font forKey:path];
    }
    return (__bridge CGFontRef)font;
}

static CTFontRef CF_RETURNS_RETAINED make_font(NSString *file, NSString *family, font_numbers numbers) {
    CTFontRef font = NULL;
    CGFontRef own = file ? font_file(file) : NULL;
    if (own) {
        font = CTFontCreateWithGraphicsFont(own, numbers.size, NULL, NULL);
    } else {
        NSDictionary *names = @{@"serif": @"Times New Roman", @"monospace": @"Menlo", @"cursive": @"Snell Roundhand"};
        NSString *name = names[family.lowercaseString ?: @""];
        font = name ? CTFontCreateWithName((__bridge CFStringRef)name, numbers.size, NULL)
                    : CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, numbers.size, NULL);
    }
    CTFontSymbolicTraits traits = (numbers.bold != 0 ? kCTFontTraitBold : 0) | (numbers.italic != 0 ? kCTFontTraitItalic : 0);
    if (traits) {
        CTFontRef styled = CTFontCreateCopyWithSymbolicTraits(font, numbers.size, NULL, traits, traits);
        if (styled) {
            CFRelease(font);
            font = styled;
        }
    }
    return font;
}

static CTLineRef CF_RETURNS_RETAINED make_line(NSString *text, NSString *file, NSString *family, font_numbers numbers) {
    CTFontRef font = make_font(file, family, numbers);
    NSAttributedString *styled = [[NSAttributedString alloc] initWithString:text attributes:@{
        (__bridge NSString *)kCTFontAttributeName: (__bridge id)font,
        (__bridge NSString *)kCTKernAttributeName: @(numbers.spacing * numbers.size),
        // Android measures letter by letter, and a pair drawn as one would have no width of its own.
        (__bridge NSString *)kCTLigatureAttributeName: @0,
        (__bridge NSString *)kCTForegroundColorFromContextAttributeName: @YES,
    }];
    CFRelease(font);
    return CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)styled);
}

static font_numbers font_from(JNIEnv *env, jfloatArray array) {
    font_numbers numbers;
    (*env)->GetFloatArrayRegion(env, array, 0, 5, (jfloat *)&numbers);
    if (!(numbers.widen > 0)) numbers.widen = 1;
    return numbers;
}

// The outline of every letter, for text that is not simply filled.
static CGPathRef CF_RETURNS_RETAINED letter_outline(CTLineRef line) {
    CGMutablePathRef path = CGPathCreateMutable();
    for (id entry in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
        CTRunRef run = (__bridge CTRunRef)entry;
        CTFontRef font = CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
        for (CFIndex i = 0; i < CTRunGetGlyphCount(run); i++) {
            CGGlyph glyph;
            CGPoint position;
            CTRunGetGlyphs(run, CFRangeMake(i, 1), &glyph);
            CTRunGetPositions(run, CFRangeMake(i, 1), &position);
            CGAffineTransform place = CGAffineTransformMakeTranslation(position.x, position.y);
            CGPathRef letter = CTFontCreatePathForGlyph(font, glyph, &place);
            if (letter) CGPathAddPath(path, NULL, letter);
            CGPathRelease(letter);
        }
    }
    return path;
}

static void JNICALL draw_text(JNIEnv *env, jclass cls, jintArray target, jint width, jint height, jfloatArray matrix, jintArray clip,
                              jstring text, jfloat x, jfloat y, jstring file, jstring family, jfloatArray font, jint colour,
                              jfloatArray pen_numbers) {
    @autoreleasepool {
        pen pen;
        (*env)->GetFloatArrayRegion(env, pen_numbers, 0, 6, (jfloat *)&pen);
        font_numbers numbers = font_from(env, font);
        CTLineRef line = make_line(string_from(env, text), string_from(env, file), string_from(env, family), numbers);
        CGPathRef letters = pen.style == 0 ? NULL : letter_outline(line);
        draw(env, target, width, height, matrix, clip, ^(CGContextRef context) {
            set_pen(context, colour, pen);
            CGContextTranslateCTM(context, x, y);
            CGContextScaleCTM(context, numbers.widen, -1);
            if (letters) {
                CGContextAddPath(context, letters);
                CGContextDrawPath(context, mode(pen));
            } else {
                CGContextSetTextMatrix(context, CGAffineTransformIdentity);
                CGContextSetTextPosition(context, 0, 0);
                CTLineDraw(line, context);
            }
        });
        CGPathRelease(letters);
        CFRelease(line);
    }
}

static jfloatArray JNICALL text_advances(JNIEnv *env, jclass cls, jstring text, jstring file, jstring family, jfloatArray font) {
    @autoreleasepool {
        jsize length = (*env)->GetStringLength(env, text);
        NSMutableData *advances = [NSMutableData dataWithLength:(NSUInteger)(length ? length : 1) * sizeof(jfloat)];
        jfloat *values = advances.mutableBytes;
        font_numbers numbers = font_from(env, font);
        CTLineRef line = make_line(string_from(env, text), string_from(env, file), string_from(env, family), numbers);
        for (id entry in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
            CTRunRef run = (__bridge CTRunRef)entry;
            for (CFIndex i = 0; i < CTRunGetGlyphCount(run); i++) {
                CGSize advance;
                CFIndex at;
                CTRunGetAdvances(run, CFRangeMake(i, 1), &advance);
                CTRunGetStringIndices(run, CFRangeMake(i, 1), &at);
                if (at >= 0 && at < length) values[at] += (jfloat)advance.width * numbers.widen;
            }
        }
        CFRelease(line);
        return floats_to(env, values, length);
    }
}

static jfloatArray JNICALL font_metrics(JNIEnv *env, jclass cls, jstring file, jstring family, jfloatArray font) {
    @autoreleasepool {
        CTFontRef made = make_font(string_from(env, file), string_from(env, family), font_from(env, font));
        jfloat values[] = {(jfloat)CTFontGetAscent(made), (jfloat)CTFontGetDescent(made), (jfloat)CTFontGetLeading(made)};
        CFRelease(made);
        return floats_to(env, values, 3);
    }
}

static BOOL draws(CTFontRef font, NSString *text) {
    NSUInteger length = text.length;
    unichar characters[length];
    CGGlyph glyphs[length];
    [text getCharacters:characters range:NSMakeRange(0, length)];
    return CTFontGetGlyphsForCharacters(font, characters, glyphs, (CFIndex)length);
}

static jboolean JNICALL has_glyph(JNIEnv *env, jclass cls, jstring text, jstring file, jstring family, jfloatArray font) {
    @autoreleasepool {
        NSString *asked = string_from(env, text);
        // One letter, as Android means it. This also bounds the arrays above.
        if (asked.length == 0 || asked.length > 16) return JNI_FALSE;
        NSString *own = string_from(env, file);
        CTFontRef made = make_font(own, string_from(env, family), font_from(env, font));
        BOOL found = draws(made, asked);
        if (!found && !own) {
            // A system font hands on what it lacks, down to one that has a box for everything.
            CTFontRef other = CTFontCreateForString(made, (__bridge CFStringRef)asked, CFRangeMake(0, (CFIndex)asked.length));
            NSString *name = CFBridgingRelease(CTFontCopyPostScriptName(other));
            found = ![name containsString:@"LastResort"] && draws(other, asked);
            CFRelease(other);
        }
        CFRelease(made);
        return found;
    }
}

// --- scripts ---------------------------------------------------------------------------------

static NSString *text_of(JSContextRef context, JSValueRef value) {
    JSStringRef text = JSValueToStringCopy(context, value, NULL);
    if (!text) return @"unknown error";
    NSString *copy = CFBridgingRelease(JSStringCopyCFString(NULL, text));
    JSStringRelease(text);
    return copy;
}

static jlong JNICALL script_open(JNIEnv *env, jclass cls) {
    @autoreleasepool {
        return (jlong)(intptr_t)JSGlobalContextCreate(NULL);
    }
}

static jstring JNICALL script_evaluate(JNIEnv *env, jclass cls, jlong handle, jstring text, jstring name) {
    @autoreleasepool {
        JSContextRef context = (JSContextRef)(intptr_t)handle;
        JSStringRef script = JSStringCreateWithCFString((__bridge CFStringRef)string_from(env, text));
        JSStringRef file = JSStringCreateWithCFString((__bridge CFStringRef)string_from(env, name));
        JSValueRef thrown = NULL;
        JSValueRef result = JSEvaluateScript(context, script, NULL, file, 1, &thrown);
        JSStringRelease(script);
        JSStringRelease(file);
        NSString *answer = @"=null";
        if (result && !thrown) {
            // Null for what JSON has no word for: undefined and functions.
            JSStringRef json = JSValueCreateJSONString(context, result, 0, &thrown);
            if (json) {
                answer = [@"=" stringByAppendingString:CFBridgingRelease(JSStringCopyCFString(NULL, json))];
                JSStringRelease(json);
            }
        }
        if (thrown) answer = [@"!" stringByAppendingString:text_of(context, thrown)];
        return string_to(env, answer);
    }
}

static void JNICALL script_close(JNIEnv *env, jclass cls, jlong handle) {
    @autoreleasepool {
        JSGlobalContextRelease((JSGlobalContextRef)(intptr_t)handle);
    }
}

// ---------------------------------------------------------------------------------------------

#define STRING "Ljava/lang/String;"
#define FONT STRING STRING "[F"
#define CANVAS "[III[F[I"

jint sk_register_natives(JNIEnv *env, jclass bridge) {
    JNINativeMethod natives[] = {
        {"imageSize", "([B)[I", (void *)image_size},
        {"imageDecode", "([BII[I)I", (void *)image_decode},
        {"imageEncode", "([IIIII)[B", (void *)image_encode},
        {"drawImage", "(" CANVAS "[III[F[FIZ)V", (void *)draw_image},
        {"drawPath", "(" CANVAS "[FI[F)V", (void *)draw_path},
        {"drawText", "(" CANVAS STRING "FF" FONT "I[F)V", (void *)draw_text},
        {"textAdvances", "(" STRING FONT ")[F", (void *)text_advances},
        {"fontMetrics", "(" FONT ")[F", (void *)font_metrics},
        {"hasGlyph", "(" STRING FONT ")Z", (void *)has_glyph},
        {"scriptOpen", "()J", (void *)script_open},
        {"scriptEvaluate", "(J" STRING STRING ")" STRING, (void *)script_evaluate},
        {"scriptClose", "(J)V", (void *)script_close},
    };
    return (*env)->RegisterNatives(env, bridge, natives, (jint)(sizeof natives / sizeof natives[0]));
}
