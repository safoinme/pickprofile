// The small part of PickProfile that only macOS can do. It reports facts and decides nothing.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <Security/Security.h>
#import <ServiceManagement/ServiceManagement.h>
#include <sqlite3.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

// Wakes the window loop, which otherwise sleeps until the next event.
static void pp_wake(void) {
    NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0
                                      timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
    if (NSApp && wake) [NSApp postEvent:wake atStart:NO];
}

// Only the main thread reads and writes these queues.
static NSMutableArray<NSString *> *pp_links;
static NSMutableArray<NSNumber *> *pp_actions;
static bool pp_role_asked;
static int pp_role_round;  // an old question must not answer for a new one
static bool pp_choosing;   // a window of macOS that PickProfile opened has the keyboard

// What macOS knows about the keyboard. The test copy puts its own answers here, because a script cannot
// press real keys.
double (*pickprofile_since)(CGEventSourceStateID, CGEventType) = CGEventSourceSecondsSinceLastEventType;
bool (*pickprofile_key_down)(CGEventSourceStateID, CGKeyCode) = CGEventSourceKeyState;
CGEventFlags (*pickprofile_flags)(CGEventSourceStateID) = CGEventSourceFlagsState;
static bool pp_is_key(NSWindow *w) { return w.keyWindow; }
bool (*pickprofile_is_key)(NSWindow *) = pp_is_key;

// Shared with MacAction in mac.blood.
enum { HP_LOOK_CHANGED = 1, HP_WOKE = 2, HP_QUIT = 3, HP_SCREENS_CHANGED = 4, HP_TOGGLE_PANEL = 5,
       HP_PANEL_LOST_KEYS = 7, HP_ROLE_ANSWERED = 8, HP_LINKS_CAME = 9, HP_ICON_CLICKED = 10, HP_UPDATE_SAID = 11 };

static NSMenu *pp_icon_menu;  // while it is open

static void pp_push(int32_t action) {
    [pp_actions addObject:@(action)];
    // A question left open, perhaps on another desktop, would keep a link or a click waiting. It counts as cancelled.
    if (action == HP_LINKS_CAME || action == HP_TOGGLE_PANEL || action == HP_ICON_CLICKED) {
        [pp_icon_menu cancelTracking];
        if ([NSApp.modalWindow isKindOfClass:NSSavePanel.class]) [(NSSavePanel *)NSApp.modalWindow cancel:nil];
        else if (NSApp.modalWindow) [NSApp stopModalWithCode:NSModalResponseAbort];
    }
    pp_wake();
}

int32_t pickprofile_take_action(void) {
    if (pp_actions.count == 0) return 0;
    int32_t next = pp_actions[0].intValue;
    [pp_actions removeObjectAtIndex:0];
    return next;
}

// Copies UTF-8 text out. Returns its length, 0 for none, or -N when N bytes are needed.
static int64_t pp_copy(NSString *text, uint8_t *buf, size_t cap) {
    NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (utf8.length == 0) return 0;
    if (!buf || utf8.length > cap) return -(int64_t)utf8.length;
    memcpy(buf, utf8.bytes, utf8.length);
    return (int64_t)utf8.length;
}

static NSString *pp_text(const uint8_t *bytes, size_t len) {
    return [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding] ?: @"";
}

@interface PPHost : NSObject
@property(nonatomic, strong) NSStatusItem *item;
@property(nonatomic) NSInteger chosen;
@end
static PPHost *pp_host;

// What changes this Mac, or asks the person in a window of macOS. The test copy puts stand-ins here.
static NSURL *pp_handler(NSString *scheme) {
    return [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:[NSURL URLWithString:[scheme stringByAppendingString:@"://example.com"]]];
}
static void pp_set_handler(NSURL *app, void (^done)(void)) {
    NSWorkspace *space = NSWorkspace.sharedWorkspace;
    int round = pp_role_round;
    [space setDefaultApplicationAtURL:app toOpenURLsWithScheme:@"http" completionHandler:^(NSError *no) {
        // macOS answers on a thread of its own.
        dispatch_async(dispatch_get_main_queue(), ^{
            if (no) { done(); return; }
            // Someone cancelled and asked for something else meanwhile.
            if (round != pp_role_round) return;
            [NSWorkspace.sharedWorkspace setDefaultApplicationAtURL:app toOpenURLsWithScheme:@"https" completionHandler:^(NSError *also) {
                (void)also;
                dispatch_async(dispatch_get_main_queue(), done);
            }];
        });
    }];
}
static bool pp_login(void) { return SMAppService.mainAppService.status == SMAppServiceStatusEnabled; }
static bool pp_set_login(bool on) {
    SMAppService *me = SMAppService.mainAppService;
    return on ? [me registerAndReturnError:nil] : [me unregisterAndReturnError:nil];
}
static EventHotKeyRef pp_key;
static bool pp_set_key(uint32_t code) {
    if (pp_key) { UnregisterEventHotKey(pp_key); pp_key = NULL; }
    if (code == UINT32_MAX) return true;
    return RegisterEventHotKey(code, cmdKey | controlKey, (EventHotKeyID){ 'PkPr', 1 }, GetApplicationEventTarget(), 0, &pp_key) == noErr;
}
NSURL *(*pickprofile_handler)(NSString *) = pp_handler;
void (*pickprofile_set_handler)(NSURL *, void (^)(void)) = pp_set_handler;
bool (*pickprofile_login)(void) = pp_login;
bool (*pickprofile_change_login)(bool) = pp_set_login;
bool (*pickprofile_set_key)(uint32_t) = pp_set_key;
static void pp_reveal(NSURL *file) { [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[file]]; }
void (*pickprofile_reveal)(NSURL *) = pp_reveal;
static double pp_panel_lost = -1;
static double pp_command_click = -1;

// Only the test copy opens the panel without a problem to solve.
void pickprofile_toggle_panel(void) { pp_push(HP_TOGGLE_PANEL); }

static NSWindow *pp_window(const uint8_t *title, size_t len) {
    for (NSWindow *w in NSApp.windows) if ([w.title isEqualToString:pp_text(title, len)]) return w;
    return nil;
}

// Only with the permission macOS calls Accessibility, which is optional. Waits no more than a moment for the app.
static bool pp_reads_titles(bool ask) { return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{ (__bridge id)kAXTrustedCheckOptionPrompt: @(ask) }); }
static NSString *pp_title(pid_t pid) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, 0.1f);
    CFTypeRef window = NULL, title = NULL;
    if (AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &window) == kAXErrorSuccess && window) {
        AXUIElementSetMessagingTimeout((AXUIElementRef)window, 0.1f);
        AXUIElementCopyAttributeValue((AXUIElementRef)window, kAXTitleAttribute, &title);
        CFRelease(window);
    }
    CFRelease(app);
    id text = CFBridgingRelease(title);
    return [text isKindOfClass:NSString.class] ? text : @"";
}
bool (*pickprofile_title_access)(bool) = pp_reads_titles;
NSString *(*pickprofile_title)(pid_t) = pp_title;
int32_t pickprofile_reads_titles(int32_t ask) { @autoreleasepool { return pickprofile_title_access(ask != 0) ? 1 : 0; } }

