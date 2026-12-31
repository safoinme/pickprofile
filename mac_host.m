// The small part of PickProfile that only macOS can do. It reports facts and decides nothing.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <ServiceManagement/ServiceManagement.h>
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
static bool hp_role_asked;
static int hp_role_round;  // an old question must not answer for a new one
static bool hp_choosing;   // a window of macOS that PickProfile opened has the keyboard

// What macOS knows about the keyboard. The test copy puts its own answers here, because a script cannot
// press real keys.
double (*pickprofile_since)(CGEventSourceStateID, CGEventType) = CGEventSourceSecondsSinceLastEventType;
bool (*pickprofile_key_down)(CGEventSourceStateID, CGKeyCode) = CGEventSourceKeyState;
CGEventFlags (*pickprofile_flags)(CGEventSourceStateID) = CGEventSourceFlagsState;
static bool hp_is_key(NSWindow *w) { return w.keyWindow; }
bool (*pickprofile_is_key)(NSWindow *) = hp_is_key;

// Shared with MacAction in mac.blood.
enum { HP_LOOK_CHANGED = 1, HP_WOKE = 2, HP_QUIT = 3, HP_SCREENS_CHANGED = 4, HP_TOGGLE_PANEL = 5, HP_SHOW_PANEL = 6,
       HP_PANEL_LOST_KEYS = 7, HP_ROLE_ANSWERED = 8 };

static void hp_push(int32_t action) {
    [hp_actions addObject:@(action)];
    hp_wake();
}

int32_t pickprofile_take_action(void) {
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

// What changes this Mac, or asks the person in a window of macOS. The test copy puts stand-ins here.
static NSURL *hp_handler(NSString *scheme) {
    return [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:[NSURL URLWithString:[scheme stringByAppendingString:@"://example.com"]]];
}
static void hp_set_handler(NSURL *app, void (^done)(void)) {
    NSWorkspace *space = NSWorkspace.sharedWorkspace;
    int round = hp_role_round;
    [space setDefaultApplicationAtURL:app toOpenURLsWithScheme:@"http" completionHandler:^(NSError *no) {
        // macOS answers on a thread of its own.
        dispatch_async(dispatch_get_main_queue(), ^{
            if (no) { done(); return; }
            // Someone cancelled and asked for something else meanwhile.
            if (round != hp_role_round) return;
            [NSWorkspace.sharedWorkspace setDefaultApplicationAtURL:app toOpenURLsWithScheme:@"https" completionHandler:^(NSError *also) {
                (void)also;
                dispatch_async(dispatch_get_main_queue(), done);
            }];
        });
    }];
}
static bool hp_login(void) { return SMAppService.mainAppService.status == SMAppServiceStatusEnabled; }
static bool hp_set_login(bool on) {
    SMAppService *me = SMAppService.mainAppService;
    return on ? [me registerAndReturnError:nil] : [me unregisterAndReturnError:nil];
}
static EventHotKeyRef hp_key;
static bool hp_set_key(uint32_t code) {
    if (hp_key) { UnregisterEventHotKey(hp_key); hp_key = NULL; }
    if (code == UINT32_MAX) return true;
    return RegisterEventHotKey(code, cmdKey | controlKey, (EventHotKeyID){ 'PkPr', 1 }, GetApplicationEventTarget(), 0, &hp_key) == noErr;
}
static NSURL *hp_folder(NSURL *at, NSString *message) {
    NSOpenPanel *open = [NSOpenPanel openPanel];
    open.canChooseDirectories = YES;
    open.canChooseFiles = NO;
    open.directoryURL = at;
    open.message = message;
    open.prompt = @"Allow Access";
    open.level = NSPopUpMenuWindowLevel;
    [NSApp activateIgnoringOtherApps:YES];
    return [open runModal] == NSModalResponseOK ? open.URL : nil;
}
NSURL *(*pickprofile_handler)(NSString *) = hp_handler;
void (*pickprofile_set_handler)(NSURL *, void (^)(void)) = hp_set_handler;
bool (*pickprofile_login)(void) = hp_login;
bool (*pickprofile_change_login)(bool) = hp_set_login;
bool (*pickprofile_set_key)(uint32_t) = hp_set_key;
NSURL *(*pickprofile_folder)(NSURL *, NSString *) = hp_folder;
static void hp_reveal(NSURL *file) { [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[file]]; }
void (*pickprofile_reveal)(NSURL *) = hp_reveal;
static double hp_panel_lost = -1;
static int32_t hp_click_command;

static NSWindow *hp_window(const uint8_t *title, size_t len) {
    for (NSWindow *w in NSApp.windows) if ([w.title isEqualToString:hp_text(title, len)]) return w;
    return nil;
}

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
    BOOL fn = (pickprofile_flags(kCGEventSourceStateCombinedSessionState) & kCGEventFlagMaskSecondaryFn) != 0;
    [hp_links addObject:[NSString stringWithFormat:@"%d\t%@\t%@", fn, real ? (app.bundleIdentifier ?: @"") : @"", url]];
    hp_wake();
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    (void)path; (void)object; (void)change; (void)context;
    hp_push(HP_LOOK_CHANGED);
}
// Clicking the icon takes the keyboard from the open panel, which closes it. That click must not open it again.
- (void)icon:(id)sender { (void)sender; if (NSProcessInfo.processInfo.systemUptime - hp_panel_lost > 0.3) hp_push(HP_TOGGLE_PANEL); }
- (void)reopen:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply { (void)event; (void)reply; hp_push(HP_SHOW_PANEL); }
- (void)choose:(NSMenuItem *)item { self.chosen = item.tag; }
@end

