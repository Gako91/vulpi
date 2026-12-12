// Darwin WKWebView shim for vulpi.webview (real Objective-C).
//
// Textually included by webview_darwin.c.v into V's generated
// translation unit on Darwin only (ADR 0006 Step 0 verdict: PASS).
// Plain-C ABI for V; all Objective-C objects stay inside this file
// under manual retain/release. Strings passed from V are UTF-8,
// NUL-terminated, and copied synchronously via NSString creation;
// V must not expect this code to retain them. Message text handed to
// the V callback is a strdup'd copy freed by this file immediately
// after the callback returns, so the callback must clone it.

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#include <stdlib.h>
#include <string.h>

// VulpiDarwinMessageCallback receives one strdup'd bridge message.
typedef void (*VulpiDarwinMessageCallback)(void *ctx, const char *text);

// VulpiDarwinBridgeHandler forwards WKScriptMessage bodies to V.
@interface VulpiDarwinBridgeHandler : NSObject <WKScriptMessageHandler>
@property(nonatomic, assign) VulpiDarwinMessageCallback callback;
@property(nonatomic, assign) void *ctx;
@end

@implementation VulpiDarwinBridgeHandler
- (void)userContentController:(WKUserContentController *)controller
       didReceiveScriptMessage:(WKScriptMessage *)message {
	(void)controller;
	// Mirror the Linux string guard: non-string bodies are dropped.
	if (![message.body isKindOfClass:[NSString class]]) {
		return;
	}
	if (self.callback == NULL || self.ctx == NULL) {
		return;
	}
	const char *utf8 = [(NSString *)message.body UTF8String];
	if (utf8 == NULL) {
		return;
	}
	char *copy = strdup(utf8);
	if (copy == NULL) {
		return;
	}
	self.callback(self.ctx, copy);
	free(copy);
}
@end

// VulpiDarwinWindowDelegate keeps the handle's closed flag in sync
// when the user closes the window via the red button.
typedef struct VulpiDarwinHandle VulpiDarwinHandle;

@interface VulpiDarwinWindowDelegate : NSObject <NSWindowDelegate>
@property(nonatomic, assign) VulpiDarwinHandle *handle;
- (void)trayShow:(id)sender;
- (void)trayQuit:(id)sender;
@end

struct VulpiDarwinHandle {
	NSWindow *window;
	WKWebView *webView;
	VulpiDarwinBridgeHandler *handler;
	VulpiDarwinWindowDelegate *delegate;
	void *ctx;
	int closed;
	int running;
	NSStatusItem *trayItem;
};

static void vulpi_darwin_stop_loop(void) {
	NSApplication *app = [NSApplication sharedApplication];
	[app stop:nil];
	NSEvent *dummy = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
	                                    location:NSZeroPoint modifierFlags:0
	                                   timestamp:0 windowNumber:0 context:nil
	                                     subtype:0 data1:0 data2:0];
	[app postEvent:dummy atStart:YES];
}

static void vulpi_darwin_remove_tray(VulpiDarwinHandle *handle) {
	if (handle->trayItem != nil) {
		[handle->trayItem setMenu:nil];
		[[NSStatusBar systemStatusBar] removeStatusItem:handle->trayItem];
		[handle->trayItem release];
		handle->trayItem = nil;
	}
}

@implementation VulpiDarwinWindowDelegate
- (BOOL)windowShouldClose:(NSWindow *)sender {
	if (self.handle != NULL && self.handle->trayItem != nil
	    && [self.handle->trayItem isVisible]) {
		[sender orderOut:nil];
		return NO;
	}
	return YES;
}

- (void)trayShow:(id)sender {
	(void)sender;
	if (self.handle == NULL || self.handle->closed) return;
	[self.handle->window deminiaturize:nil];
	[self.handle->window makeKeyAndOrderFront:nil];
	[[NSApplication sharedApplication] activateIgnoringOtherApps:YES];
}

- (void)trayQuit:(id)sender {
	(void)sender;
	if (self.handle == NULL) return;
	self.handle->closed = 1;
	vulpi_darwin_stop_loop();
}

- (void)windowWillClose:(NSNotification *)notification {
	(void)notification;
	if (self.handle != NULL) {
		self.handle->closed = 1;
	}
	// Wake NSApp so a blocked vulpi_darwin_run can return.
	if ([NSApplication sharedApplication] != nil) {
		[[NSApplication sharedApplication] stop:nil];
		NSEvent *dummy = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
		                                    location:NSZeroPoint
		                               modifierFlags:0
		                                   timestamp:0
		                                windowNumber:0
		                                     context:nil
		                                     subtype:0
		                                       data1:0
		                                       data2:0];
		[[NSApplication sharedApplication] postEvent:dummy atStart:YES];
	}
}
@end