static NSString *pp_one_line(NSString *text) {
    return [[text componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet] componentsJoinedByString:@" "];
}

@implementation PPHost
- (void)link:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
    (void)reply;
    NSString *url = [event paramDescriptorForKeyword:keyDirectObject].stringValue;
    if (url.length == 0 || ![url canBeConvertedToEncoding:NSUTF8StringEncoding]) return;
    // Only an app with its own windows or icon counts as the source. `open` and helpers are unknown.
    pid_t pid = [event attributeDescriptorForKeyword:keySenderPIDAttr].int32Value;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    BOOL real = app.activationPolicy != NSApplicationActivationPolicyProhibited
        && [app.bundleURL.path rangeOfString:@".app/Contents/"].location == NSNotFound;
    BOOL fn = (pickprofile_flags(kCGEventSourceStateCombinedSessionState) & kCGEventFlagMaskSecondaryFn) != 0;
    NSString *source = real ? (app.bundleIdentifier ?: @"") : @"";
    // Its workspaces share one app; `link_source` in Blood reads the title.
    if ([source isEqualToString:@"com.tinyspeck.slackmacgap"] && pickprofile_title_access(false))
        source = [NSString stringWithFormat:@"%@/%@", source, pp_one_line(pickprofile_title(pid))];
    // Another copy of PickProfile passes a link on with what it knew about it.
    NSString *passed = [event paramDescriptorForKeyword:'PPfr'].stringValue;
    if (passed && [app.bundleIdentifier isEqual:NSBundle.mainBundle.bundleIdentifier]) {
        fn = [passed hasPrefix:@"1"];
        source = [passed substringFromIndex:MIN(passed.length, 2u)];
    }
    [pp_links addObject:[NSString stringWithFormat:@"%d\t%@\t%@", fn, source, url]];
    pp_push(HP_LINKS_CAME);
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    (void)path; (void)object; (void)change; (void)context;
    pp_push(HP_LOOK_CHANGED);
}
// Clicking the icon takes the keyboard from the open panel, which closes it. That click must not open it again.
- (void)icon:(id)sender { (void)sender; if (NSProcessInfo.processInfo.systemUptime - pp_panel_lost > 0.3) pp_push(HP_ICON_CLICKED); }
- (void)reopen:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply { (void)event; (void)reply; pp_push(HP_ICON_CLICKED); }
- (void)choose:(NSMenuItem *)item { self.chosen = item.tag; }
@end

// Call before the first window. Links that started the app arrive once it has launched.
void pickprofile_install(void) {
    @autoreleasepool {
        if (pp_host) return;
        pp_host = [PPHost new];
        pp_links = [NSMutableArray new];
        pp_actions = [NSMutableArray new];
        [NSApplication sharedApplication];
        [NSAppleEventManager.sharedAppleEventManager setEventHandler:pp_host andSelector:@selector(link:reply:)
                                                       forEventClass:kInternetEventClass andEventID:kAEGetURL];
        // A panel can join another app's full screen only if PickProfile has no Dock icon by then. Blood
        // gives it one just before this.
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillFinishLaunchingNotification object:nil queue:nil
            usingBlock:^(NSNotification *note) { (void)note; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory]; }];
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidWakeNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { (void)note; pp_push(HP_WOKE); }];
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { (void)note; pp_push(HP_SCREENS_CHANGED); }];
        [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidResignKeyNotification object:nil queue:nil
            usingBlock:^(NSNotification *note) {
                pp_wake();
                if (pp_choosing || ![[note.object title] isEqualToString:@"PickProfile panel"]) return;
                pp_panel_lost = NSProcessInfo.processInfo.systemUptime;
                pp_push(HP_PANEL_LOST_KEYS);
            }];
        // Someone can close the question of macOS without answering it. Then our window gets the keyboard back.
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:nil
            usingBlock:^(NSNotification *note) {
                (void)note;
                int round = pp_role_round;
                if (pp_role_asked) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                    // The question about https can be open by now.
                    if (pp_role_asked && round == pp_role_round && NSApp.active) { pp_role_asked = false; pp_push(HP_ROLE_ANSWERED); }
                });
            }];
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseUp handler:^NSEvent *(NSEvent *e) {
            pp_command_click = (e.modifierFlags & NSEventModifierFlagCommand) ? NSProcessInfo.processInfo.systemUptime : -1;
            return e;
        }];
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { (void)note; pp_push(HP_LOOK_CHANGED); }];
        // Someone allowed it in System Settings, or took that back. macOS says so a moment before it is true.
        [NSDistributedNotificationCenter.defaultCenter addObserverForName:@"com.apple.accessibility.api" object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(NSNotification *note) {
                (void)note;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ pp_push(HP_LOOK_CHANGED); });
            }];
        [NSApp addObserver:pp_host forKeyPath:@"effectiveAppearance" options:0 context:NULL];
    }
}

