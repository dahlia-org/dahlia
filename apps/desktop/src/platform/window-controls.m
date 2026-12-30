#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// Electrobun destroys the WebView before it asks whether quitting is allowed.
// Route user closes of the main window through the same path as Cmd+Q.
@interface DahliaMainWindowDelegate : NSObject <NSWindowDelegate>
@property(nonatomic, weak) id<NSWindowDelegate> original;
@property(nonatomic) void (*requestQuit)(void);
@end

@implementation DahliaMainWindowDelegate
- (BOOL)windowShouldClose:(NSWindow *)sender {
    self.requestQuit();
    return NO;
}
- (BOOL)respondsToSelector:(SEL)selector {
    return [super respondsToSelector:selector] || [self.original respondsToSelector:selector];
}
- (id)forwardingTargetForSelector:(SEL)selector {
    return self.original;
}
@end

void configureWindowControls(NSWindow *window, void (*requestQuit)(void)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        static DahliaMainWindowDelegate *delegate;
        delegate = [DahliaMainWindowDelegate new];
        delegate.original = window.delegate;
        delegate.requestQuit = requestQuit;
        window.delegate = delegate;

        // Match the 52pt workspace bar while keeping the native buttons and hit testing.
        window.toolbarStyle = NSWindowToolbarStyleUnified;
        window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"DahliaWorkspace"];
        window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
        [window layoutIfNeeded];

        NSWindowButton controls[] = {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton};
        for (int i = 0; i < 3; i++) {
            NSButton *button = [window standardWindowButton:controls[i]];
            NSRect bounds = button.bounds;
            // Electrobun's older SDK draws a 12pt light inside a 14×16pt frame.
            if (NSEqualSizes(button.frame.size, NSMakeSize(14, 16))) {
                button.frame = NSMakeRect(NSMinX(button.frame), NSMidY(button.frame) - 9, 16, 18);
                button.bounds = bounds;
            }
        }
    });
}

// Keep the Bun sampling loop running while the user decides whether to stop a Drive upload.
void confirmWindowQuit(NSWindow *window, const char *title, const char *message,
                       const char *stop, const char *cancel, void (*answer)(int32_t)) {
    NSString *heading = @(title), *body = @(message), *stopLabel = @(stop), *cancelLabel = @(cancel);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSAlert *alert = [NSAlert new];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = heading;
        alert.informativeText = body;
        NSButton *stopButton = [alert addButtonWithTitle:stopLabel];
        stopButton.hasDestructiveAction = YES;
        stopButton.keyEquivalent = @"";
        NSButton *cancelButton = [alert addButtonWithTitle:cancelLabel];
        cancelButton.keyEquivalent = @"\r";
        // A button has only one key equivalent. Escape also cancels this sheet.
        id escape = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
            if (event.window != alert.window || ![event.charactersIgnoringModifiers isEqualToString:@"\033"]) return event;
            [cancelButton performClick:nil];
            return nil;
        }];
        [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
            [NSEvent removeMonitor:escape];
            answer(response == NSAlertFirstButtonReturn);
        }];
    });
}

// Access the panel only on the AppKit thread. Bun receives the result on its own thread.
static NSOpenPanel *exportPanel;

void chooseExportPath(NSWindow *window, int clientFile, void (*answer)(char *)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        exportPanel = panel;
        panel.canChooseFiles = clientFile;
        panel.canChooseDirectories = !clientFile;
        if (clientFile) panel.allowedContentTypes = @[UTTypeJSON];
        panel.allowsMultipleSelection = NO;
        panel.canCreateDirectories = !clientFile;
        [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
            exportPanel = nil;
            NSString *path = response == NSModalResponseOK ? panel.URL.path : nil;
            answer(path ? strdup(path.UTF8String) : NULL);
        }];
    });
}

void freeExportPath(char *path) {
    free(path);
}

void cancelExportPath(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ [exportPanel cancel:nil]; });
}
