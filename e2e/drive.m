// Runs the steps in PICKPROFILE_SCRIPT inside this copy of PickProfile and prints what happened. It only touches
// its own windows, so it needs no permission.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <dlfcn.h>
#import <objc/runtime.h>

static void say(NSString *s) { printf("%s\n", s.UTF8String); fflush(stdout); }

static NSString *used = @"PickProfile picker";
static NSMenu *menu;
static BOOL command;

// Someone typing in another app, and the Fn key, as `mac_host.m` would see them.
extern double (*pickprofile_since)(CGEventSourceStateID, CGEventType);
extern bool (*pickprofile_key_down)(CGEventSourceStateID, CGKeyCode);
extern CGEventFlags (*pickprofile_flags)(CGEventSourceStateID);
// A locked Mac gives no window the keyboard.
extern bool (*pickprofile_is_key)(NSWindow *);
extern void pickprofile_toggle_panel(void);
static bool is_key(NSWindow *w) { return w.visible; }
static double last_key, last_click;
static BOOL key_held, fn_held;
static double since(CGEventSourceStateID s, CGEventType t) {
    (void)s;
    return NSProcessInfo.processInfo.systemUptime - (t == kCGEventKeyDown ? last_key : last_click);
}
static bool key_down(CGEventSourceStateID s, CGKeyCode k) { (void)s; return key_held && k == 0; }
static CGEventFlags flags(CGEventSourceStateID s) { (void)s; return fn_held ? kCGEventFlagMaskSecondaryFn : 0; }

// Stand-ins for everything that would change this Mac or ask the person. They are always in place, script or not.
extern NSURL *(*pickprofile_handler)(NSString *);
extern void (*pickprofile_set_handler)(NSURL *, void (^)(void));
extern bool (*pickprofile_login)(void), (*pickprofile_change_login)(bool), (*pickprofile_set_key)(uint32_t);
extern void (*pickprofile_reveal)(NSURL *);
static void reveal(NSURL *file) { say([@"Finder shows " stringByAppendingString:file.lastPathComponent]); }
static NSURL *holder;
static NSString *answer = @"yes";
static NSPoint over = { 200, 200 };
static BOOL login;
static NSURL *plain_holder;  // http, when macOS gave only that away
static NSURL *handler(NSString *scheme) { return plain_holder && [scheme isEqual:@"http"] ? plain_holder : holder; }
static void set_handler(NSURL *app, void (^done)(void)) {
    say([NSString stringWithFormat:@"macOS is asked to use %@", app.lastPathComponent]);
    if ([answer isEqual:@"later"]) return;
    plain_holder = [answer isEqual:@"half"] ? app : nil;
    if ([answer isEqual:@"yes"]) holder = app;
    dispatch_async(dispatch_get_main_queue(), done);
}
static bool get_login(void) { return login; }
static bool set_login(bool on) { login = on; return true; }
static bool set_key(uint32_t code) { say([NSString stringWithFormat:@"shortcut key %d", (int)code]); return code != 40; }

// Slack is installed here, and its front window has this title.
extern bool (*pickprofile_title_access)(bool);
extern NSString *(*pickprofile_title)(pid_t);
extern NSArray<NSURL *> *(*pickprofile_choose)(NSOpenPanel *);
static NSString *slack_title;
static bool title_access(bool ask) { if (ask) { say(@"macOS is asked for Accessibility"); slack_title = slack_title ?: @""; } return slack_title != nil; }
static NSString *title_of(pid_t pid) { (void)pid; return slack_title; }
static NSURL *(*app_url)(id, SEL, NSString *);
static NSURL *with_slack(id space, SEL cmd, NSString *app) {
    return [app isEqual:@"com.tinyspeck.slackmacgap"] ? [NSURL fileURLWithPath:@"/Applications/Slack.app"] : app_url(space, cmd, app);
}
static NSArray<NSURL *> *folders;
static NSArray<NSURL *> *choose_folders(NSOpenPanel *open) { say([@"asks for folders in " stringByAppendingString:open.directoryURL.lastPathComponent]); return folders; }

// Where new versions come from.
extern NSString *pickprofile_releases;
extern NSURL *pickprofile_update_dir;