// macOS sometimes starts a second copy, such as one left on a disk image, and gives that one the link. It passes
// everything to the copy that runs and answers 1. When that fails it keeps the links, waits a moment and answers 0.
int32_t pickprofile_hand_over(void) {
    @autoreleasepool {
        static bool launched;
        if (!launched) {
            // The link comes once this copy has launched.
            launched = true;
            [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
            [NSApp finishLaunching];
            NSDate *end = [NSDate dateWithTimeIntervalSinceNow:1];
            while (end.timeIntervalSinceNow > 0) {
                NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:end inMode:NSDefaultRunLoopMode dequeue:YES];
                if (e) [NSApp sendEvent:e];
                if (pp_links.count) end = [end earlierDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
            }
        }
        NSRunningApplication *first = nil;
        for (NSRunningApplication *a in [NSRunningApplication runningApplicationsWithBundleIdentifier:NSBundle.mainBundle.bundleIdentifier ?: @""])
            if (a.processIdentifier != getpid() && !a.terminated && (!first || [a.launchDate compare:first.launchDate] == NSOrderedAscending)) first = a;
        bool any = pp_links.count > 0;
        do {
            NSWorkspaceOpenConfiguration *how = [NSWorkspaceOpenConfiguration configuration];
            how.activates = NO;
            if (any) {
                NSArray<NSString *> *link = [pp_links[0] componentsSeparatedByString:@"\t"];
                NSAppleEventDescriptor *event = [NSAppleEventDescriptor appleEventWithEventClass:kInternetEventClass eventID:kAEGetURL
                    targetDescriptor:nil returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
                NSString *url = [[link subarrayWithRange:NSMakeRange(2, link.count - 2)] componentsJoinedByString:@"\t"];
                [event setParamDescriptor:[NSAppleEventDescriptor descriptorWithString:url] forKeyword:keyDirectObject];
                [event setParamDescriptor:[NSAppleEventDescriptor descriptorWithString:[NSString stringWithFormat:@"%@ %@", link[0], link[1]]] forKeyword:'PPfr'];
                how.appleEvent = event;
            }
            __block pid_t took = 0;
            __block bool answered = false;
            if (first.bundleURL) [NSWorkspace.sharedWorkspace openApplicationAtURL:first.bundleURL configuration:how completionHandler:^(NSRunningApplication *a, NSError *no) {
                pid_t pid = no ? 0 : a.processIdentifier;
                dispatch_async(dispatch_get_main_queue(), ^{ took = pid; answered = true; });
            }];
            NSDate *end = [NSDate dateWithTimeIntervalSinceNow:5];
            while (first.bundleURL && !answered && end.timeIntervalSinceNow > 0)
                [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            if (took == 0 || took == getpid()) { usleep(200000); return 0; }
            if (any) [pp_links removeObjectAtIndex:0];
        } while (pp_links.count > 0);
        return 1;
    }
}

static OSStatus pp_key_pressed(EventHandlerCallRef next, EventRef event, void *context) {
    (void)next; (void)event; (void)context;
    pp_push(HP_ICON_CLICKED);
    return noErr;
}

void pickprofile_install_menu_bar(void) {
    @autoreleasepool {
        if (pp_host.item) return;
        NSStatusItem *item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        item.button.target = pp_host;
        item.button.action = @selector(icon:);
        [item.button sendActionOn:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown];
        pp_host.item = item;
        // Blood gives the hidden app menu ⌘Q and ⌘H. In the picker those were meant for another app.
        for (NSMenuItem *top in NSApp.mainMenu.itemArray) for (NSMenuItem *i in top.submenu.itemArray)
            if ([i.keyEquivalent isEqualToString:@"q"] || [i.keyEquivalent isEqualToString:@"h"]) i.keyEquivalent = @"";
        EventTypeSpec pressed = { kEventClassKeyboard, kEventHotKeyPressed };
        InstallApplicationEventHandler(&pp_key_pressed, 1, &pressed, NULL, NULL);
        // Opening PickProfile again from the Finder.
        [NSAppleEventManager.sharedAppleEventManager setEventHandler:pp_host andSelector:@selector(reopen:reply:)
                                                       forEventClass:kCoreEventClass andEventID:kAEReopenApplication];
    }
}

// The pointers in the menu bar: 0 plain, 1 with a dot for links not opened, 2 crossed out when not all links come here.
static NSImage *pp_icon(int32_t state) {
    return [NSImage imageWithSize:NSMakeSize(18, 18) flipped:YES drawingHandler:^BOOL(NSRect box) {
        (void)box;
        // Draws a shape after clearing a gap around it, so it stands apart from what is behind.
        void (^over)(NSBezierPath *, CGFloat, CGFloat) = ^(NSBezierPath *path, CGFloat line, CGFloat gap) {
            path.lineJoinStyle = NSLineJoinStyleRound;
            path.lineCapStyle = NSLineCapStyleRound;
            NSGraphicsContext.currentContext.compositingOperation = NSCompositingOperationClear;
            path.lineWidth = line + 2 * gap; [path fill]; [path stroke];
            NSGraphicsContext.currentContext.compositingOperation = NSCompositingOperationSourceOver;
            path.lineWidth = line; [path fill]; [path stroke];
        };
        [NSColor.blackColor set];
        for (int i = 1; i >= 0; i--) {
            CGFloat o = 2.4 + 4.1 * i;
            NSBezierPath *arrow = [NSBezierPath bezierPath];
            [arrow moveToPoint:NSMakePoint(o, o)];
            [arrow lineToPoint:NSMakePoint(o + 9.2, o + 3.5)];
            [arrow lineToPoint:NSMakePoint(o + 5.3, o + 5.3)];
            [arrow lineToPoint:NSMakePoint(o + 3.5, o + 9.2)];
            [arrow closePath];
            over(arrow, 2, 1.1);
        }
        if (state == 1) over([NSBezierPath bezierPathWithOvalInRect:NSMakeRect(13, 1.5, 3.4, 3.4)], 1, 1.2);
        if (state == 2) {
            NSBezierPath *slash = [NSBezierPath bezierPath];
            [slash moveToPoint:NSMakePoint(15.8, 2.2)];
            [slash lineToPoint:NSMakePoint(2.2, 15.8)];
            over(slash, 1.6, 1.2);
        }
        return YES;
    }];
}

void pickprofile_set_icon(int32_t state) {
    @autoreleasepool {
        NSImage *image = pp_icon(state);
        image.template = YES;
        NSString *label = @[@"PickProfile", @"PickProfile, links not opened", @"PickProfile, links open in another app"][state];
        image.accessibilityDescription = label;
        pp_host.item.button.image = image;
        pp_host.item.button.toolTip = label;
    }
}

// The oldest link as "fn<TAB>source app<TAB>address".
int64_t pickprofile_take_link(uint8_t *buf, size_t cap) {
    @autoreleasepool {
        if (pp_links.count == 0) return 0;
        int64_t n = pp_copy(pp_links[0], buf, cap);
        if (n >= 0) [pp_links removeObjectAtIndex:0];
        return n;
    }
}

int64_t pickprofile_own_id(uint8_t *buf, size_t cap) {
    @autoreleasepool { return pp_copy(NSBundle.mainBundle.bundleIdentifier ?: @"", buf, cap); }
}

static NSURL *pp_app(const uint8_t *id, size_t len) {
    NSString *name = pp_text(id, len);
    return name.length ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:name] : nil;
}

static NSString *pp_name(NSURL *app) {
    NSString *name = [NSFileManager.defaultManager displayNameAtPath:app.path];
    if ([name.pathExtension isEqualToString:@"app"]) name = name.stringByDeletingPathExtension;
    return pp_one_line(name);
}

int32_t pickprofile_app_installed(const uint8_t *id, size_t len) {
    @autoreleasepool { return pp_app(id, len) ? 1 : 0; }
}

int64_t pickprofile_app_name(const uint8_t *id, size_t len, uint8_t *buf, size_t cap) {
    @autoreleasepool {
        NSURL *app = pp_app(id, len);
        return app ? pp_copy(pp_name(app), buf, cap) : 0;
    }
}

// An app's icon, `side` pixels square, as RGBA whose colours are not multiplied by the alpha.
void pickprofile_app_icon(const uint8_t *id, size_t len, int32_t side, uint8_t *buf, size_t cap) {
    @autoreleasepool {
        if (side <= 0 || cap < (size_t)side * side * 4) return;
        // Safari in /Applications is a link, and the icon of a link has an arrow on it.
        NSURL *app = pp_app(id, len).URLByResolvingSymlinksInPath;
        NSImage *icon = app ? [NSWorkspace.sharedWorkspace iconForFile:app.path] : [NSWorkspace.sharedWorkspace iconForContentType:UTTypeApplicationBundle];
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef to = CGBitmapContextCreate(buf, side, side, 8, side * 4, space, kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(space);
        if (!to) return;
        NSRect box = NSMakeRect(0, 0, side, side);
        CGContextSetInterpolationQuality(to, kCGInterpolationHigh);
        NSGraphicsContext *old = NSGraphicsContext.currentContext;
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:to flipped:NO];
        [icon drawInRect:box fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
        NSGraphicsContext.currentContext = old;
        CGContextRelease(to);
        for (size_t i = 0; i < (size_t)side * side * 4; i += 4)
            for (int c = 0; buf[i + 3] && c < 3; c++) buf[i + c] = (uint8_t)MIN(255, (buf[i + c] * 255 + buf[i + 3] / 2) / buf[i + 3]);
    }
}

// Installed browsers as "bundle-id<TAB>name" lines. Terminals and other link apps also open https,
// but only browsers declare web browsing.
int64_t pickprofile_list_browsers(uint8_t *buf, size_t cap) {
    @autoreleasepool {
        NSMutableSet<NSString *> *seen = [NSMutableSet new];
        NSMutableString *out = [NSMutableString new];
        for (NSURL *app in [NSWorkspace.sharedWorkspace URLsForApplicationsToOpenURL:[NSURL URLWithString:@"https://example.com"]]) {
            NSBundle *bundle = [NSBundle bundleWithURL:app];
            NSString *name = bundle.bundleIdentifier;
            NSArray *kinds = [bundle objectForInfoDictionaryKey:@"NSUserActivityTypes"];
            if (name.length == 0 || [seen containsObject:name]) continue;
            if (![kinds isKindOfClass:NSArray.class] || ![kinds containsObject:NSUserActivityTypeBrowsingWeb]) continue;
            [seen addObject:name];
            [out appendFormat:@"%@\t%@\n", name, pp_name(app)];
        }
        return pp_copy(out, buf, cap);
    }
}

// The keyboard's letters. Chinese, Japanese and Korean input has none of its own, so it answers with the
// Latin keyboard behind it. Release `source` afterwards.
static CFDataRef pp_layout(TISInputSourceRef *source) {
    *source = TISCopyCurrentKeyboardLayoutInputSource();
    CFDataRef data = *source ? TISGetInputSourceProperty(*source, kTISPropertyUnicodeKeyLayoutData) : NULL;
    if (data) return data;
    if (*source) CFRelease(*source);
    *source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
    return *source ? TISGetInputSourceProperty(*source, kTISPropertyUnicodeKeyLayoutData) : NULL;
}

static NSString *pp_typed(CFDataRef layout, UInt16 code) {
    UInt32 dead = 0; UniChar out[4]; UniCharCount n = 0;
    UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(layout), code, kUCKeyActionDown, 0, LMGetKbdType(),
                   kUCKeyTranslateNoDeadKeysMask, &dead, 4, &n, out);
    return [NSString stringWithCharacters:out length:n];
}

// ⌃⌘ and a letter, or "off". Finds the key that types the letter on this keyboard.
int32_t pickprofile_set_shortcut(const uint8_t *letter, size_t len) {
    @autoreleasepool {
        NSString *want = pp_text(letter, len).lowercaseString;
        if ([want isEqualToString:@"off"]) return pickprofile_set_key(UINT32_MAX) ? 1 : 0;
        uint32_t code = 37;
        TISInputSourceRef source;
        CFDataRef data = pp_layout(&source);
        for (UInt16 k = 0; data && k < 50; k++) if ([pp_typed(data, k) isEqualToString:want]) { code = k; break; }
        if (source) CFRelease(source);
        return pickprofile_set_key(code) ? 1 : 0;
    }
}

static BOOL pp_is(NSURL *app, NSString *own) {
    return own && app && [[NSBundle bundleWithURL:app].bundleIdentifier caseInsensitiveCompare:own] == NSOrderedSame;
}
static BOOL pp_is_me(NSURL *app) { return pp_is(app, NSBundle.mainBundle.bundleIdentifier); }

// How many of http and https that app opens.
int32_t pickprofile_opens_links(const uint8_t *id, size_t len) {
    @autoreleasepool { return pp_is(pickprofile_handler(@"http"), pp_text(id, len)) + pp_is(pickprofile_handler(@"https"), pp_text(id, len)); }
}

// How many of http and https come here.
int32_t pickprofile_has_role(void) {
    @autoreleasepool { return pp_is_me(pickprofile_handler(@"http")) + pp_is_me(pickprofile_handler(@"https")); }
}

// "bundle-id<TAB>name" of the app that opens links. With only one of http and https here, it names the other's.
int64_t pickprofile_link_holder(uint8_t *buf, size_t cap) {
    @autoreleasepool {
        NSURL *app = pickprofile_handler(@"https");
        if (pp_is_me(app)) app = pickprofile_handler(@"http");
        NSString *name = app ? [NSBundle bundleWithURL:app].bundleIdentifier : nil;
        return name ? pp_copy([NSString stringWithFormat:@"%@\t%@", name, pp_name(app)], buf, cap) : 0;
    }
}

static void pp_ask_role(NSURL *app) {
    int round = ++pp_role_round;
    pp_role_asked = app != nil;
    if (!app) { pp_push(HP_ROLE_ANSWERED); return; }
    pickprofile_set_handler(app, ^{
        // An answer to an older question says nothing about this one.
        if (round != pp_role_round) return;
        pp_role_asked = false;
        pp_push(HP_ROLE_ANSWERED);
    });
}
void pickprofile_take_role(void) { @autoreleasepool { pp_ask_role(NSBundle.mainBundle.bundleURL); } }
void pickprofile_give_role(const uint8_t *id, size_t len) { @autoreleasepool { pp_ask_role(pp_app(id, len)); } }

int32_t pickprofile_starts_at_login(void) { @autoreleasepool { return pickprofile_login() ? 1 : 0; } }
int32_t pickprofile_set_login(int32_t on) { @autoreleasepool { return pickprofile_change_login(on != 0) ? 1 : 0; } }

int64_t pickprofile_own_path(uint8_t *buf, size_t cap) { @autoreleasepool { return pp_copy(NSBundle.mainBundle.bundlePath, buf, cap); } }

// 1 quit, 2 stop using, 0 cancel; plus 10 when it should not ask again.
int32_t pickprofile_confirm_quit(void) {
    @autoreleasepool {
        NSAlert *ask = [NSAlert new];
        ask.messageText = @"Quit PickProfile?";
        ask.informativeText = @"macOS will start it again when you click a link. To stop for good, give your links back to a browser.";
        [ask addButtonWithTitle:@"Quit"];
        [ask addButtonWithTitle:@"Cancel"].keyEquivalent = @"\x1b";
        [ask addButtonWithTitle:@"Stop using PickProfile…"];
        ask.showsSuppressionButton = YES;
        ask.suppressionButton.title = @"Do not show this again";
        ask.window.level = NSPopUpMenuWindowLevel;
        [NSApp activateIgnoringOtherApps:YES];
        NSModalResponse answer = [ask runModal];
        int32_t which = answer == NSAlertFirstButtonReturn ? 1 : answer == NSAlertThirdButtonReturn ? 2 : 0;
        return which + (which == 1 && ask.suppressionButton.state == NSControlStateValueOn ? 10 : 0);
    }
}

// The disk is full or the file cannot be read, so quitting forgets links. 1 when the person accepts that.
int32_t pickprofile_confirm_loss(int32_t count) {
    @autoreleasepool {
        NSAlert *ask = [NSAlert new];
        ask.messageText = count == 1 ? @"1 link not opened yet cannot be saved." : [NSString stringWithFormat:@"%d links not opened yet cannot be saved.", (int)count];
        ask.informativeText = count == 1 ? @"Your disk may be full. If you quit now, it is lost." : @"Your disk may be full. If you quit now, they are lost.";
        [ask addButtonWithTitle:@"Keep running"];
        [ask addButtonWithTitle:@"Quit anyway"].hasDestructiveAction = YES;
        ask.window.level = NSPopUpMenuWindowLevel;
        [NSApp activateIgnoringOtherApps:YES];
        return [ask runModal] == NSAlertSecondButtonReturn ? 1 : 0;
    }
}

void pickprofile_bring_forward(const uint8_t *title, size_t len) {
    @autoreleasepool {
        [NSApp activateIgnoringOtherApps:YES];
        [pp_window(title, len) makeKeyAndOrderFront:nil];
    }
}

// What the nine number keys type on the current keyboard, with nothing held, one line per key.
int64_t pickprofile_number_keys(uint8_t *buf, size_t cap) {
    @autoreleasepool {
        static const UInt16 codes[9] = { 18, 19, 20, 21, 23, 22, 26, 28, 25 };
        TISInputSourceRef source;
        CFDataRef data = pp_layout(&source);
        NSMutableArray<NSString *> *lines = [NSMutableArray new];
        for (int i = 0; data && i < 9; i++) {
            [lines addObject:pp_typed(data, codes[i])];
        }
        if (source) CFRelease(source);
        return pp_copy([lines componentsJoinedByString:@"\n"], buf, cap);
    }
}

// Milliseconds since the last key press and the last click in any app, and whether a key other than
// Shift, Command and the like is down. None of this says which key, or needs a permission.
void pickprofile_typing(uint64_t *since_key, uint64_t *since_click, int32_t *down) {
    const CGEventSourceStateID all = kCGEventSourceStateCombinedSessionState;
    double click = MIN(pickprofile_since(all, kCGEventLeftMouseDown),
                       pickprofile_since(all, kCGEventRightMouseDown));
    // Without any event since the start, macOS answers with a number too large to convert.
    *since_key = (uint64_t)(MAX(0, MIN(1e9, pickprofile_since(all, kCGEventKeyDown))) * 1000.0);
    *since_click = (uint64_t)(MAX(0, MIN(1e9, click)) * 1000.0);
    *down = 0;
    for (CGKeyCode k = 0; k < 127; k++) {
        if (k >= 54 && k <= 63) continue;
        if (pickprofile_key_down(all, k)) *down = 1;
    }
}

int32_t pickprofile_is_dark(void) {
    @autoreleasepool {
        return [[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
            isEqualToString:NSAppearanceNameDarkAqua] ? 1 : 0;
    }
}

int32_t pickprofile_more_contrast(void) {
    @autoreleasepool { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast ? 1 : 0; }
}

// Middle and top for the picker, and the bottom of its space, on the screen with the pointer.
void pickprofile_picker_place(float *x, float *y, float *floor) {
    @autoreleasepool {
        NSScreen *screen = NSScreen.mainScreen;
        for (NSScreen *s in NSScreen.screens) if (NSMouseInRect(NSEvent.mouseLocation, s.frame, NO)) screen = s;
        NSRect area = screen ? screen.visibleFrame : NSMakeRect(0, 0, 1440, 900);
        *x = (float)round(NSMidX(area));
        *y = (float)round(NSMaxY(area) - NSHeight(area) * 0.18);
        *floor = (float)NSMinY(area);
    }
}

// The picture of a window includes its shadow, so macOS must not add one.
void pickprofile_no_shadow(const uint8_t *title, size_t len) {
    @autoreleasepool {
        pp_window(title, len).hasShadow = NO;
    }
}

// Above the menu bar, the Dock and windows that other apps keep on top. Menus and alerts still go over it.
// Messages go over the picker and the panel.
void pickprofile_on_top(const uint8_t *title, size_t len) {
    @autoreleasepool {
        NSWindow *window = pp_window(title, len);
        window.level = NSStatusWindowLevel + ([window.title isEqualToString:@"PickProfile notice"] ? 1 : 0);
        // macOS would let it grow into view for a quarter of a second.
        window.animationBehavior = NSWindowAnimationBehaviorNone;
    }
}

// Whether ⌘ was down at the click that is being handled, even if it was let go since. A button pressed with
// the keyboard makes no click, so an old one must not count.
int32_t pickprofile_click_command(void) {
    bool now = pp_command_click >= 0 && NSProcessInfo.processInfo.systemUptime - pp_command_click < 1;
    pp_command_click = -1;
    return now ? 1 : 0;
}

// Sleeps until macOS has something for PickProfile, and leaves it for Blood to take.
void pickprofile_rest(double seconds) {
    @autoreleasepool {
        [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:seconds] inMode:NSDefaultRunLoopMode dequeue:NO];
    }
}

void pickprofile_fit_window(const uint8_t *title, size_t len, float w, float h) {
    @autoreleasepool {
        NSWindow *window = pp_window(title, len);
        window.styleMask &= ~NSWindowStyleMaskResizable;
        NSRect old = window.frame, new = [window frameRectForContentRect:NSMakeRect(0, 0, w, h)];
        if (NSEqualSizes(old.size, new.size)) return;
        [window setFrame:NSMakeRect(old.origin.x, NSMaxY(old) - new.size.height, new.size.width, new.size.height) display:YES];
    }
}

// A window opens anew each time. It goes where the one before it was last moved to, if a screen is still there.
void pickprofile_keep_place(const uint8_t *title, size_t len) {
    @autoreleasepool {
        static NSMutableDictionary<NSString *, NSValue *> *places;
        static NSHashTable<NSWindow *> *placed; // A new window moves before it gets here.
        if (!places) {
            places = [NSMutableDictionary new];
            placed = [NSHashTable weakObjectsHashTable];
            [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidMoveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
                NSWindow *moved = n.object;
                if ([placed containsObject:moved]) places[moved.title] = @(NSMakePoint(NSMinX(moved.frame), NSMaxY(moved.frame)));
            }];
        }
        NSWindow *window = pp_window(title, len);
        if (!window) return;
        NSValue *place = places[window.title];
        if (place) [window setFrameTopLeftPoint:place.pointValue];
        if (!window.screen) [window center];
        [placed addObject:window];
    }
}

int32_t pickprofile_has_keys(const uint8_t *title, size_t len) {
    @autoreleasepool { return pickprofile_is_key(pp_window(title, len)) ? 1 : 0; }
}

// macOS moves an icon that does not fit off the screen or behind the notch.
static bool pp_icon_shows(void) {
    NSWindow *icon = pp_host.item.button.window;
    return icon.screen && icon.frame.size.width >= 1 && (icon.occlusionState & NSWindowOcclusionStateVisible);
}

// Middle and top of the panel's card, and the space below that.
void pickprofile_panel_place(float width, float *x, float *y, float *room) {
    @autoreleasepool {
        NSWindow *icon = pp_host.item.button.window;
        NSScreen *screen = icon.screen;
        NSRect at = icon.frame;
        if (!pp_icon_shows()) {
            float floor;
            pickprofile_picker_place(x, y, &floor);
            *room = *y - floor;
            return;
        }
        NSRect area = screen.visibleFrame;
        *x = (float)round(MAX(NSMinX(area) + width / 2, MIN(NSMaxX(area) - width / 2, NSMidX(at))));
        *y = (float)round(NSMinY(at) - 6);
        *room = *y - (float)NSMinY(area);
    }
}

int64_t pickprofile_pasted_text(uint8_t *buf, size_t cap) {
    @autoreleasepool { return pp_copy([NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] ?: @"", buf, cap); }
}

// Waits for the person to choose an app, and gives the keyboard back to the window.
int64_t pickprofile_choose_app(const uint8_t *title, size_t len, uint8_t *buf, size_t cap) {
    @autoreleasepool {
        static NSString *chosen;
        if (chosen.length == 0) {
            NSOpenPanel *open = [NSOpenPanel openPanel];
            open.directoryURL = [NSURL fileURLWithPath:@"/Applications"];
            open.allowedContentTypes = @[UTTypeApplicationBundle];
            open.message = @"Choose the app that links come from.";
            open.level = NSPopUpMenuWindowLevel;
            pp_choosing = true;
            [NSApp activateIgnoringOtherApps:YES];
            NSModalResponse answer = [open runModal];
            [pp_window(title, len) makeKeyAndOrderFront:nil];
            pp_choosing = false;
            if (answer != NSModalResponseOK) return 0;
            chosen = [NSBundle bundleWithURL:open.URL].bundleIdentifier ?: @"";
        }
        int64_t n = pp_copy(chosen, buf, cap);
        if (n >= 0) chosen = nil;
        return n;
    }
}

// As above, for folders. Only their paths are used, so this works for folders macOS keeps from other apps.
static NSArray<NSURL *> *pp_choose(NSOpenPanel *open) { return [open runModal] == NSModalResponseOK ? open.URLs : @[]; }
NSArray<NSURL *> *(*pickprofile_choose)(NSOpenPanel *) = pp_choose;
int64_t pickprofile_choose_folders(const uint8_t *title, size_t len, const uint8_t *start, size_t start_len, const uint8_t *message, size_t message_len, uint8_t *buf, size_t cap) {
    @autoreleasepool {
        static NSString *chosen;
        if (chosen.length == 0) {
            NSOpenPanel *open = [NSOpenPanel openPanel];
            open.canChooseDirectories = YES;
            open.canChooseFiles = NO;
            open.allowsMultipleSelection = YES;
            open.directoryURL = [NSURL fileURLWithPath:pp_text(start, start_len)];
            open.message = pp_text(message, message_len);
            open.prompt = @"Add";
            pp_choosing = true;
            [NSApp activateIgnoringOtherApps:YES];
            NSArray<NSURL *> *urls = pickprofile_choose(open);
            [pp_window(title, len) makeKeyAndOrderFront:nil];
            pp_choosing = false;
            chosen = [[urls valueForKey:@"path"] componentsJoinedByString:@"\n"];
        }
        int64_t n = pp_copy(chosen, buf, cap);
        if (n >= 0) chosen = nil;
        return n;
    }
}

// "folder<TAB>name" lines. Firefox may have the file open and busy; then there are none this time.
int64_t pickprofile_firefox_group(const uint8_t *path, size_t len, uint8_t *buf, size_t cap) {
    @autoreleasepool {
        sqlite3 *db = NULL;
        sqlite3_stmt *rows = NULL;
        NSMutableArray<NSString *> *lines = [NSMutableArray new];
        if (sqlite3_open_v2(pp_text(path, len).fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK) {
            if (sqlite3_prepare_v2(db, "SELECT path, name FROM Profiles ORDER BY id", -1, &rows, NULL) == SQLITE_OK)
                while (sqlite3_step(rows) == SQLITE_ROW) {
                    const char *folder = (const char *)sqlite3_column_text(rows, 0), *name = (const char *)sqlite3_column_text(rows, 1);
                    if (folder && name) [lines addObject:[NSString stringWithFormat:@"%@\t%@", pp_one_line(@(folder) ?: @""), pp_one_line(@(name) ?: @"")]];
                }
            sqlite3_finalize(rows);
        }
        sqlite3_close(db);
        return pp_copy([lines componentsJoinedByString:@"\n"], buf, cap);
    }
}

int32_t pickprofile_command_down(void) {
    @autoreleasepool { return (NSEvent.modifierFlags & NSEventModifierFlagCommand) ? 1 : 0; }
}

void pickprofile_speak(const uint8_t *text, size_t len) {
    @autoreleasepool {
        NSAccessibilityPostNotificationWithUserInfo(NSApp, NSAccessibilityAnnouncementRequestedNotification,
            @{ NSAccessibilityAnnouncementKey: pp_text(text, len), NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh) });
    }
}

void pickprofile_copy_text(const uint8_t *text, size_t len) {
    @autoreleasepool {
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:pp_text(text, len) forType:NSPasteboardTypeString];
    }
}

