// The small part of Hatpeg that only macOS can do. It reports facts and decides nothing.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#include <stdint.h>
#include <string.h>

// Wakes the window loop, which otherwise sleeps until the next event.
static void hp_wake(void) {
    NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0
                                      timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
    if (NSApp && wake) [NSApp postEvent:wake atStart:NO];
}

// Everything below runs on the main thread, so plain arrays are enough.
static NSMutableArray<NSString *> *hp_links;
static NSMutableArray<NSNumber *> *hp_actions;

// Shared with MacAction in mac.blood.
// What macOS knows about the keyboard. The test copy puts its own answers here, because a script cannot
// press real keys.
double (*hatpeg_since)(CGEventSourceStateID, CGEventType) = CGEventSourceSecondsSinceLastEventType;
bool (*hatpeg_key_down)(CGEventSourceStateID, CGKeyCode) = CGEventSourceKeyState;
CGEventFlags (*hatpeg_flags)(CGEventSourceStateID) = CGEventSourceFlagsState;

enum { HP_LOOK_CHANGED = 1, HP_WOKE = 2, HP_QUIT = 3, HP_SCREENS_CHANGED = 4 };

static void hp_push(int32_t action) {
    [hp_actions addObject:@(action)];
    hp_wake();
}

int32_t hatpeg_take_action(void) {
    if (hp_actions.count == 0) return 0;
    int32_t next = hp_actions[0].intValue;
    [hp_actions removeObjectAtIndex:0];
    return next;
}

// Copies UTF-8 text out. Returns its length, 0 for none, or -N when N bytes are needed.
static int64_t hp_copy(NSString *text, uint8_t *buf, size_t cap) {
    NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (utf8.length == 0) return 0;
    if (!buf || utf8.length > cap) return -(int64_t)utf8.length;
    memcpy(buf, utf8.bytes, utf8.length);
    return (int64_t)utf8.length;
}

static NSString *hp_text(const uint8_t *bytes, size_t len) {
    return [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding] ?: @"";
}

@interface HPHost : NSObject
@property(nonatomic, strong) NSStatusItem *item;
@property(nonatomic) NSInteger chosen;
@end
static HPHost *hp_host;

@implementation HPHost
- (void)link:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
    (void)reply;
    NSString *url = [event paramDescriptorForKeyword:keyDirectObject].stringValue;
    if (url.length == 0) return;
    // Only an app with its own windows or icon counts as the source. `open` and helpers are unknown.
    pid_t pid = [event attributeDescriptorForKeyword:keySenderPIDAttr].int32Value;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    BOOL real = app.activationPolicy != NSApplicationActivationPolicyProhibited
        && [app.bundleURL.path rangeOfString:@".app/Contents/"].location == NSNotFound;
    BOOL fn = (hatpeg_flags(kCGEventSourceStateCombinedSessionState) & kCGEventFlagMaskSecondaryFn) != 0;
    [hp_links addObject:[NSString stringWithFormat:@"%d\t%@\t%@", fn, real ? (app.bundleIdentifier ?: @"") : @"", url]];
    hp_wake();
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    (void)path; (void)object; (void)change; (void)context;
    hp_push(HP_LOOK_CHANGED);
}
- (void)choose:(NSMenuItem *)item { self.chosen = item.tag; }
- (void)quit:(id)sender { (void)sender; hp_push(HP_QUIT); }
@end

// Call before the first window. Links that started the app arrive once it has launched.
void hatpeg_install(void) {
    @autoreleasepool {
        if (hp_host) return;
        hp_host = [HPHost new];
        hp_links = [NSMutableArray new];
        hp_actions = [NSMutableArray new];
        [NSApplication sharedApplication];
        [NSAppleEventManager.sharedAppleEventManager setEventHandler:hp_host andSelector:@selector(link:reply:)
                                                       forEventClass:kInternetEventClass andEventID:kAEGetURL];
        // A panel can join another app's full screen only if Hatpeg has no Dock icon by then. Blood
        // gives it one just before this.
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillFinishLaunchingNotification object:nil queue:nil
            usingBlock:^(NSNotification *note) { (void)note; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory]; }];
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidWakeNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { (void)note; hp_push(HP_WOKE); }];
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { (void)note; hp_push(HP_SCREENS_CHANGED); }];
        [NSApp addObserver:hp_host forKeyPath:@"effectiveAppearance" options:0 context:NULL];
    }
}

