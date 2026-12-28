//
//  WDGoldenDump.inc
//  Inkpad
//
//  This Source Code Form is subject to the terms of the Mozilla Public
//  License, v. 2.0. If a copy of the MPL was not distributed with this
//  file, You can obtain one at http://mozilla.org/MPL/2.0/.
//
//  Debug-only hook used by the Swift rewrite. When the app is launched with
//  INKPAD_DUMP_GOLDENS=<dir> it writes reference documents, renders and
//  summaries to that directory and exits. INKPAD_SAMPLES_DIR points at the
//  sample documents to include.
//
//  Included from WDAppDelegate.m so that no project file entry is needed.
//

#import "WDDrawing.h"
#import "WDLayer.h"
#import "WDPath.h"
#import "WDCompoundPath.h"
#import "WDGroup.h"
#import "WDText.h"
#import "WDTextPath.h"
#import "WDImage.h"
#import "WDShadow.h"
#import "WDStrokeStyle.h"
#import "WDGradient.h"
#import "WDGradientStop.h"
#import "WDFillTransform.h"
#import "WDBezierNode.h"

static WDColor *WDGDColor(CGFloat r, CGFloat g, CGFloat b, CGFloat a)
{
    return [WDColor colorWithRed:r green:g blue:b alpha:a];
}

static WDStrokeStyle *WDGDStroke(float width, CGLineCap cap, CGLineJoin join, WDColor *color, NSArray *dash, NSString *start, NSString *end)
{
    return [WDStrokeStyle strokeStyleWithWidth:width cap:cap join:join color:color dashPattern:dash ?: @[]
                                    startArrow:start ?: @"" endArrow:end ?: @""];
}

static WDPath *WDGDRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h)
{
    return [WDPath pathWithRect:CGRectMake(x, y, w, h)];
}

static WDPath *WDGDOval(CGFloat x, CGFloat y, CGFloat w, CGFloat h)
{
    return [WDPath pathWithOvalInRect:CGRectMake(x, y, w, h)];
}

static WDPath *WDGDLine(CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2)
{
    return [WDPath pathWithStart:CGPointMake(x1, y1) end:CGPointMake(x2, y2)];
}

static WDPath *WDGDFill(WDPath *path, id fill)
{
    path.fill = fill;
    return path;
}

static WDGradient *WDGDGradient(WDGradientType type)
{
    return [WDGradient gradientWithType:type stops:@[[WDGradientStop stopWithColor:WDGDColor(1, 0, 0, 1) andRatio:0],
                                                    [WDGradientStop stopWithColor:WDGDColor(1, 1, 0, 1) andRatio:0.5f],
                                                    [WDGradientStop stopWithColor:WDGDColor(0, 0, 1, 0.5f) andRatio:1]]];
}

static UIImage *WDGDImage(void)
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(64, 48), YES, 1);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetRGBFillColor(ctx, 0.1, 0.6, 0.3, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, 64, 48));
    CGContextSetRGBFillColor(ctx, 0.9, 0.2, 0.1, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, 32, 24));
    CGContextSetRGBFillColor(ctx, 0.1, 0.2, 0.9, 1);
    CGContextFillEllipseInRect(ctx, CGRectMake(32, 16, 28, 28));
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

static WDDrawing *WDGDNewDrawing(void)
{
    return [[WDDrawing alloc] initWithSize:CGSizeMake(400, 400) andUnits:@"Points"];
}

static void WDGDAdd(WDDrawing *drawing, NSArray *elements)
{
    for (WDElement *element in elements) {
        [drawing.activeLayer addObject:element];
    }
}