void pickprofile_show_file(const uint8_t *path, size_t len) {
    @autoreleasepool { pickprofile_reveal([NSURL fileURLWithPath:pp_text(path, len)]); }
}

// A picture for a menu: "*name" is a symbol of macOS; "app<VT>letter<VT>RRGGBB" is an app's icon with a letter on its corner.
static NSImage *pp_menu_picture(NSString *what, CGFloat side) {
    if (what.length == 0) return nil;
    if ([what hasPrefix:@"*"]) {
        NSImage *symbol = [NSImage imageWithSystemSymbolName:[what substringFromIndex:1] accessibilityDescription:nil];
        if (side < 28) return symbol;
        // As wide as the icons above it.
        symbol = [symbol imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:19 weight:NSFontWeightRegular]];
        NSImage *wide = [NSImage imageWithSize:NSMakeSize(side + 4, side) flipped:NO drawingHandler:^BOOL(NSRect box) {
            [symbol drawInRect:NSMakeRect((side - symbol.size.width) / 2, NSMidY(box) - symbol.size.height / 2, symbol.size.width, symbol.size.height)];
            return YES;
        }];
        wide.template = YES;
        return wide;
    }
    NSArray<NSString *> *parts = [what componentsSeparatedByString:@"\v"];
    if (parts.count < 3) return nil;
    const char *id = parts[0].UTF8String;
    NSURL *app = pp_app((const uint8_t *)id, strlen(id)).URLByResolvingSymlinksInPath;
    NSImage *icon = app ? [NSWorkspace.sharedWorkspace iconForFile:app.path] : [NSWorkspace.sharedWorkspace iconForContentType:UTTypeApplicationBundle];
    unsigned rgb = (unsigned)strtoul(parts[2].UTF8String, NULL, 16);
    return [NSImage imageWithSize:NSMakeSize(side + 4, side) flipped:NO drawingHandler:^BOOL(NSRect box) {
        (void)box;
        [icon drawInRect:NSMakeRect(0, 0, side, side) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
        if (parts[1].length == 0) return YES;
        CGFloat d = side * 0.52;
        NSRect disc = NSMakeRect(side + 3 - d, 0, d, d);
        NSGraphicsContext.currentContext.compositingOperation = NSCompositingOperationClear;
        [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(disc, -1.2, -1.2)] fill];
        NSGraphicsContext.currentContext.compositingOperation = NSCompositingOperationSourceOver;
        [[NSColor colorWithSRGBRed:(rgb >> 16 & 255) / 255.0 green:(rgb >> 8 & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1] set];
        [[NSBezierPath bezierPathWithOvalInRect:disc] fill];
        NSDictionary *look = @{ NSFontAttributeName: [NSFont boldSystemFontOfSize:d * 0.64], NSForegroundColorAttributeName: NSColor.whiteColor };
        NSSize size = [parts[1] sizeWithAttributes:look];
        [parts[1] drawAtPoint:NSMakePoint(NSMidX(disc) - size.width / 2, NSMidY(disc) - size.height / 2) withAttributes:look];
        return YES;
    }];
}