static NSButton *button(NSView *v, NSString *title) {
    if ([v isKindOfClass:NSButton.class] && [((NSButton *)v).title isEqual:title]) return (NSButton *)v;
    for (NSView *s in v.subviews) { NSButton *b = button(s, title); if (b) return b; }
    return nil;
}

static NSWindow *window(void) {
    for (NSWindow *w in NSApp.windows) if ([w.title isEqual:used] && w.visible) return w;
    return nil;
}

static void shot(NSString *path, NSWindow *w) {
    CGImageRef (*grab)(CGRect, uint32_t, uint32_t, uint32_t) = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    CGImageRef img = grab && w ? grab(CGRectNull, kCGWindowListOptionIncludingWindow, (uint32_t)w.windowNumber, 1u | 8u) : NULL;
    if (!img && w) {
        // An alert has no picture of its own while the Mac is locked, so it draws itself.
        NSView *all = w.contentView.superview ?: w.contentView;
        NSBitmapImageRep *own = [all bitmapImageRepForCachingDisplayInRect:all.bounds];
        [all cacheDisplayInRect:all.bounds toBitmapImageRep:own];
        [[own representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
        say([@"shot " stringByAppendingString:path.lastPathComponent]);
        return;
    }
    if (!img) { say(@"shot: no window"); return; }
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:img];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
    say([NSString stringWithFormat:@"shot %@ %zux%zu", path.lastPathComponent, CGImageGetWidth(img), CGImageGetHeight(img)]);
    CGImageRelease(img);
}

// The open menu, which is a window of its own.
static void shot_menu(NSString *path) {
    CGImageRef (*grab)(CGRect, uint32_t, uint32_t, uint32_t) = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
    if (!grab) all = nil;
    for (NSDictionary *w in all) {
        if ([w[(id)kCGWindowOwnerPID] intValue] != getpid() || [w[(id)kCGWindowLayer] intValue] != kCGPopUpMenuWindowLevel) continue;
        CGImageRef img = grab(CGRectNull, kCGWindowListOptionIncludingWindow, [w[(id)kCGWindowNumber] unsignedIntValue], 1u | 8u);
        if (!img) continue;
        if (CGImageGetWidth(img) < 50) { CGImageRelease(img); continue; }
        [[[[NSBitmapImageRep alloc] initWithCGImage:img] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
        CGImageRelease(img);
        say([@"shot " stringByAppendingString:path.lastPathComponent]);
        return;
    }
    say(@"shot: no menu");
}

// "A › B" is the line B in the submenu of A.
static void choose(NSString *path) {
    if (!menu) { say(@"menu: none open"); return; }
    NSMenu *at = menu;
    NSArray<NSString *> *names = [path componentsSeparatedByString:@" › "];
    for (NSUInteger k = 0; k < names.count; k++) {
        for (NSMenuItem *i in at.itemArray)
            say([NSString stringWithFormat:@"menu %@%@%@", i.state ? @"[x] " : @"", i.title, i.enabled ? @"" : @" (off)"]);
        NSInteger n = -1;
        for (NSMenuItem *i in at.itemArray) if (n < 0 && [i.title hasPrefix:names[k]]) n = [at indexOfItem:i];
        if (n < 0) { say(@"menu: no such line"); break; }
        if (k + 1 < names.count) at = [at itemAtIndex:n].submenu; else [at performActionForItemAtIndex:n];
    }
    [menu cancelTrackingWithoutAnimation];
}

static void key(NSString *name, NSEventModifierFlags flags) {
    NSDictionary *codes = @{ @"left": @[@123, @"\uF702"], @"right": @[@124, @"\uF703"],
        @"esc": @[@53, @"\x1b"], @"space": @[@49, @" "], @"enter": @[@36, @"\r"], @"tab": @[@48, @"\t"], @"delete": @[@51, @"\x7f"],
        @"1": @[@18, @"1"], @"2": @[@19, @"2"], @"3": @[@20, @"3"], @"4": @[@21, @"4"], @"9": @[@25, @"9"], @"c": @[@8, @"c"], @"v": @[@9, @"v"], @"q": @[@12, @"q"], @"z": @[@6, @"z"], @",": @[@43, @","] };
    NSArray *k = codes[name] ?: @[@0, name];
    for (NSNumber *t in @[ @(NSEventTypeKeyDown), @(NSEventTypeKeyUp) ])
        [NSApp postEvent:[NSEvent keyEventWithType:t.unsignedIntegerValue location:NSZeroPoint modifierFlags:flags
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window().windowNumber context:nil characters:k[1]
            charactersIgnoringModifiers:k[1] isARepeat:NO keyCode:[k[0] unsignedShortValue]] atStart:NO];
}

static void mouse(NSEventType type, double x, double y, int clicks) {
    NSWindow *w = window();
    [NSApp postEvent:[NSEvent mouseEventWithType:type location:NSMakePoint(x, w.contentView.bounds.size.height - y) modifierFlags:command ? NSEventModifierFlagCommand : 0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil eventNumber:0
        clickCount:clicks pressure:1] atStart:NO];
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

// The first thing in the window whose spoken name starts with `name`.
static id find(id e, NSString *name, int depth) {
    NSString *label = [e respondsToSelector:@selector(accessibilityLabel)] ? [e accessibilityLabel] : nil;
    if (!label.length && [e respondsToSelector:@selector(accessibilityTitle)]) label = [e accessibilityTitle];
    // "=text" finds words that are not a control.
    id says = [e respondsToSelector:@selector(accessibilityValue)] ? [e accessibilityValue] : nil;
    if ([name hasPrefix:@"="] ? [says isKindOfClass:NSString.class] && [says hasPrefix:[name substringFromIndex:1]] : [label hasPrefix:name]) return e;
    if (depth < 14 && [e respondsToSelector:@selector(accessibilityChildren)])
        for (id c in [e accessibilityChildren]) { id found = find(c, name, depth + 1); if (found) return found; }
    return nil;
}

static void click(NSString *name, int clicks) {
    id e = find(window().contentView, name, 0);
    if (!e) { say([@"nothing to click named " stringByAppendingString:name]); return; }
    NSRect r = [window() convertRectFromScreen:[e accessibilityFrame]];
    double x = NSMidX(r), y = window().contentView.bounds.size.height - NSMidY(r);
    for (int n = 1; n <= clicks; n++) { mouse(NSEventTypeLeftMouseDown, x, y, n); mouse(NSEventTypeLeftMouseUp, x, y, n); }
}

static void click_icon(void) {
    for (NSWindow *w in NSApp.windows) if ([w.className isEqual:@"NSStatusBarWindow"]) {
        NSMutableArray<NSView *> *all = [NSMutableArray arrayWithObject:w.contentView];
        for (NSUInteger i = 0; i < all.count; i++) {
            if ([all[i] isKindOfClass:NSStatusBarButton.class]) { NSStatusBarButton *b = (id)all[i]; [b sendAction:b.action to:b.target]; return; }
            [all addObjectsFromArray:all[i].subviews];
        }
    }
    say(@"no icon");
}

// The app a link comes from, for pictures. Otherwise it is this one.
static NSString *source;
static NSString *source_id(id app, SEL cmd) { (void)app; (void)cmd; return source; }

static void send_link(NSString *url) {
    NSAppleEventDescriptor *event = [NSAppleEventDescriptor appleEventWithEventClass:kInternetEventClass eventID:kAEGetURL
        targetDescriptor:NSAppleEventDescriptor.currentProcessDescriptor returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    [event setParamDescriptor:[NSAppleEventDescriptor descriptorWithString:url] forKeyword:keyDirectObject];
    [event sendEventWithOptions:NSAppleEventSendNoReply timeout:1 error:nil];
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
        for (NSString *url in xy) send_link(url);
        wait = 0.4;
    } else if ([op isEqual:@"shot"]) {
        // On a locked Mac nothing is shown, so a picture has the frame before the last one. Ask for one more.
        [NSApp willChangeValueForKey:@"effectiveAppearance"];
        [NSApp didChangeValueForKey:@"effectiveAppearance"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{ shot(arg, window()); });
        wait = 0.4;
    }
    else if ([op isEqual:@"key"]) key(arg, 0);
    else if ([op isEqual:@"click"]) click(arg, 1);
    else if ([op isEqual:@"double-click"]) click(arg, 2);
    else if ([op isEqual:@"icon"]) click_icon();
    else if ([op isEqual:@"panel"]) pickprofile_toggle_panel();
    // ⌃⌘L, and opening the app again.
    else if ([op isEqual:@"shortcut"]) {
        EventRef pressed;
        CreateEvent(NULL, kEventClassKeyboard, kEventHotKeyPressed, 0, kEventAttributeNone, &pressed);
        SendEventToEventTarget(pressed, GetApplicationEventTarget());
        ReleaseEvent(pressed);
    }
    else if ([op isEqual:@"reopen"]) [[NSAppleEventDescriptor appleEventWithEventClass:kCoreEventClass eventID:kAEReopenApplication
        targetDescriptor:NSAppleEventDescriptor.currentProcessDescriptor returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID]
        sendEventWithOptions:NSAppleEventSendNoReply timeout:1 error:nil];
    else if ([op isEqual:@"type"]) for (NSUInteger c = 0; c < arg.length; c++) key([arg substringWithRange:NSMakeRange(c, 1)], 0);
    else if ([op isEqual:@"clipboard"]) { [NSPasteboard.generalPasteboard clearContents]; [NSPasteboard.generalPasteboard setString:arg forType:NSPasteboardTypeString]; }
    else if ([op isEqual:@"use"]) used = [arg isEqual:@"setup"] ? @"Welcome to PickProfile" : [@"PickProfile " stringByAppendingString:arg];
    else if ([op isEqual:@"answer"]) answer = arg;
    else if ([op isEqual:@"away"]) holder = [NSURL fileURLWithPath:@"/Applications/Safari.app"];
    else if ([op isEqual:@"alert"]) {
        NSButton *b = button(NSApp.modalWindow.contentView, arg);
        if (b) [b performClick:nil]; else say([@"no alert with " stringByAppendingString:arg]);
    }
    else if ([op isEqual:@"shot-alert"]) shot(arg, NSApp.modalWindow);
    else if ([op isEqual:@"hover"]) {
        NSRect r = [window() convertRectFromScreen:[find(window().contentView, arg, 0) accessibilityFrame]];
        over = NSMakePoint(NSMidX(r), NSMidY(r));
        mouse(NSEventTypeMouseMoved, NSMidX(r), window().contentView.bounds.size.height - NSMidY(r), 0);
    }
    else if ([op isEqual:@"from"]) {
        source = arg;
        method_setImplementation(class_getInstanceMethod(object_getClass(NSRunningApplication.currentApplication), @selector(bundleIdentifier)), (IMP)source_id);
    }
    else if ([op isEqual:@"slack"]) {
        Method m = class_getInstanceMethod(NSWorkspace.class, @selector(URLForApplicationWithBundleIdentifier:));
        if (!app_url) app_url = (NSURL *(*)(id, SEL, NSString *))method_setImplementation(m, (IMP)with_slack);
        if (arg.length) slack_title = arg;
    }
    else if ([op isEqual:@"releases"]) pickprofile_releases = arg;
    else if ([op isEqual:@"folders"]) {
        NSMutableArray *all = [NSMutableArray new];
        for (NSString *path in [arg componentsSeparatedByString:@"|"]) if (path.length) [all addObject:[NSURL fileURLWithPath:path]];
        folders = all;
    }
    // A link every 20 ms from now on, to hit every moment of an update.
    else if ([op isEqual:@"stream"]) {
        __block int n = 0;
        [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *t) { (void)t; send_link([NSString stringWithFormat:@"%@%d", arg, ++n]); }];
    }
    // Whether the folder of the last download is on the disk.
    else if ([op isEqual:@"left"]) {
        static NSString *seen;
        seen = pickprofile_update_dir.path ?: seen;
        say([NSString stringWithFormat:@"%@: left=%d", arg, seen && [NSFileManager.defaultManager fileExistsAtPath:seen]]);
        say([@"folder " stringByAppendingString:seen ?: @"?"]);
    }
    else if ([op isEqual:@"crash"]) kill(getpid(), SIGKILL);
    // A link and the end of the app at once, as when someone logs out.
    else if ([op isEqual:@"last"]) { send_link(arg); [NSApp terminate:nil]; }
    else if ([op isEqual:@"speed"]) {
        // From a link to a visible picker. Printed, not judged: the Mac may be busy.
        static double from;
        from = NSProcessInfo.processInfo.systemUptime;
        send_link(arg);
        [NSTimer scheduledTimerWithTimeInterval:0.0005 repeats:YES block:^(NSTimer *t) {
            if (!window().visible) return;
            say([NSString stringWithFormat:@"visible after %.1f ms", 1000 * (NSProcessInfo.processInfo.systemUptime - from)]);
            [t invalidate];
        }];
    }
    else if ([op isEqual:@"scroll"]) {
        CGEventRef turn = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, -arg.intValue);
        void (*at)(CGEventRef, CGPoint) = dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation");
        CGEventSetIntegerValueField(turn, 51, window().windowNumber);
        if (at) at(turn, CGPointMake(over.x, window().contentView.bounds.size.height - over.y));
        [NSApp postEvent:[NSEvent eventWithCGEvent:turn] atStart:NO];
        CFRelease(turn);
    }
    else if ([op isEqual:@"drag"]) {
        // By the name of what to drag, and how far down.
        NSRange last = [arg rangeOfString:@" " options:NSBackwardsSearch];
        id e = find(window().contentView, [arg substringToIndex:last.location], 0);
        double by = [arg substringFromIndex:NSMaxRange(last)].doubleValue;
        NSRect r = [window() convertRectFromScreen:[e accessibilityFrame]];
        double x = NSMidX(r), y = window().contentView.bounds.size.height - NSMidY(r);
        mouse(NSEventTypeLeftMouseDown, x, y, 1);
        for (int n = 1; n <= 4; n++) mouse(NSEventTypeLeftMouseDragged, x, y + by * n / 4, 1);
        mouse(NSEventTypeLeftMouseUp, x, y + by, 1);
    }
    else if ([op isEqual:@"menu"]) choose(arg);
    else if ([op isEqual:@"shot-menu"]) shot_menu(arg);
    else if ([op isEqual:@"hold"]) {
        command = [arg isEqual:@"cmd"];
        [NSApp postEvent:[NSEvent keyEventWithType:NSEventTypeFlagsChanged location:NSZeroPoint modifierFlags:command ? NSEventModifierFlagCommand : 0
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window().windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:55] atStart:NO];
    }
    else if ([op isEqual:@"typed"]) last_key = NSProcessInfo.processInfo.systemUptime;
    else if ([op isEqual:@"clicked"]) last_click = NSProcessInfo.processInfo.systemUptime;
    else if ([op isEqual:@"key-held"]) { key_held = [arg isEqual:@"yes"]; last_key = NSProcessInfo.processInfo.systemUptime; }
    else if ([op isEqual:@"fn"]) fn_held = [arg isEqual:@"yes"];
    else if ([op isEqual:@"storm"]) {
        // Someone types numbers while links keep arriving: a link, then a key 20 ms later, 20 times.
        for (int n = 0; n < 20; n++) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(n * 60 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            last_key = NSProcessInfo.processInfo.systemUptime;
            send_link([NSString stringWithFormat:@"https://storm%d.example.com/", n]);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ last_key = NSProcessInfo.processInfo.systemUptime; key(@"1", 0); });
        });
        wait = 1.5;
    }
    else if ([op isEqual:@"copied"]) say([NSString stringWithFormat:@"copied %@", [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString]]);
    else if ([op isEqual:@"cmd"]) key(arg, NSEventModifierFlagCommand);
    else if ([op isEqual:@"press"]) mouse(NSEventTypeLeftMouseDown, xy[0].doubleValue, xy[1].doubleValue, 1);
    else if ([op isEqual:@"release"]) mouse(NSEventTypeLeftMouseUp, xy[0].doubleValue, xy[1].doubleValue, 1);
    else if ([op isEqual:@"ax"]) tree(window().contentView, 0);
    else if ([op isEqual:@"where"]) say([NSString stringWithFormat:@"%@ at %.0f", arg, NSMaxY(window().frame) - NSMaxY([find(window().contentView, arg, 0) accessibilityFrame])]);
    else if ([op isEqual:@"in-view"]) {
        id e = find(window().contentView, arg, 0);
        say([NSString stringWithFormat:@"%@: in-view=%d", arg, e && NSContainsRect(NSInsetRect(window().frame, -1, -1), [e accessibilityFrame])]);
    }
    else if ([op isEqual:@"screen"]) {
        // A smaller screen for this copy: its height without the menu bar and the Dock.
        double high = arg.doubleValue;
        method_setImplementation(class_getInstanceMethod(NSScreen.class, @selector(visibleFrame)), imp_implementationWithBlock(^NSRect(NSScreen *s) {
            return NSMakeRect(s.frame.origin.x, NSMaxY(s.frame) - 39 - high, s.frame.size.width, high);
        }));
    }
    else if ([op isEqual:@"wait"]) wait = arg.doubleValue;
    else if ([op isEqual:@"look"]) NSApp.appearance = [NSAppearance appearanceNamed:[arg isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    else if ([op isEqual:@"move"]) [window() setFrameTopLeftPoint:NSMakePoint(xy[0].doubleValue, xy[1].doubleValue)];
    else if ([op isEqual:@"close"]) [window() performClose:nil];
    else if ([op isEqual:@"corner"]) say([NSString stringWithFormat:@"%@: corner %.0f %.0f", arg, NSMinX(window().frame), NSMaxY(window().frame)]);
    else if ([op isEqual:@"info"]) {
        // Over other apps' full screens and always-on-top windows, on whichever desktop is showing.
        const NSWindowCollectionBehavior all = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
        BOOL over_all = window().level > NSMainMenuWindowLevel && (window().collectionBehavior & all) == all;
        say([NSString stringWithFormat:@"%@: visible=%d key=%d over-everything=%d on-screen=%d size=%.0fx%.0f", arg, window() != nil, window().isKeyWindow, over_all, NSMinY(window().frame) >= NSMinY(NSScreen.mainScreen.visibleFrame) - 120 && NSMaxY(window().frame) <= NSMaxY(NSScreen.mainScreen.visibleFrame) + 140, window().frame.size.width, window().frame.size.height]);
    }
    else say([@"unknown step " stringByAppendingString:line]);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * 1e9)), dispatch_get_main_queue(), ^{ step(todo, i + 1); });
}