// Call before the first window. Links that started the app arrive once it has launched.
void pickprofile_install(void) {
    @autoreleasepool {
        if (hp_host) return;
        hp_host = [HPHost new];
        hp_links = [NSMutableArray new];
        hp_actions = [NSMutableArray new];
        [NSApplication sharedApplication];
        [NSAppleEventManager.sharedAppleEventManager setEventHandler:hp_host andSelector:@selector(link:reply:)
                                                       forEventClass:kInternetEventClass andEventID:kAEGetURL];
        // A panel can join another app's full screen only if PickProfile has no Dock icon by then. Blood
        // gives it one just before this.
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillFinishLaunchingNotification object:nil queue:nil
            usingBlock:^(NSNotification *note) { (void)note; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory]; }];
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidWakeNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { (void)note; hp_push(HP_WOKE); }];
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { (void)note; hp_push(HP_SCREENS_CHANGED); }];
        [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidResignKeyNotification object:nil queue:nil
            usingBlock:^(NSNotification *note) {
                hp_wake();
                if (hp_choosing || ![[note.object title] isEqualToString:@"PickProfile panel"]) return;
                hp_panel_lost = NSProcessInfo.processInfo.systemUptime;
                hp_push(HP_PANEL_LOST_KEYS);
            }];
        // Someone can close the question of macOS without answering it. Then our window gets the keyboard back.
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:nil
            usingBlock:^(NSNotification *note) {
                (void)note;
                int round = hp_role_round;
                if (hp_role_asked) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                    // The question about https can be open by now.
                    if (hp_role_asked && round == hp_role_round && NSApp.active) { hp_role_asked = false; hp_push(HP_ROLE_ANSWERED); }
                });
            }];
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseUp handler:^NSEvent *(NSEvent *e) {
            hp_click_command = (e.modifierFlags & NSEventModifierFlagCommand) ? 1 : 0;
            return e;
        }];
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { (void)note; hp_push(HP_LOOK_CHANGED); }];
        [NSApp addObserver:hp_host forKeyPath:@"effectiveAppearance" options:0 context:NULL];
    }
}

static OSStatus hp_key_pressed(EventHandlerCallRef next, EventRef event, void *context) {
    (void)next; (void)event; (void)context;
    hp_push(HP_TOGGLE_PANEL);
    return noErr;
}