// Each line is "state<TAB>key<TAB>text<TAB>second line<TAB>picture<TAB>count"; state is x for ticked, - for not selectable and h for a heading. A + for each level puts
// a line in the submenu of the line before. An empty title opens the menu at the menu bar icon. Returns the chosen line, or -1. macOS runs the menu, so arrows, typing a name, Esc and VoiceOver work as everywhere.
int64_t pickprofile_open_menu(const uint8_t *title, size_t title_len, const uint8_t *lines, size_t lines_len) {
    @autoreleasepool {
        NSWindow *window = pp_window(title, title_len);
        if (!window && title_len > 0) return -1;
        NSMenu *root = [NSMenu new];
        root.autoenablesItems = NO;
        NSInteger number = -1;
        for (NSString *line in [pp_text(lines, lines_len) componentsSeparatedByString:@"\n"]) {
            NSArray<NSString *> *cells = [line componentsSeparatedByString:@"\t"];
            if (cells.count < 6) continue;
            number++;
            NSMenu *menu = root;
            NSString *state = cells[0];
            for (; [state hasPrefix:@"+"]; state = [state substringFromIndex:1]) {
                NSMenuItem *above = menu.itemArray.lastObject;
                if (!above.submenu) { above.submenu = [NSMenu new]; above.submenu.autoenablesItems = NO; }
                menu = above.submenu;
            }
            if ([cells[2] isEqualToString:@"-"]) { [menu addItem:NSMenuItem.separatorItem]; continue; }
            if ([state isEqualToString:@"h"]) { [menu addItem:[NSMenuItem sectionHeaderWithTitle:cells[2]]]; continue; }
            // Only an address can be this long.
            NSString *words = cells[2];
            if (words.length > 70) words = [NSString stringWithFormat:@"%@…%@",
                [words substringToIndex:[words rangeOfComposedCharacterSequenceAtIndex:40].location],
                [words substringFromIndex:[words rangeOfComposedCharacterSequenceAtIndex:words.length - 28].location]];
            NSMenuItem *item = [menu addItemWithTitle:words action:@selector(choose:) keyEquivalent:cells[1]];
            item.target = pp_host;
            if (cells[3].length) item.subtitle = cells[3];
            item.image = pp_menu_picture(cells[4], cells[3].length && menu == root ? 28 : 18);
            // From macOS 27 on, menus hide pictures unless asked.
            if (@available(macOS 27, *)) item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
            if (cells[5].intValue > 0) item.badge = [[NSMenuItemBadge alloc] initWithCount:cells[5].intValue];
            item.tag = number;
            item.enabled = ![state isEqualToString:@"-"];
            item.state = [state isEqualToString:@"x"] ? NSControlStateValueOn : NSControlStateValueOff;
        }
        pp_host.chosen = -1;
        if (title_len == 0) {
            pp_icon_menu = root;
            // While a menu is open, macOS keeps links from other apps waiting. So close it as soon as one waits.
            NSTimer *doors = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *t) {
                (void)t;
                CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, false);
                // Looks for that one kind of event, so the menu still gets every click and key.
                const EventTypeSpec link = { kEventClassAppleEvent, kEventAppleEvent };
                EventRef waits = AcquireFirstMatchingEventInQueue(GetMainEventQueue(), 1, &link, kEventQueueOptionsNone);
                if (!waits) return;
                ReleaseEvent(waits);
                [pp_icon_menu cancelTracking];
            }];
            [NSRunLoop.currentRunLoop addTimer:doors forMode:NSEventTrackingRunLoopMode];
            if (pp_icon_shows()) {
                pp_host.item.menu = root;
                [pp_host.item.button performClick:nil];
                pp_host.item.menu = nil;
            } else {
                float x, y, floor;
                pickprofile_picker_place(&x, &y, &floor);
                [root popUpMenuPositioningItem:nil atLocation:NSMakePoint(x - root.size.width / 2, y) inView:nil];
            }
            [doors invalidate];
            pp_icon_menu = nil;
            return pp_host.chosen;
        }
        NSPoint at = NSEvent.mouseLocation;
        if (!NSPointInRect(at, window.frame)) at = NSMakePoint(NSMidX(window.frame), NSMidY(window.frame));
        [root popUpMenuPositioningItem:nil atLocation:at inView:nil];
        return pp_host.chosen;
    }
}