void drive_start(void) {
    holder = NSProcessInfo.processInfo.environment[@"PICKPROFILE_AWAY"] ? [NSURL fileURLWithPath:@"/Applications/Safari.app"] : NSBundle.mainBundle.bundleURL;
    pickprofile_title_access = title_access; pickprofile_title = title_of; pickprofile_choose = choose_folders;
    pickprofile_handler = handler; pickprofile_set_handler = set_handler;
    pickprofile_login = get_login; pickprofile_change_login = set_login; pickprofile_set_key = set_key; pickprofile_reveal = reveal;
    NSString *script = NSProcessInfo.processInfo.environment[@"PICKPROFILE_SCRIPT"];
    if (!script) return;
    [NSNotificationCenter.defaultCenter addObserverForName:NSMenuDidBeginTrackingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { menu = n.object; menu.appearance = NSApp.appearance; }];
    [NSNotificationCenter.defaultCenter addObserverForName:NSMenuDidEndTrackingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { (void)n; menu = nil; }];
    pickprofile_since = since; pickprofile_key_down = key_down; pickprofile_flags = flags; pickprofile_is_key = is_key;
    // Copies that run at once take the keyboard and the pointer from each other. Here a window that shows has
    // both, as on a locked Mac, where macOS gives them to nobody.
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskMouseEntered | NSEventMaskMouseExited handler:^NSEvent *(NSEvent *e) { (void)e; return nil; }];
    method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(isKeyWindow)), imp_implementationWithBlock(^BOOL(NSWindow *w) { return w.visible; }));
    method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(resignKeyWindow)), imp_implementationWithBlock(^(NSWindow *w) { (void)w; }));
    // The person's own clipboard is left alone.
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    method_setImplementation(class_getClassMethod(NSPasteboard.class, @selector(generalPasteboard)),
        imp_implementationWithBlock(^NSPasteboard *(id c) { (void)c; return board; }));
    // The real ⌘ key cannot be held by a script.
    method_setImplementation(class_getClassMethod(NSEvent.class, @selector(modifierFlags)),
        imp_implementationWithBlock(^NSEventModifierFlags(id c) { (void)c; return command ? NSEventModifierFlagCommand : 0; }));
    NSArray *todo = [[script stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsSeparatedByString:@"\n"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ step(todo, 0); });
}