// vulpi_darwin_gui_available reports whether a main display exists.
int vulpi_darwin_gui_available(void) {
	return CGMainDisplayID() != 0 ? 1 : 0;
}

// vulpi_darwin_create builds NSApp, NSWindow and WKWebView, registers
// the `vulpi` script message handler, and injects the bridge script
// at document start for all frames. Returns an opaque handle or NULL.
void *vulpi_darwin_create(const char *title, int width, int height,
    const char *bridge_script, const char *handler_name, int debug,
    VulpiDarwinMessageCallback callback, void *ctx) {
	NSApplication *app = [NSApplication sharedApplication];
	if (app == nil) {
		return NULL;
	}
	[app setActivationPolicy:NSApplicationActivationPolicyRegular];

	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)calloc(1, sizeof(VulpiDarwinHandle));
	if (handle == NULL) {
		return NULL;
	}
	handle->ctx = ctx;

	WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
	WKUserContentController *controller = [[WKUserContentController alloc] init];
	config.userContentController = controller;

	VulpiDarwinBridgeHandler *handler = [[VulpiDarwinBridgeHandler alloc] init];
	handler.callback = callback;
	handler.ctx = ctx;
	handle->handler = handler;
	NSString *name = handler_name != NULL
	    ? [NSString stringWithUTF8String:handler_name]
	    : @"vulpi";
	[controller addScriptMessageHandler:handler name:name];

	if (bridge_script != NULL) {
		NSString *source = [NSString stringWithUTF8String:bridge_script];
		if (source != nil) {
			WKUserScript *script = [[WKUserScript alloc]
			    initWithSource:source
			     injectionTime:WKUserScriptInjectionTimeAtDocumentStart
			  forMainFrameOnly:NO];
			[controller addUserScript:script];
			[script release];
		}
	}

	if (debug) {
		// Undocumented KVC key: must fail silently, never fail create.
		@try {
			[config.preferences setValue:@YES forKey:@"developerExtrasEnabled"];
		} @catch (NSException *exception) {
			(void)exception;
		}
	}

	NSRect frame = NSMakeRect(0, 0, width > 0 ? width : 1024,
	    height > 0 ? height : 768);
	WKWebView *webView = [[WKWebView alloc] initWithFrame:frame configuration:config];
	[config release];
	handle->webView = webView;
	if (webView == nil) {
		[handler release];
		free(handle);
		return NULL;
	}

	NSUInteger style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
	    | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
	NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
	                                               styleMask:style
	                                                 backing:NSBackingStoreBuffered
	                                                   defer:NO];
	if (window == nil) {
		[webView release];
		[handler release];
		free(handle);
		return NULL;
	}
	// V owns the allocated window until destroy, including after red-button close.
	[window setReleasedWhenClosed:NO];
	handle->window = window;

	VulpiDarwinWindowDelegate *delegate = [[VulpiDarwinWindowDelegate alloc] init];
	delegate.handle = handle;
	handle->delegate = delegate;
	window.delegate = delegate;

	if (title != NULL) {
		NSString *nsTitle = [NSString stringWithUTF8String:title];
		if (nsTitle != nil) {
			window.title = nsTitle;
		}
	}
	window.contentView = webView;
	[window center];
	[window makeKeyAndOrderFront:nil];
	[app activateIgnoringOtherApps:YES];
	return (void *)handle;
}

// vulpi_darwin_destroy removes the handler, closes the window, wakes
// the run loop, and releases every retained object. NULL-safe.
void vulpi_darwin_destroy(void *handle_ptr) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL) {
		return;
	}
	handle->closed = 1;
	vulpi_darwin_remove_tray(handle);
	// Disable the bridge before releasing anything it can reach.
	if (handle->handler != nil) {
		handle->handler.callback = NULL;
		handle->handler.ctx = NULL;
	}
	if (handle->webView != nil) {
		[handle->webView.configuration.userContentController
		    removeScriptMessageHandlerForName:@"vulpi"];
	}
	if (handle->window != nil) {
		handle->window.delegate = nil;
		[handle->window close];
	}
	if (handle->running) {
		NSApplication *app = [NSApplication sharedApplication];
		if (app != nil) {
			[app stop:nil];
			NSEvent *dummy = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
			                                    location:NSZeroPoint
			                               modifierFlags:0
			                                   timestamp:0
			                                windowNumber:0
			                                     context:nil
			                                     subtype:0
			                                       data1:0
			                                       data2:0];
			[app postEvent:dummy atStart:YES];
		}
	}
	if (handle->delegate != nil) {
		[handle->delegate release];
	}
	if (handle->webView != nil) {
		[handle->webView release];
	}
	if (handle->window != nil) {
		[handle->window release];
	}
	if (handle->handler != nil) {
		[handle->handler release];
	}
	free(handle);
}