// New versions. `update.sh` runs as a program of its own; only putting the new app in place happens here, because
// macOS lets an app change itself but not let others do it.
NSString *pickprofile_releases = @"https://github.com/safoinme/pickprofile/releases";
static NSString *pp_update_text;
NSURL *pickprofile_update_dir;
static NSTask *pp_updater;

static void pp_forget_update(void) {
    if (pickprofile_update_dir) [NSFileManager.defaultManager removeItemAtURL:pickprofile_update_dir error:nil];
    pickprofile_update_dir = nil;
}

static bool pp_run_update(NSArray<NSString *> *arguments) {
    NSString *script = [NSBundle.mainBundle pathForResource:@"update" ofType:@"sh"];
    if (!script || pp_updater) return false;
    NSTask *task = [NSTask new];
    NSPipe *out = [NSPipe pipe];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    task.arguments = [@[script] arrayByAddingObjectsFromArray:arguments];
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = out;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    task.qualityOfService = NSQualityOfServiceUtility;
    task.terminationHandler = ^(NSTask *t) {
        // It prints a few letters, so they are all in the pipe by now.
        NSData *said = t.terminationStatus == 0 ? out.fileHandleForReading.availableData : nil;
        NSString *text = said ? [[NSString alloc] initWithData:said encoding:NSUTF8StringEncoding] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            pp_updater = nil;
            pp_update_text = text ?: @"";
            if (![text isEqualToString:@"ready"]) pp_forget_update();
            pp_push(HP_UPDATE_SAID);
        });
    };
    pp_updater = task;
    if ([task launchAndReturnError:nil]) return true;
    pp_updater = nil;
    return false;
}