void pickprofile_install_menu_bar(void) {
    @autoreleasepool {
        if (hp_host.item) return;
        NSStatusItem *item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        item.button.target = hp_host;
        item.button.action = @selector(icon:);
        [item.button sendActionOn:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown];
        hp_host.item = item;
        // Blood gives the hidden app menu ⌘Q and ⌘H. In the picker those were meant for another app.
        for (NSMenuItem *top in NSApp.mainMenu.itemArray) for (NSMenuItem *i in top.submenu.itemArray)
            if ([i.keyEquivalent isEqualToString:@"q"] || [i.keyEquivalent isEqualToString:@"h"]) i.keyEquivalent = @"";
        EventTypeSpec pressed = { kEventClassKeyboard, kEventHotKeyPressed };
        InstallApplicationEventHandler(&hp_key_pressed, 1, &pressed, NULL, NULL);
        // Opening PickProfile again from the Finder.
        [NSAppleEventManager.sharedAppleEventManager setEventHandler:hp_host andSelector:@selector(reopen:reply:)
                                                       forEventClass:kCoreEventClass andEventID:kAEReopenApplication];
    }
}

// The pointers in the menu bar: 0 plain, 1 with a dot for links not opened, 2 crossed out when not all links come here.
static NSImage *hp_icon(int32_t state) {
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
        NSImage *image = hp_icon(state);
        image.template = YES;
        NSString *label = @[@"PickProfile", @"PickProfile, links not opened", @"PickProfile, links open in another app"][state];
        image.accessibilityDescription = label;
        hp_host.item.button.image = image;
        hp_host.item.button.toolTip = label;
    }
}

// The oldest link as "fn<TAB>source app<TAB>address".
int64_t pickprofile_take_link(uint8_t *buf, size_t cap) {
    @autoreleasepool {
        if (hp_links.count == 0) return 0;
        int64_t n = hp_copy(hp_links[0], buf, cap);
        if (n >= 0) [hp_links removeObjectAtIndex:0];
        return n;
    }
}

int64_t pickprofile_own_id(uint8_t *buf, size_t cap) {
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

int32_t pickprofile_app_installed(const uint8_t *id, size_t len) {
    @autoreleasepool { return hp_app(id, len) ? 1 : 0; }
}

int64_t pickprofile_app_name(const uint8_t *id, size_t len, uint8_t *buf, size_t cap) {
    @autoreleasepool {
        NSURL *app = hp_app(id, len);
        return app ? hp_copy(hp_name(app), buf, cap) : 0;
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
            [out appendFormat:@"%@\t%@\n", name, hp_name(app)];
        }
        return hp_copy(out, buf, cap);
    }
}

// The keyboard's letters. Chinese, Japanese and Korean input has none of its own, so it answers with the
// Latin keyboard behind it. Release `source` afterwards.
static CFDataRef hp_layout(TISInputSourceRef *source) {
    *source = TISCopyCurrentKeyboardLayoutInputSource();
    CFDataRef data = *source ? TISGetInputSourceProperty(*source, kTISPropertyUnicodeKeyLayoutData) : NULL;
    if (data) return data;
    if (*source) CFRelease(*source);
    *source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
    return *source ? TISGetInputSourceProperty(*source, kTISPropertyUnicodeKeyLayoutData) : NULL;
}

static NSString *hp_typed(CFDataRef layout, UInt16 code) {
    UInt32 dead = 0; UniChar out[4]; UniCharCount n = 0;
    UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(layout), code, kUCKeyActionDown, 0, LMGetKbdType(),
                   kUCKeyTranslateNoDeadKeysMask, &dead, 4, &n, out);
    return [NSString stringWithCharacters:out length:n];
}

// ⌃⌘ and a letter, or "off". Finds the key that types the letter on this keyboard.
int32_t pickprofile_set_shortcut(const uint8_t *letter, size_t len) {
    @autoreleasepool {
        NSString *want = hp_text(letter, len).lowercaseString;
        if ([want isEqualToString:@"off"]) return pickprofile_set_key(UINT32_MAX) ? 1 : 0;
        uint32_t code = 37;
        TISInputSourceRef source;
        CFDataRef data = hp_layout(&source);
        for (UInt16 k = 0; data && k < 50; k++) if ([hp_typed(data, k) isEqualToString:want]) { code = k; break; }
        if (source) CFRelease(source);
        return pickprofile_set_key(code) ? 1 : 0;
    }
}