static NSDictionary *WDGDSyntheticDrawings(void)
{
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    WDColor *black = [WDColor blackColor];

    // basic shapes
    {
        WDDrawing *d = WDGDNewDrawing();
        WDPath *a = WDGDFill(WDGDRect(20, 20, 120, 90), WDGDColor(0.9, 0.3, 0.2, 1));
        a.strokeStyle = WDGDStroke(6, kCGLineCapButt, kCGLineJoinMiter, black, nil, nil, nil);
        WDPath *b = WDGDFill([WDPath pathWithRoundedRect:CGRectMake(180, 20, 180, 100) cornerRadius:24], WDGDColor(0.2, 0.5, 0.9, 1));
        WDPath *c = WDGDFill(WDGDOval(30, 150, 160, 120), WDGDColor(0.2, 0.8, 0.4, 0.6));
        c.strokeStyle = WDGDStroke(10, kCGLineCapRound, kCGLineJoinRound, WDGDColor(0.1, 0.1, 0.4, 1), nil, nil, nil);
        WDPath *line = WDGDLine(220, 160, 370, 280);
        line.strokeStyle = WDGDStroke(14, kCGLineCapSquare, kCGLineJoinBevel, black, nil, nil, nil);
        WDGDAdd(d, @[a, b, c, line]);
        result[@"shapes"] = d;
    }

    // dashes
    {
        WDDrawing *d = WDGDNewDrawing();
        NSArray *patterns = @[@[@8, @4], @[@20, @8, @4, @8], @[@1, @6]];
        for (int i = 0; i < 3; i++) {
            WDPath *line = WDGDLine(30, 50 + i * 60, 370, 50 + i * 60);
            line.strokeStyle = WDGDStroke(8, i == 2 ? kCGLineCapRound : kCGLineCapButt, kCGLineJoinMiter, black, patterns[i], nil, nil);
            WDGDAdd(d, @[line]);
        }
        WDPath *oval = WDGDOval(80, 230, 240, 140);
        oval.strokeStyle = WDGDStroke(5, kCGLineCapButt, kCGLineJoinMiter, black, @[@12, @6], nil, nil);
        WDGDAdd(d, @[oval]);
        result[@"dashes"] = d;
    }

    // arrowheads
    {
        WDDrawing *d = WDGDNewDrawing();
        NSArray *arrows = @[@"arrow1", @"arrow2", @"arrow3", @"open circle", @"closed circle", @"open square",
                            @"closed square", @"T shape", @"open diamond", @"closed diamond"];
        for (int i = 0; i < arrows.count; i++) {
            WDPath *line = WDGDLine(60, 25 + i * 37, 340, 25 + i * 37);
            line.strokeStyle = WDGDStroke(4, i % 2 ? kCGLineCapRound : kCGLineCapButt, kCGLineJoinMiter, WDGDColor(0, 0.2, 0.5, 1), nil, arrows[i], arrows[i]);
            WDGDAdd(d, @[line]);
        }
        result[@"arrowheads"] = d;
    }

    // gradients
    for (int type = 0; type < 2; type++) {
        WDDrawing *d = WDGDNewDrawing();
        WDPath *a = WDGDFill(WDGDRect(20, 20, 360, 160), WDGDGradient((WDGradientType) type));
        a.fillTransform = [WDFillTransform fillTransformWithRect:CGRectMake(20, 20, 360, 160) centered:type == 1];
        WDPath *b = WDGDFill(WDGDOval(60, 200, 280, 180), WDGDGradient((WDGradientType) type));
        CGAffineTransform tx = CGAffineTransformMakeRotation(0.3);
        b.fillTransform = [[WDFillTransform alloc] initWithTransform:tx start:CGPointMake(180, 180) end:CGPointMake(380, 260)];
        WDGDAdd(d, @[a, b]);
        result[type == 0 ? @"gradient_linear" : @"gradient_radial"] = d;
    }

    // mask
    {
        WDDrawing *d = WDGDNewDrawing();
        WDPath *mask = WDGDFill(WDGDOval(60, 60, 280, 280), WDGDColor(0.95, 0.95, 0.8, 1));
        mask.strokeStyle = WDGDStroke(6, kCGLineCapButt, kCGLineJoinMiter, black, nil, nil, nil);
        NSMutableArray *inner = [NSMutableArray array];
        for (int i = 0; i < 8; i++) {
            [inner addObject:WDGDFill(WDGDRect(20 + i * 48, 0, 24, 400), WDGDColor(0.8, 0.2, 0.5, 1))];
        }
        mask.maskedElements = inner;
        WDGDAdd(d, @[mask]);
        result[@"mask"] = d;
    }

    // compound paths, both fill rules
    {
        WDDrawing *d = WDGDNewDrawing();
        for (int rule = 0; rule < 2; rule++) {
            WDCompoundPath *compound = [[WDCompoundPath alloc] init];
            CGFloat x = 20 + rule * 190;
            compound.subpaths = [@[WDGDOval(x, 100, 170, 170), WDGDOval(x + 40, 140, 90, 90)] mutableCopy];
            compound.fill = WDGDColor(0.3, 0.3, 0.8, 1);
            compound.strokeStyle = WDGDStroke(4, kCGLineCapButt, kCGLineJoinMiter, black, nil, nil, nil);
            compound.fillRule = (WDFillRule) rule;
            WDGDAdd(d, @[compound]);
        }
        result[@"compound"] = d;
    }

    // text box
    {
        WDDrawing *d = WDGDNewDrawing();
        NSTextAlignment alignments[] = {NSTextAlignmentLeft, NSTextAlignmentCenter, NSTextAlignmentRight};
        for (int i = 0; i < 3; i++) {
            WDText *text = [[WDText alloc] init];
            [text setTextQuiet:@"Sphinx of black quartz, judge my vow. Inkpad."];
            [text setFontNameQuiet:@"Helvetica"];
            [text setFontSizeQuiet:28];
            [text setWidthQuiet:300];
            text.alignment = alignments[i];
            text.transform = CGAffineTransformMakeTranslation(50, 30 + i * 100);
            text.fill = WDGDColor(0.05, 0.05, 0.05, 1);
            WDGDAdd(d, @[text]);
        }
        WDText *fancy = [[WDText alloc] init];
        [fancy setTextQuiet:@"Gradient"];
        [fancy setFontNameQuiet:@"Helvetica-Bold"];
        [fancy setFontSizeQuiet:64];
        [fancy setWidthQuiet:360];
        fancy.transform = CGAffineTransformMakeTranslation(20, 320);
        fancy.fill = WDGDGradient(kWDLinearGradient);
        fancy.fillTransform = [WDFillTransform fillTransformWithRect:CGRectMake(20, 320, 300, 70) centered:NO];
        fancy.strokeStyle = WDGDStroke(1.5f, kCGLineCapRound, kCGLineJoinRound, black, nil, nil, nil);
        WDGDAdd(d, @[fancy]);
        result[@"text"] = d;
    }

    // text on a path
    {
        WDDrawing *d = WDGDNewDrawing();
        WDTextPath *path = [WDTextPath textPathWithPath:WDGDOval(60, 60, 280, 280)];
        path.fontName = @"Helvetica";
        path.fontSize = 32;
        path.text = @"Text flowing around an oval path in Inkpad";
        path.startOffset = 20;
        path.fill = WDGDColor(0.1, 0.1, 0.1, 1);
        path.strokeStyle = nil;
        WDGDAdd(d, @[path]);
        result[@"textpath"] = d;
    }

    // image
    {
        WDDrawing *d = WDGDNewDrawing();
        WDImage *image = [WDImage imageWithUIImage:WDGDImage() inDrawing:d];
        image.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(40, 40), 5, 5);
        WDImage *rotated = [WDImage imageWithUIImage:WDGDImage() inDrawing:d];
        rotated.transform = CGAffineTransformRotate(CGAffineTransformScale(CGAffineTransformMakeTranslation(220, 250), 2, 2), 0.5);
        rotated.opacity = 0.7f;
        WDGDAdd(d, @[image, rotated]);
        result[@"image"] = d;
    }

    // blend modes
    {
        WDDrawing *d = WDGDNewDrawing();
        WDPath *background = WDGDFill(WDGDRect(0, 0, 400, 400), WDGDGradient(kWDLinearGradient));
        background.fillTransform = [WDFillTransform fillTransformWithRect:CGRectMake(0, 0, 400, 400) centered:NO];
        WDGDAdd(d, @[background]);
        for (int mode = 0; mode <= kCGBlendModeLuminosity; mode++) {
            WDPath *dot = WDGDFill(WDGDOval(20 + (mode % 4) * 95, 20 + (mode / 4) * 95, 80, 80), WDGDColor(0.4, 0.7, 0.6, 1));
            dot.blendMode = (CGBlendMode) mode;
            WDGDAdd(d, @[dot]);
        }
        result[@"blendmodes"] = d;
    }

    // shadows
    {
        WDDrawing *d = WDGDNewDrawing();
        WDPath *a = WDGDFill(WDGDRect(40, 40, 130, 130), WDGDColor(0.9, 0.7, 0.1, 1));
        a.shadow = [WDShadow shadowWithColor:WDGDColor(0, 0, 0, 0.6f) radius:8 offset:14 angle:(float)(M_PI / 4)];
        WDPath *b = WDGDFill(WDGDOval(220, 40, 130, 130), WDGDColor(0.2, 0.6, 0.9, 1));
        b.strokeStyle = WDGDStroke(8, kCGLineCapButt, kCGLineJoinMiter, black, nil, nil, nil);
        b.shadow = [WDShadow shadowWithColor:WDGDColor(0.5, 0, 0.5, 0.8f) radius:0 offset:20 angle:(float)M_PI];
        WDPath *c = WDGDFill(WDGDRect(60, 230, 280, 110), WDGDGradient(kWDLinearGradient));
        c.fillTransform = [WDFillTransform fillTransformWithRect:CGRectMake(60, 230, 280, 110) centered:NO];
        c.shadow = [WDShadow shadowWithColor:WDGDColor(0, 0, 0, 0.5f) radius:12 offset:10 angle:(float)(-M_PI / 3)];
        WDGDAdd(d, @[a, b, c]);
        result[@"shadows"] = d;
    }

    // layers: opacity, hidden, locked
    {
        WDDrawing *d = WDGDNewDrawing();
        WDGDAdd(d, @[WDGDFill(WDGDRect(40, 40, 200, 200), WDGDColor(1, 0, 0, 1))]);

        WDLayer *faded = [WDLayer layer];
        faded.name = @"Faded";
        [d addLayer:faded];
        [faded addObject:WDGDFill(WDGDRect(140, 140, 200, 200), WDGDColor(0, 0, 1, 1))];
        [faded addObject:WDGDFill(WDGDOval(100, 100, 120, 120), WDGDColor(0, 1, 0, 1))];
        faded.opacity = 0.5f;

        WDLayer *hidden = [WDLayer layer];
        hidden.name = @"Hidden";
        [d addLayer:hidden];
        [hidden addObject:WDGDFill(WDGDRect(0, 0, 400, 400), [WDColor blackColor])];
        hidden.visible = NO;

        WDLayer *locked = [WDLayer layer];
        locked.name = @"Locked";
        [d addLayer:locked];
        [locked addObject:WDGDFill(WDGDRect(300, 20, 70, 70), [WDColor blackColor])];
        locked.locked = YES;
        result[@"layers"] = d;
    }

    // nested groups with opacity and shadow
    {
        WDDrawing *d = WDGDNewDrawing();
        WDGroup *inner = [[WDGroup alloc] init];
        inner.elements = [@[WDGDFill(WDGDRect(60, 60, 120, 120), WDGDColor(1, 0, 0, 1)),
                            WDGDFill(WDGDRect(120, 120, 120, 120), WDGDColor(0, 1, 0, 1))] mutableCopy];
        inner.opacity = 0.6f;
        WDGroup *outer = [[WDGroup alloc] init];
        WDPath *third = WDGDFill(WDGDOval(180, 180, 160, 160), WDGDColor(0, 0, 1, 1));
        third.opacity = 0.8f;
        outer.elements = [@[inner, third] mutableCopy];
        outer.shadow = [WDShadow shadowWithColor:WDGDColor(0, 0, 0, 0.5f) radius:6 offset:12 angle:1.0f];
        WDGDAdd(d, @[outer]);
        result[@"groups"] = d;
    }

    return result;
}