void hatpeg_install_menu_bar(void) {
    @autoreleasepool {
        if (hp_host.item) return;
        NSStatusItem *item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        NSImage *image = [NSImage imageWithSystemSymbolName:@"hat.cap.fill" accessibilityDescription:@"Hatpeg"]
            ?: [NSImage imageWithSystemSymbolName:@"arrow.triangle.branch" accessibilityDescription:@"Hatpeg"];
        image.template = YES;
        item.button.image = image;
        item.button.toolTip = @"Hatpeg";
        NSMenu *menu = [NSMenu new];
        NSMenuItem *quit = [menu addItemWithTitle:@"Quit Hatpeg" action:@selector(quit:) keyEquivalent:@""];
        quit.target = hp_host;
        item.menu = menu;
        hp_host.item = item;
    }
}

// The oldest link as "fn<TAB>source app<TAB>address".
int64_t hatpeg_take_link(uint8_t *buf, size_t cap) {
    @autoreleasepool {
        if (hp_links.count == 0) return 0;
        int64_t n = hp_copy(hp_links[0], buf, cap);
        if (n >= 0) [hp_links removeObjectAtIndex:0];
        return n;
    }
}

int64_t hatpeg_own_id(uint8_t *buf, size_t cap) {
    @autoreleasepool { return hp_copy(NSBundle.mainBundle.bundleIdentifier ?: @"", buf, cap); }
}

static NSURL *hp_app(const uint8_t *id, size_t len) {
    NSString *name = hp_text(id, len);
    return name.length ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:name] : nil;
}

static NSString *hp_name(NSURL *app) {
    NSString *name = [NSFileManager.defaultManager displayNameAtPath:app.path];
    if ([name.pathExtension isEqualToString:@"app"]) name = name.stringByDeletingPathExtension;
    return [[name componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet] componentsJoinedByString:@" "];
}

int32_t hatpeg_app_installed(const uint8_t *id, size_t len) {
    @autoreleasepool { return hp_app(id, len) ? 1 : 0; }
}

int64_t hatpeg_app_name(const uint8_t *id, size_t len, uint8_t *buf, size_t cap) {
    @autoreleasepool {
        NSURL *app = hp_app(id, len);
        return app ? hp_copy(hp_name(app), buf, cap) : 0;
    }
}

// Installed browsers as "bundle-id<TAB>name" lines. Terminals and other link apps also open https,
// but only browsers declare web browsing.
int64_t hatpeg_list_browsers(uint8_t *buf, size_t cap) {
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
            [out appendFormat:@"%@\t%@\n", name, hp_name(app)];
        }
        return hp_copy(out, buf, cap);
    }
}

// What the nine number keys type on the current keyboard, with nothing held, one line per key.
int64_t hatpeg_number_keys(uint8_t *buf, size_t cap) {
    @autoreleasepool {
        static const UInt16 codes[9] = { 18, 19, 20, 21, 23, 22, 26, 28, 25 };
        TISInputSourceRef source = TISCopyCurrentKeyboardLayoutInputSource();
        if (!source) return 0;
        CFDataRef data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData);
        NSMutableArray<NSString *> *lines = [NSMutableArray new];
        for (int i = 0; data && i < 9; i++) {
            UInt32 dead = 0; UniChar out[4]; UniCharCount n = 0;
            UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(data), codes[i], kUCKeyActionDown, 0,
                           LMGetKbdType(), kUCKeyTranslateNoDeadKeysMask, &dead, 4, &n, out);
            [lines addObject:[NSString stringWithCharacters:out length:n]];
        }
        CFRelease(source);
        return hp_copy([lines componentsJoinedByString:@"\n"], buf, cap);
    }
}