static BOOL hp_is(NSURL *app, NSString *own) {
    return own && app && [[NSBundle bundleWithURL:app].bundleIdentifier caseInsensitiveCompare:own] == NSOrderedSame;
}
static BOOL hp_is_me(NSURL *app) { return hp_is(app, NSBundle.mainBundle.bundleIdentifier); }

// How many of http and https that app opens.
int32_t pickprofile_opens_links(const uint8_t *id, size_t len) {
    @autoreleasepool { return hp_is(pickprofile_handler(@"http"), hp_text(id, len)) + hp_is(pickprofile_handler(@"https"), hp_text(id, len)); }
}

// How many of http and https come here.
int32_t pickprofile_has_role(void) {
    @autoreleasepool { return hp_is_me(pickprofile_handler(@"http")) + hp_is_me(pickprofile_handler(@"https")); }
}

// "bundle-id<TAB>name" of the app that opens links. With only one of http and https here, it names the other's.
int64_t pickprofile_link_holder(uint8_t *buf, size_t cap) {
    @autoreleasepool {
        NSURL *app = pickprofile_handler(@"https");
        if (hp_is_me(app)) app = pickprofile_handler(@"http");
        NSString *name = app ? [NSBundle bundleWithURL:app].bundleIdentifier : nil;
        return name ? hp_copy([NSString stringWithFormat:@"%@\t%@", name, hp_name(app)], buf, cap) : 0;
    }
}

static void hp_ask_role(NSURL *app) {
    int round = ++hp_role_round;
    hp_role_asked = app != nil;
    if (!app) { hp_push(HP_ROLE_ANSWERED); return; }
    pickprofile_set_handler(app, ^{
        // An answer to an older question says nothing about this one.
        if (round != hp_role_round) return;
        hp_role_asked = false;
        hp_push(HP_ROLE_ANSWERED);
    });
}
void pickprofile_take_role(void) { @autoreleasepool { hp_ask_role(NSBundle.mainBundle.bundleURL); } }
void pickprofile_give_role(const uint8_t *id, size_t len) { @autoreleasepool { hp_ask_role(hp_app(id, len)); } }

int32_t pickprofile_starts_at_login(void) { @autoreleasepool { return pickprofile_login() ? 1 : 0; } }
int32_t pickprofile_set_login(int32_t on) { @autoreleasepool { return pickprofile_change_login(on != 0) ? 1 : 0; } }

int64_t pickprofile_own_path(uint8_t *buf, size_t cap) { @autoreleasepool { return hp_copy(NSBundle.mainBundle.bundlePath, buf, cap); } }

int64_t pickprofile_choose_folder(const uint8_t *path, size_t path_len, const uint8_t *message, size_t message_len, uint8_t *buf, size_t cap) {
    @autoreleasepool {
        static NSString *chosen;
        if (chosen.length == 0) {
            NSWindow *asking = NSApp.keyWindow;
            hp_choosing = true;
            chosen = pickprofile_folder([NSURL fileURLWithPath:hp_text(path, path_len) isDirectory:YES], hp_text(message, message_len)).path ?: @"";
            [asking makeKeyAndOrderFront:nil];
            hp_choosing = false;
        }
        int64_t n = hp_copy(chosen, buf, cap);
        if (n >= 0) chosen = nil;
        return n;
    }
}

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
        [hp_window(title, len) makeKeyAndOrderFront:nil];
    }
}

// What the nine number keys type on the current keyboard, with nothing held, one line per key.
int64_t pickprofile_number_keys(uint8_t *buf, size_t cap) {
    @autoreleasepool {
        static const UInt16 codes[9] = { 18, 19, 20, 21, 23, 22, 26, 28, 25 };
        TISInputSourceRef source;
        CFDataRef data = hp_layout(&source);
        NSMutableArray<NSString *> *lines = [NSMutableArray new];
        for (int i = 0; data && i < 9; i++) {
            [lines addObject:hp_typed(data, codes[i])];
        }
        if (source) CFRelease(source);
        return hp_copy([lines componentsJoinedByString:@"\n"], buf, cap);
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
        hp_window(title, len).hasShadow = NO;
    }
}