void pickprofile_look_for_update(void) {
    @autoreleasepool { if (!pp_run_update(@[@"look", pickprofile_releases])) { pp_update_text = @""; pp_push(HP_UPDATE_SAID); } }
}

int64_t pickprofile_update_answer(uint8_t *buf, size_t cap) { @autoreleasepool { return pp_copy(pp_update_text ?: @"", buf, cap); } }

// The signature this app has, as a rule for the next one. None for an app without a certificate: it could be anyone's.
static NSString *pp_requirement(void) {
    SecCodeRef me = NULL; SecStaticCodeRef file = NULL; SecRequirementRef rule = NULL; CFStringRef text = NULL; CFDictionaryRef facts = NULL;
    if (SecCodeCopySelf(kSecCSDefaultFlags, &me) == errSecSuccess && SecCodeCopyStaticCode(me, kSecCSDefaultFlags, &file) == errSecSuccess
        && SecCodeCopySigningInformation(file, kSecCSSigningInformation, &facts) == errSecSuccess && CFDictionaryGetValue(facts, kSecCodeInfoTeamIdentifier)
        && SecCodeCopyDesignatedRequirement(file, kSecCSDefaultFlags, &rule) == errSecSuccess)
        SecRequirementCopyString(rule, kSecCSDefaultFlags, &text);
    if (me) CFRelease(me);
    if (file) CFRelease(file);
    if (rule) CFRelease(rule);
    if (facts) CFRelease(facts);
    return CFBridgingRelease(text);
}