// Milliseconds since the last key press and the last click in any app, and whether a key other than
// Shift, Command and the like is down. None of this says which key, or needs a permission.
void hatpeg_typing(uint64_t *since_key, uint64_t *since_click, int32_t *down) {
    const CGEventSourceStateID all = kCGEventSourceStateCombinedSessionState;
    double click = MIN(hatpeg_since(all, kCGEventLeftMouseDown),
                       hatpeg_since(all, kCGEventRightMouseDown));
    *since_key = (uint64_t)(hatpeg_since(all, kCGEventKeyDown) * 1000.0);
    *since_click = (uint64_t)(click * 1000.0);
    *down = 0;
    for (CGKeyCode k = 0; k < 127; k++) {
        if (k >= 54 && k <= 63) continue;
        if (hatpeg_key_down(all, k)) *down = 1;
    }
}

int32_t hatpeg_is_dark(void) {
    @autoreleasepool {
        return [[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
            isEqualToString:NSAppearanceNameDarkAqua] ? 1 : 0;
    }
}

// Middle and top of the space for the picker, on the screen with the pointer.
void hatpeg_picker_place(float *x, float *y) {
    @autoreleasepool {
        NSScreen *screen = NSScreen.mainScreen;
        for (NSScreen *s in NSScreen.screens) if (NSMouseInRect(NSEvent.mouseLocation, s.frame, NO)) screen = s;
        NSRect area = screen ? screen.visibleFrame : NSMakeRect(0, 0, 1440, 900);
        *x = (float)round(NSMidX(area));
        *y = (float)round(NSMaxY(area) - NSHeight(area) * 0.18);
    }
}

// The picture of a window includes its shadow, so macOS must not add one.
void hatpeg_no_shadow(const uint8_t *title, size_t len) {
    @autoreleasepool {
        for (NSWindow *w in NSApp.windows) if ([w.title isEqualToString:hp_text(title, len)]) w.hasShadow = NO;
    }
}

int32_t hatpeg_command_down(void) {
    @autoreleasepool { return (NSEvent.modifierFlags & NSEventModifierFlagCommand) ? 1 : 0; }
}

void hatpeg_speak(const uint8_t *text, size_t len) {
    @autoreleasepool {
        NSAccessibilityPostNotificationWithUserInfo(NSApp, NSAccessibilityAnnouncementRequestedNotification,
            @{ NSAccessibilityAnnouncementKey: hp_text(text, len), NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh) });
    }
}

void hatpeg_copy_text(const uint8_t *text, size_t len) {
    @autoreleasepool {
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:hp_text(text, len) forType:NSPasteboardTypeString];
    }
}

void hatpeg_show_file(const uint8_t *path, size_t len) {
    @autoreleasepool { [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:hp_text(path, len)]]]; }
}

// Each line is "state<TAB>key<TAB>text"; state is x for ticked and - for not selectable. Returns the
// chosen line, or -1. macOS runs the menu, so arrows, typing a name, Esc and VoiceOver work as everywhere.
int64_t hatpeg_open_menu(const uint8_t *title, size_t title_len, const uint8_t *lines, size_t lines_len) {
    @autoreleasepool {
        NSWindow *window = nil;
        for (NSWindow *w in NSApp.windows) if ([w.title isEqualToString:hp_text(title, title_len)]) window = w;
        if (!window) return -1;
        NSMenu *menu = [NSMenu new];
        menu.autoenablesItems = NO;
        for (NSString *line in [hp_text(lines, lines_len) componentsSeparatedByString:@"\n"]) {
            NSArray<NSString *> *cells = [line componentsSeparatedByString:@"\t"];
            if (cells.count < 3) continue;
            NSMenuItem *item = [menu addItemWithTitle:cells[2] action:@selector(choose:) keyEquivalent:cells[1]];
            item.target = hp_host;
            item.tag = menu.numberOfItems - 1;
            item.enabled = ![cells[0] isEqualToString:@"-"];
            item.state = [cells[0] isEqualToString:@"x"] ? NSControlStateValueOn : NSControlStateValueOff;
        }
        hp_host.chosen = -1;
        NSPoint at = NSEvent.mouseLocation;
        if (!NSPointInRect(at, window.frame)) at = NSMakePoint(NSMidX(window.frame), NSMidY(window.frame));
        [menu popUpMenuPositioningItem:nil atLocation:at inView:nil];
        return hp_host.chosen;
    }
}