// vulpi_darwin_navigate loads `url` in the web view.
void vulpi_darwin_navigate(void *handle_ptr, const char *url) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->webView == nil || url == NULL) {
		return;
	}
	NSString *text = [NSString stringWithUTF8String:url];
	NSURL *nsUrl = text != nil ? [NSURL URLWithString:text] : nil;
	if (nsUrl == nil) {
		return;
	}
	[handle->webView loadRequest:[NSURLRequest requestWithURL:nsUrl]];
}

// vulpi_darwin_eval evaluates `script` fire-and-forget.
void vulpi_darwin_eval(void *handle_ptr, const char *script) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->webView == nil || script == NULL) {
		return;
	}
	NSString *source = [NSString stringWithUTF8String:script];
	if (source == nil) {
		return;
	}
	[handle->webView evaluateJavaScript:source completionHandler:nil];
}

// vulpi_darwin_set_title sets the NSWindow title.
void vulpi_darwin_set_title(void *handle_ptr, const char *title) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->window == nil || title == NULL) {
		return;
	}
	NSString *text = [NSString stringWithUTF8String:title];
	if (text != nil) {
		handle->window.title = text;
	}
}

// vulpi_darwin_is_closed reports the handle's closed flag.
int vulpi_darwin_is_closed(void *handle_ptr) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL) {
		return 1;
	}
	return handle->closed ? 1 : 0;
}

// vulpi_darwin_run runs the NSApplication run loop until stop/close.
void vulpi_darwin_run(void *handle_ptr) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->closed) {
		return;
	}
	NSApplication *app = [NSApplication sharedApplication];
	if (app == nil) {
		return;
	}
	handle->running = 1;
	[app run];
	handle->running = 0;
}

/* Run a regular Cocoa application with an optional menu-bar status item.
 * A native menu provides explicit Show and Quit actions. The existing
 * delegate owns no extra window; the same WKWebView survives orderOut.
 */
int vulpi_darwin_run_tray(void *handle_ptr, const char *icon_name,
                         const char *tooltip) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->closed || handle->running
	    || handle->trayItem != nil || ![NSThread isMainThread]) return 0;
	NSString *name = [NSString stringWithUTF8String:icon_name];
	NSString *tip = [NSString stringWithUTF8String:tooltip];
	if (name == nil || tip == nil) return 0;
	if ([name isEqualToString:@"application-x-executable"]) name = @"app.fill";
	NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:tip];
	if (image == nil) image = [NSImage imageNamed:name];
	if (image == nil) return 0;
	NSStatusItem *item = [[NSStatusBar systemStatusBar]
	    statusItemWithLength:NSSquareStatusItemLength];
	if (item == nil || item.button == nil) {
		if (item != nil) [[NSStatusBar systemStatusBar] removeStatusItem:item];
		return 0;
	}
	handle->trayItem = [item retain];
	// Do not allow the user to accidentally remove the only restore control.
	item.behavior = 0;
	NSImage *icon = [image copy];
	[icon setTemplate:YES];
	item.button.image = icon;
	[icon release];
	item.button.toolTip = tip;
	NSMenu *menu = [[NSMenu alloc] initWithTitle:tip];
	NSMenuItem *show = [[NSMenuItem alloc] initWithTitle:@"Show"
	    action:@selector(trayShow:) keyEquivalent:@""];
	show.target = handle->delegate;
	[menu addItem:show];
	[show release];
	NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"Quit"
	    action:@selector(trayQuit:) keyEquivalent:@""];
	quit.target = handle->delegate;
	[menu addItem:quit];
	[quit release];
	item.menu = menu;
	[menu release];
	vulpi_darwin_run(handle);
	vulpi_darwin_remove_tray(handle);
	return 1;
}