// Above the menu bar, the Dock and windows that other apps keep on top. Menus and alerts still go over it.
// Messages go over the picker and the panel.
void pickprofile_on_top(const uint8_t *title, size_t len) {
    @autoreleasepool {
        NSWindow *window = hp_window(title, len);
        window.level = NSStatusWindowLevel + ([window.title isEqualToString:@"PickProfile notice"] ? 1 : 0);
    }
}

// Whether ⌘ was down at the last click, even if it was let go since.
int32_t pickprofile_click_command(void) { return hp_click_command; }

void pickprofile_fit_window(const uint8_t *title, size_t len, float w, float h) {
    @autoreleasepool {
        NSWindow *window = hp_window(title, len);
        window.styleMask &= ~NSWindowStyleMaskResizable;
        NSRect old = window.frame, new = [window frameRectForContentRect:NSMakeRect(0, 0, w, h)];
        if (NSEqualSizes(old.size, new.size)) return;
        [window setFrame:NSMakeRect(old.origin.x, NSMaxY(old) - new.size.height, new.size.width, new.size.height) display:YES];
    }
}

int32_t pickprofile_has_keys(const uint8_t *title, size_t len) {
    @autoreleasepool { return pickprofile_is_key(hp_window(title, len)) ? 1 : 0; }
}

// Middle and top of the panel's card, and the space below that. macOS moves an icon that does not fit off the screen or behind the notch.
void pickprofile_panel_place(float width, float *x, float *y, float *room) {
    @autoreleasepool {
        NSWindow *icon = hp_host.item.button.window;
        NSScreen *screen = icon.screen;
        NSRect at = icon.frame;
        if (!screen || at.size.width < 1 || !(icon.occlusionState & NSWindowOcclusionStateVisible)) {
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
    @autoreleasepool { return hp_copy([NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] ?: @"", buf, cap); }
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
            hp_choosing = true;
            [NSApp activateIgnoringOtherApps:YES];
            NSModalResponse answer = [open runModal];
            [hp_window(title, len) makeKeyAndOrderFront:nil];
            hp_choosing = false;
            if (answer != NSModalResponseOK) return 0;
            chosen = [NSBundle bundleWithURL:open.URL].bundleIdentifier ?: @"";
        }
        int64_t n = hp_copy(chosen, buf, cap);
        if (n >= 0) chosen = nil;
        return n;
    }
}

int32_t pickprofile_command_down(void) {
    @autoreleasepool { return (NSEvent.modifierFlags & NSEventModifierFlagCommand) ? 1 : 0; }
}

void pickprofile_speak(const uint8_t *text, size_t len) {
    @autoreleasepool {
        NSAccessibilityPostNotificationWithUserInfo(NSApp, NSAccessibilityAnnouncementRequestedNotification,
            @{ NSAccessibilityAnnouncementKey: hp_text(text, len), NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh) });
    }
}

void pickprofile_copy_text(const uint8_t *text, size_t len) {
    @autoreleasepool {
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:hp_text(text, len) forType:NSPasteboardTypeString];
    }
}

void pickprofile_show_file(const uint8_t *path, size_t len) {
    @autoreleasepool { pickprofile_reveal([NSURL fileURLWithPath:hp_text(path, len)]); }
}

// Each line is "state<TAB>key<TAB>text"; state is x for ticked and - for not selectable. Returns the
// chosen line, or -1. macOS runs the menu, so arrows, typing a name, Esc and VoiceOver work as everywhere.
int64_t pickprofile_open_menu(const uint8_t *title, size_t title_len, const uint8_t *lines, size_t lines_len) {
    @autoreleasepool {
        NSWindow *window = hp_window(title, title_len);
        if (!window) return -1;
        NSMenu *menu = [NSMenu new];
        menu.autoenablesItems = NO;
        for (NSString *line in [hp_text(lines, lines_len) componentsSeparatedByString:@"\n"]) {
            NSArray<NSString *> *cells = [line componentsSeparatedByString:@"\t"];
            if (cells.count < 3) continue;
            if ([cells[2] isEqualToString:@"-"]) { [menu addItem:NSMenuItem.separatorItem]; continue; }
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
