// Runs the steps in HATPEG_SCRIPT inside this copy of Hatpeg and prints what happened. It only touches
// its own windows, so it needs no permission.
#import <AppKit/AppKit.h>
#import <dlfcn.h>

static void say(NSString *s) { printf("%s\n", s.UTF8String); fflush(stdout); }

static NSWindow *window(void) {
    for (NSWindow *w in NSApp.windows) if ([w.title hasPrefix:@"Hatpeg"] && w.visible) return w;
    return nil;
}

static void shot(NSString *path) {
    CGImageRef (*grab)(CGRect, uint32_t, uint32_t, uint32_t) = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    NSWindow *w = window();
    CGImageRef img = grab && w ? grab(CGRectNull, kCGWindowListOptionIncludingWindow, (uint32_t)w.windowNumber, 1u | 8u) : NULL;
    if (!img) { say(@"shot: no window"); return; }
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:img];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
    say([NSString stringWithFormat:@"shot %@ %zux%zu", path.lastPathComponent, CGImageGetWidth(img), CGImageGetHeight(img)]);
    CGImageRelease(img);
}

static void key(NSString *name, NSEventModifierFlags flags) {
    NSDictionary *codes = @{ @"left": @[@123, @"\uF702"], @"right": @[@124, @"\uF703"], @"down": @[@125, @"\uF701"], @"up": @[@126, @"\uF700"],
        @"esc": @[@53, @"\x1b"], @"space": @[@49, @" "], @"enter": @[@36, @"\r"] };
    NSArray *k = codes[name] ?: @[@0, name];
    for (NSNumber *t in @[ @(NSEventTypeKeyDown), @(NSEventTypeKeyUp) ])
        [NSApp postEvent:[NSEvent keyEventWithType:t.unsignedIntegerValue location:NSZeroPoint modifierFlags:flags
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window().windowNumber context:nil characters:k[1]
            charactersIgnoringModifiers:k[1] isARepeat:NO keyCode:[k[0] unsignedShortValue]] atStart:NO];
}

static void mouse(NSEventType type, double x, double y) {
    NSWindow *w = window();
    [NSApp postEvent:[NSEvent mouseEventWithType:type location:NSMakePoint(x, w.contentView.bounds.size.height - y) modifierFlags:0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil eventNumber:0
        clickCount:type == NSEventTypeMouseMoved ? 0 : 1 pressure:1] atStart:NO];
}

static void tree(id e, int depth) {
    if (depth > 14) return;
    NSString *label = [e respondsToSelector:@selector(accessibilityLabel)] ? [e accessibilityLabel] : nil;
    id value = [e respondsToSelector:@selector(accessibilityValue)] ? [e accessibilityValue] : nil;
    NSString *title = [e respondsToSelector:@selector(accessibilityTitle)] ? [e accessibilityTitle] : nil;
    if (!label.length) label = title;
    BOOL chosen = [e respondsToSelector:@selector(isAccessibilitySelected)] && [e isAccessibilitySelected];
    if (label.length || value) say([NSString stringWithFormat:@"ax %@ \"%@\" value=\"%@\"%@", [e accessibilityRole], label ?: @"", value ?: @"", chosen ? @" SELECTED" : @""]);
    if ([e respondsToSelector:@selector(accessibilityChildren)]) for (id c in [e accessibilityChildren]) tree(c, depth + 1);
}

static void step(NSArray<NSString *> *todo, NSUInteger i) {
    if (i >= todo.count) { say(@"end"); exit(0); }
    NSString *line = todo[i];
    NSRange gap = [line rangeOfString:@" "];
    NSString *op = gap.length ? [line substringToIndex:gap.location] : line;
    NSString *arg = gap.length ? [line substringFromIndex:NSMaxRange(gap)] : @"";
    NSArray<NSString *> *xy = [arg componentsSeparatedByString:@" "];
    double wait = 0.25;
    if ([op isEqual:@"open"]) {
        // The real way in: macOS delivers the links to this app.
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"];
        task.arguments = [@[ @"-a", NSBundle.mainBundle.bundlePath ] arrayByAddingObjectsFromArray:xy];
        [task launchAndReturnError:nil];
        wait = 0.8;
    } else if ([op isEqual:@"link"]) {
        // The same event, sent by this app to itself, so several copies can run at once.
        for (NSString *url in xy) {
            NSAppleEventDescriptor *event = [NSAppleEventDescriptor appleEventWithEventClass:kInternetEventClass eventID:kAEGetURL
                targetDescriptor:NSAppleEventDescriptor.currentProcessDescriptor returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
            [event setParamDescriptor:[NSAppleEventDescriptor descriptorWithString:url] forKeyword:keyDirectObject];
            [event sendEventWithOptions:NSAppleEventSendNoReply timeout:1 error:nil];
        }
        wait = 0.4;
    } else if ([op isEqual:@"shot"]) {
        // On a locked Mac nothing is shown, so a picture has the frame before the last one. Ask for one more.
        [NSApp willChangeValueForKey:@"effectiveAppearance"];
        [NSApp didChangeValueForKey:@"effectiveAppearance"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{ shot(arg); });
        wait = 0.4;
    }
    else if ([op isEqual:@"key"]) key(arg, 0);
    else if ([op isEqual:@"cmd"]) key(arg, NSEventModifierFlagCommand);
    else if ([op isEqual:@"move"]) mouse(NSEventTypeMouseMoved, xy[0].doubleValue, xy[1].doubleValue);
    else if ([op isEqual:@"press"]) mouse(NSEventTypeLeftMouseDown, xy[0].doubleValue, xy[1].doubleValue);
    else if ([op isEqual:@"release"]) mouse(NSEventTypeLeftMouseUp, xy[0].doubleValue, xy[1].doubleValue);
    else if ([op isEqual:@"ax"]) tree(window().contentView, 0);
    else if ([op isEqual:@"wait"]) wait = arg.doubleValue;
    else if ([op isEqual:@"look"]) NSApp.appearance = [NSAppearance appearanceNamed:[arg isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    else if ([op isEqual:@"info"]) say([NSString stringWithFormat:@"%@: visible=%d key=%d size=%.0fx%.0f", arg, window() != nil, window().isKeyWindow, window().frame.size.width, window().frame.size.height]);
    else say([@"unknown step " stringByAppendingString:line]);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * 1e9)), dispatch_get_main_queue(), ^{ step(todo, i + 1); });
}

void drive_start(void) {
    NSString *script = NSProcessInfo.processInfo.environment[@"HATPEG_SCRIPT"];
    if (!script) return;
    NSArray *todo = [[script stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsSeparatedByString:@"\n"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ step(todo, 0); });
}
