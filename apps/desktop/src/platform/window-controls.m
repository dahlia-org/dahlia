#import <AppKit/AppKit.h>

void configureWindowControls(NSWindow *window) {
    dispatch_async(dispatch_get_main_queue(), ^{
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