static NSString *WDGDRectString(CGRect rect)
{
    if (CGRectIsNull(rect)) {
        return @"null";
    }
    return [NSString stringWithFormat:@"%.4f %.4f %.4f %.4f", rect.origin.x, rect.origin.y, rect.size.width, rect.size.height];
}

static NSDictionary *WDGDElementSummary(WDElement *element)
{
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[@"class"] = NSStringFromClass(element.class);
    info[@"bounds"] = WDGDRectString(element.bounds);
    if ([element isKindOfClass:[WDGroup class]]) {
        NSMutableArray *children = [NSMutableArray array];
        for (WDElement *child in ((WDGroup *) element).elements) {
            [children addObject:WDGDElementSummary(child)];
        }
        info[@"children"] = children;
    }
    return info;
}

static void WDGDDump(WDDrawing *drawing, NSData *archive, NSString *name, NSString *dir)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];

    [archive writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".inkpad"]] atomically:YES];

    CGSize dims = drawing.dimensions;
    CGFloat scale = MIN(2.0, 1200.0 / MAX(dims.width, dims.height));
    CGSize pixels = CGSizeMake(round(dims.width * scale), round(dims.height * scale));

    NSTimeInterval best = DBL_MAX;
    UIImage *image = nil;
    for (int pass = 0; pass < 3; pass++) {
        @autoreleasepool {
            NSDate *start = [NSDate date];
            UIGraphicsBeginImageContextWithOptions(pixels, YES, 1);
            CGContextRef ctx = UIGraphicsGetCurrentContext();
            CGContextSetGrayFillColor(ctx, 1, 1);
            CGContextFillRect(ctx, CGRectMake(0, 0, pixels.width, pixels.height));
            CGContextScaleCTM(ctx, scale, scale);
            [drawing renderInContext:ctx clipRect:drawing.bounds metaData:WDRenderingMetaDataMake(scale, WDRenderDefault)];
            image = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
            best = MIN(best, -[start timeIntervalSinceNow]);
        }
    }
    [UIImagePNGRepresentation(image) writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
    [[drawing SVGRepresentation] writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".svg"]] atomically:YES];
    [[drawing PDFRepresentation] writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".pdf"]] atomically:YES];

    NSMutableArray *layers = [NSMutableArray array];
    for (WDLayer *layer in drawing.layers) {
        NSMutableArray *elements = [NSMutableArray array];
        for (WDElement *element in layer.elements) {
            [elements addObject:WDGDElementSummary(element)];
        }
        [layers addObject:@{@"name": layer.name ?: @"", @"visible": @(layer.visible), @"locked": @(layer.locked),
                            @"opacity": @(layer.opacity), @"elements": elements}];
    }

    NSDictionary *summary = @{@"width": @(dims.width), @"height": @(dims.height), @"scale": @(scale),
                              @"elementCount": @(drawing.allElements.count), @"layers": layers,
                              @"renderMilliseconds": @(best * 1000)};
    NSData *json = [NSJSONSerialization dataWithJSONObject:summary options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:NULL];
    [json writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".json"]] atomically:YES];
    NSLog(@"golden: %@", name);
}

static void WDDumpGoldens(NSString *outDir, NSString *samplesDir)
{
    for (NSString *file in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:samplesDir error:NULL]) {
        if (![file.pathExtension isEqualToString:@"inkpad"]) {
            continue;
        }
        NSData *data = [NSData dataWithContentsOfFile:[samplesDir stringByAppendingPathComponent:file]];
        NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingWithData:data];
        WDDrawing *drawing = [unarchiver decodeObjectForKey:WDDrawingKey];
        [unarchiver finishDecoding];
        [drawing.layers makeObjectsPerformSelector:@selector(awakeFromEncoding)];

        NSString *name = [[file stringByDeletingPathExtension] lowercaseString];
        name = [name stringByReplacingOccurrencesOfString:@" " withString:@"_"];
        WDGDDump(drawing, data, [@"sample_" stringByAppendingString:name], outDir);
    }

    [WDGDSyntheticDrawings() enumerateKeysAndObjectsUsingBlock:^(NSString *name, WDDrawing *drawing, BOOL *stop) {
        WDGDDump(drawing, [drawing inkpadRepresentation], name, outDir);
    }];
}