// 0 when this copy cannot be replaced. Otherwise the answer comes later.
int32_t pickprofile_get_update(const uint8_t *version, size_t len) {
    @autoreleasepool {
        NSURL *app = NSBundle.mainBundle.bundleURL;
        NSString *rule = pp_requirement();
        if (!rule || access(app.URLByDeletingLastPathComponent.fileSystemRepresentation, W_OK) != 0 || access(app.fileSystemRepresentation, W_OK) != 0) return 0;
        // A folder on the same disk, so the two apps can change places in one step.
        NSURL *dir = [NSFileManager.defaultManager URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:app create:YES error:nil];
        if (!dir) return 0;
        pp_forget_update();
        pickprofile_update_dir = dir;
        return pp_run_update(@[@"get", pickprofile_releases, pp_text(version, len), dir.path, rule]) ? 1 : 0;
    }
}

// Puts the new app where this one is. Either it is there or nothing changed. It starts once this one has ended.
int32_t pickprofile_put_update(void) {
    @autoreleasepool {
        NSURL *app = NSBundle.mainBundle.bundleURL, *fresh = [pickprofile_update_dir URLByAppendingPathComponent:@"PickProfile.app"];
        if (!fresh || renamex_np(fresh.fileSystemRepresentation, app.fileSystemRepresentation, RENAME_SWAP) != 0) return 0;
        NSTask *next = [NSTask new];
        next.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
        next.arguments = @[@"-c", @"while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done\n"
                            // A busy Mac can refuse once, so it asks twice.
                            "start() { pgrep -U \"$(id -u)\" -xf \"$1/Contents/MacOS/PickProfile\" >/dev/null || open -g \"$1\" || { sleep 1; open -g \"$1\"; }; }\n"
                            // macOS will not start it: the old one comes back. The other one goes only once one of them runs.
                            "start \"$3\" || { mv \"$3\" \"$2/refused\" && { mv \"$2/PickProfile.app\" \"$3\" || mv \"$2/refused\" \"$3\"; }; start \"$3\"; } && rm -rf \"$2\"", @"sh",
                           [NSString stringWithFormat:@"%d", getpid()], pickprofile_update_dir.path, app.path];
        if ([next launchAndReturnError:nil]) { pickprofile_update_dir = nil; return 1; }
        renamex_np(fresh.fileSystemRepresentation, app.fileSystemRepresentation, RENAME_SWAP);
        return 0;
    }
}

// Links macOS has handed over but nobody has looked at yet.
void pickprofile_last_links(void) {
    @autoreleasepool {
        NSEvent *e;
        while ((e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantPast inMode:NSDefaultRunLoopMode dequeue:YES]))
            if (e.windowNumber == 0) [NSApp sendEvent:e];
    }
}

// Ends at once: a link that comes while an app puts its things away is lost.
void pickprofile_end(void) {
    fflush(NULL);
    _exit(0);
}

// A download nobody waits for any more.
void pickprofile_drop_update(void) { @autoreleasepool { [pp_updater terminate]; pp_forget_update(); } }
