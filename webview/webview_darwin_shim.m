// Darwin WKWebView shim for vulpi.webview (real Objective-C).
//
// Textually included by webview_darwin.c.v into V's generated
// translation unit on Darwin only (ADR 0006 Step 0 verdict: PASS).
// Plain-C ABI for V; all Objective-C objects stay inside this file
// under manual retain/release. Strings passed from V are UTF-8,
// NUL-terminated, and copied synchronously via NSString creation;
// V must not expect this code to retain them.

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include "menu_native.h"

// VulpiDarwinMessageCallback receives one strdup'd bridge message and origin.
typedef void (*VulpiDarwinMessageCallback)(void *ctx, const char *text, const char *origin);

// VulpiDarwinSchemeCallback handles a custom `vulpi://` URL scheme request synchronously.
typedef void (*VulpiDarwinSchemeCallback)(void *ctx, void *task_ptr, const char *uri);

// VulpiDarwinNavCallback returns 1 to allow navigation/popup, 0 to cancel.
typedef int (*VulpiDarwinNavCallback)(void *ctx, const char *url, int is_popup);

// VulpiDarwinEvalCallback receives the eval_result outcome.
typedef void (*VulpiDarwinEvalCallback)(unsigned long long eval_id, const char *result, const char *err_msg);

// VulpiDarwinDispatchFn runs a task on the Darwin main queue.
typedef void (*VulpiDarwinDispatchFn)(void *data);

static int g_darwin_open_windows = 0;

// VulpiDarwinBridgeHandler forwards WKScriptMessage bodies and frame origins to V.
@interface VulpiDarwinBridgeHandler : NSObject <WKScriptMessageHandler>
@property(nonatomic, assign) VulpiDarwinMessageCallback callback;
@property(nonatomic, assign) void *ctx;
@property(nonatomic, assign) int maxPayloadBytes;
@end

@implementation VulpiDarwinBridgeHandler
- (void)userContentController:(WKUserContentController *)controller
       didReceiveScriptMessage:(WKScriptMessage *)message {
	(void)controller;
	if (![message.body isKindOfClass:[NSString class]]) {
		return;
	}
	if (self.callback == NULL || self.ctx == NULL) {
		return;
	}
	NSString *bodyStr = (NSString *)message.body;
	if (self.maxPayloadBytes > 0 &&
	    [bodyStr lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > (NSUInteger)self.maxPayloadBytes) {
		return;
	}
	const char *utf8 = [bodyStr UTF8String];
	if (utf8 == NULL) {
		return;
	}
	char *copy = strdup(utf8);
	if (copy == NULL) {
		return;
	}
	NSString *originStr = @"";
	WKFrameInfo *frameInfo = message.frameInfo;
	if (frameInfo != nil && frameInfo.securityOrigin != nil) {
		WKSecurityOrigin *sec = frameInfo.securityOrigin;
		NSString *proto = sec.protocol != nil ? [sec.protocol lowercaseString] : @"";
		if ([proto isEqualToString:@"file"]) {
			originStr = @"file://";
		} else if ([proto isEqualToString:@"about"]) {
			originStr = @"about:blank";
		} else if (sec.host != nil && [sec.host length] > 0) {
			if (sec.port > 0) {
				originStr = [NSString stringWithFormat:@"%@://%@:%ld", proto, sec.host, (long)sec.port];
			} else {
				originStr = [NSString stringWithFormat:@"%@://%@", proto, sec.host];
			}
		} else if ([proto length] > 0) {
			originStr = [NSString stringWithFormat:@"%@://", proto];
		}
	}
	const char *originUtf8 = [originStr UTF8String];
	char *originCopy = strdup(originUtf8 != NULL ? originUtf8 : "");
	self.callback(self.ctx, copy, originCopy != NULL ? originCopy : "");
	free(copy);
	if (originCopy != NULL) {
		free(originCopy);
	}
}
@end

// VulpiDarwinSchemeHandler forwards `vulpi://` scheme requests to V.
@interface VulpiDarwinSchemeHandler : NSObject <WKURLSchemeHandler>
@property(nonatomic, assign) VulpiDarwinSchemeCallback schemeCallback;
@property(nonatomic, assign) void *ctx;
@end

@implementation VulpiDarwinSchemeHandler
- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {
	(void)webView;
	if (self.schemeCallback == NULL) {
		NSError *err = [NSError errorWithDomain:@"vulpi.protocol"
		                                   code:500
		                               userInfo:@{NSLocalizedDescriptionKey: @"scheme handler not configured"}];
		[urlSchemeTask didFailWithError:err];
		return;
	}
	NSString *uri = urlSchemeTask.request.URL.absoluteString;
	const char *utf8 = uri != nil ? [uri UTF8String] : "";
	self.schemeCallback(self.ctx, (void *)urlSchemeTask, utf8 != NULL ? utf8 : "");
}

- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {
	(void)webView;
	(void)urlSchemeTask;
}
@end

typedef struct VulpiDarwinHandle VulpiDarwinHandle;

@interface VulpiDarwinWindowDelegate : NSObject <NSWindowDelegate>
@property(nonatomic, assign) VulpiDarwinHandle *handle;
- (void)trayShow:(id)sender;
- (void)trayQuit:(id)sender;
@end

@interface VulpiDarwinNavDelegate : NSObject <WKNavigationDelegate, WKUIDelegate>
@property(nonatomic, assign) VulpiDarwinNavCallback navCallback;
@property(nonatomic, assign) void *ctx;
@end

struct VulpiDarwinHandle {
	NSWindow *window;
	NSMenu *menu;
	WKWebView *webView;
	VulpiDarwinBridgeHandler *handler;
	VulpiDarwinSchemeHandler *schemeHandler;
	VulpiDarwinWindowDelegate *delegate;
	VulpiDarwinNavDelegate *navDelegate;
	NSString *handlerName;
	void *ctx;
	int closed;
	int counted_closed;
	int exit_on_last;
	int running;
	NSStatusItem *trayItem;
};

static void vulpi_darwin_stop_loop(void) {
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

static void vulpi_darwin_remove_tray(VulpiDarwinHandle *handle) {
	if (handle != NULL && handle->trayItem != nil) {
		[handle->trayItem setMenu:nil];
		[[NSStatusBar systemStatusBar] removeStatusItem:handle->trayItem];
		[handle->trayItem release];
		handle->trayItem = nil;
	}
}

static void vulpi_darwin_maybe_stop_app(VulpiDarwinHandle *handle) {
	if (handle == NULL || handle->counted_closed) {
		return;
	}
	handle->counted_closed = 1;
	if (g_darwin_open_windows > 0) {
		g_darwin_open_windows--;
	}
	if (g_darwin_open_windows == 0 && handle->exit_on_last) {
		vulpi_darwin_stop_loop();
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
		if (self.handle->menu != nil && [NSApp mainMenu] == self.handle->menu) {
			[NSApp setMainMenu:nil];
		}
		vulpi_darwin_maybe_stop_app(self.handle);
	}
}
@end

@implementation VulpiDarwinNavDelegate
- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
                    decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
	(void)webView;
	if (self.navCallback == NULL) {
		decisionHandler(WKNavigationActionPolicyAllow);
		return;
	}
	NSString *url = navigationAction.request.URL.absoluteString;
	const char *utf8 = url != nil ? [url UTF8String] : "";
	int allowed = self.navCallback(self.ctx, utf8 != NULL ? utf8 : "", 0);
	decisionHandler(allowed ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

- (WKWebView *)webView:(WKWebView *)webView
    createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
               forNavigationAction:(WKNavigationAction *)navigationAction
                    windowFeatures:(WKWindowFeatures *)windowFeatures {
	(void)webView;
	(void)configuration;
	(void)windowFeatures;
	// Deny external popups by default unless explicitly permitted.
	if (self.navCallback != NULL) {
		NSString *url = navigationAction.request.URL.absoluteString;
		const char *utf8 = url != nil ? [url UTF8String] : "";
		int allowed = self.navCallback(self.ctx, utf8 != NULL ? utf8 : "", 1);
		if (allowed && navigationAction.request != nil) {
			[webView loadRequest:navigationAction.request];
		}
	}
	return nil;
}
@end

// vulpi_darwin_gui_available reports whether a main display exists.
int vulpi_darwin_gui_available(void) {
	return CGMainDisplayID() != 0 ? 1 : 0;
}

// vulpi_darwin_scheme_reply completes a WKURLSchemeTask synchronously.
void vulpi_darwin_scheme_reply(void *task_ptr, int status, const char *mime_type,
    const char *csp, const void *body, int body_len) {
	if (task_ptr == NULL) {
		return;
	}
	id<WKURLSchemeTask> task = (id<WKURLSchemeTask>)task_ptr;
	NSURL *url = task.request.URL;
	if (url == nil) {
		url = [NSURL URLWithString:@"vulpi://app/"];
	}
	NSString *mimeStr = mime_type != NULL
	    ? [NSString stringWithUTF8String:mime_type]
	    : @"application/octet-stream";
	NSMutableDictionary *headers = [NSMutableDictionary dictionary];
	headers[@"Content-Type"] = mimeStr;
	headers[@"X-Content-Type-Options"] = @"nosniff";
	headers[@"Cache-Control"] = @"no-cache";
	if (csp != NULL && csp[0] != '\0') {
		headers[@"Content-Security-Policy"] = [NSString stringWithUTF8String:csp];
	}
	NSHTTPURLResponse *resp = [[NSHTTPURLResponse alloc]
	    initWithURL:url
	     statusCode:status
	    HTTPVersion:@"HTTP/1.1"
	   headerFields:headers];
	[task didReceiveResponse:resp];
	[resp release];
	NSData *data = (body != NULL && body_len > 0)
	    ? [NSData dataWithBytes:body length:(NSUInteger)body_len]
	    : [NSData data];
	[task didReceiveData:data];
	[task didFinish];
}

// vulpi_darwin_scheme_fail fails a WKURLSchemeTask with an NSError.
void vulpi_darwin_scheme_fail(void *task_ptr, const char *err_msg) {
	if (task_ptr == NULL) {
		return;
	}
	id<WKURLSchemeTask> task = (id<WKURLSchemeTask>)task_ptr;
	NSString *msg = err_msg != NULL ? [NSString stringWithUTF8String:err_msg] : @"protocol error";
	NSError *err = [NSError errorWithDomain:@"vulpi.protocol"
	                                   code:400
	                               userInfo:@{NSLocalizedDescriptionKey: msg}];
	[task didFailWithError:err];
}

// vulpi_darwin_create builds NSApp, NSWindow and WKWebView, registers
// the `vulpi` script message handler and `vulpi://` custom scheme handler,
// and injects the bridge script (top-frame only by default).
void *vulpi_darwin_create(const char *title, int width, int height,
    const char *bridge_script, const char *handler_name, int debug,
    int visible, int exit_on_last, int allow_subframes, int max_payload_bytes,
    VulpiDarwinMessageCallback callback, VulpiDarwinSchemeCallback scheme_cb,
    VulpiDarwinNavCallback nav_cb, void *ctx) {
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
	handle->exit_on_last = exit_on_last;

	WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
	WKUserContentController *controller = [[WKUserContentController alloc] init];
	config.userContentController = controller;

	VulpiDarwinBridgeHandler *handler = [[VulpiDarwinBridgeHandler alloc] init];
	handler.callback = callback;
	handler.ctx = ctx;
	handler.maxPayloadBytes = max_payload_bytes;
	handle->handler = handler;
	NSString *name = handler_name != NULL
	    ? [NSString stringWithUTF8String:handler_name]
	    : @"vulpi";
	handle->handlerName = [name retain];
	[controller addScriptMessageHandler:handler name:name];

	if (scheme_cb != NULL) {
		VulpiDarwinSchemeHandler *schemeHandler = [[VulpiDarwinSchemeHandler alloc] init];
		schemeHandler.schemeCallback = scheme_cb;
		schemeHandler.ctx = ctx;
		handle->schemeHandler = schemeHandler;
		[config setURLSchemeHandler:schemeHandler forURLScheme:@"vulpi"];
	}

	if (bridge_script != NULL) {
		NSString *source = [NSString stringWithUTF8String:bridge_script];
		if (source != nil) {
			WKUserScript *script = [[WKUserScript alloc]
			    initWithSource:source
			     injectionTime:WKUserScriptInjectionTimeAtDocumentStart
			  forMainFrameOnly:(allow_subframes ? NO : YES)];
			[controller addUserScript:script];
			[script release];
		}
	}

	if (debug) {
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
		if (handle->schemeHandler != nil) [handle->schemeHandler release];
		if (handle->handlerName != nil) [handle->handlerName release];
		[handler release];
		free(handle);
		return NULL;
	}

	VulpiDarwinNavDelegate *navDelegate = [[VulpiDarwinNavDelegate alloc] init];
	navDelegate.navCallback = nav_cb;
	navDelegate.ctx = ctx;
	handle->navDelegate = navDelegate;
	webView.navigationDelegate = navDelegate;
	webView.UIDelegate = navDelegate;

	NSUInteger style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
	    | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
	NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
	                                               styleMask:style
	                                                 backing:NSBackingStoreBuffered
	                                                   defer:NO];
	if (window == nil) {
		webView.navigationDelegate = nil;
		webView.UIDelegate = nil;
		[navDelegate release];
		[webView release];
		if (handle->schemeHandler != nil) [handle->schemeHandler release];
		if (handle->handlerName != nil) [handle->handlerName release];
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
	if (visible) {
		[window makeKeyAndOrderFront:nil];
		[app activateIgnoringOtherApps:YES];
	}
	g_darwin_open_windows++;
	return (void *)handle;
}

// vulpi_darwin_destroy removes the handler, closes the window, stops the
// run loop only when the last window closes, and releases retained objects.
void vulpi_darwin_destroy(void *handle_ptr) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL) {
		return;
	}
	handle->closed = 1;
	if (handle->menu != nil) {
		if ([NSApp mainMenu] == handle->menu) [NSApp setMainMenu:nil];
		[handle->menu release];
		handle->menu = nil;
	}
	vulpi_darwin_remove_tray(handle);
	// Disable the bridge before releasing anything it can reach.
	if (handle->handler != nil) {
		handle->handler.callback = NULL;
		handle->handler.ctx = NULL;
	}
	if (handle->schemeHandler != nil) {
		handle->schemeHandler.schemeCallback = NULL;
		handle->schemeHandler.ctx = NULL;
	}
	if (handle->navDelegate != nil) {
		handle->navDelegate.navCallback = NULL;
		handle->navDelegate.ctx = NULL;
	}
	if (handle->webView != nil) {
		handle->webView.navigationDelegate = nil;
		handle->webView.UIDelegate = nil;
		NSString *name = handle->handlerName != nil ? handle->handlerName : @"vulpi";
		[handle->webView.configuration.userContentController
		    removeScriptMessageHandlerForName:name];
	}
	if (handle->window != nil) {
		handle->window.delegate = nil;
		[handle->window close];
	}
	vulpi_darwin_maybe_stop_app(handle);
	if (handle->delegate != nil) [handle->delegate release];
	if (handle->navDelegate != nil) [handle->navDelegate release];
	if (handle->schemeHandler != nil) [handle->schemeHandler release];
	if (handle->handlerName != nil) [handle->handlerName release];
	if (handle->webView != nil) [handle->webView release];
	if (handle->window != nil) [handle->window release];
	if (handle->handler != nil) [handle->handler release];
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

// vulpi_darwin_load_html loads raw HTML with `vulpi://app/` base URL.
void vulpi_darwin_load_html(void *handle_ptr, const char *html) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->webView == nil || html == NULL) {
		return;
	}
	NSString *src = [NSString stringWithUTF8String:html];
	if (src == nil) {
		return;
	}
	NSURL *baseUrl = [NSURL URLWithString:@"vulpi://app/"];
	[handle->webView loadHTMLString:src baseURL:baseUrl];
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
	[handle->webView evaluateJavaScript:source completionHandler:nil]; // DevSkim: ignore DS165746
}

// vulpi_darwin_eval_result evaluates `script` and invokes `cb` with result/error.
void vulpi_darwin_eval_result(void *handle_ptr, const char *script,
    VulpiDarwinEvalCallback cb, unsigned long long eval_id) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->webView == nil || script == NULL || cb == NULL) {
		return;
	}
	NSString *source = [NSString stringWithUTF8String:script];
	if (source == nil) {
		cb(eval_id, "", "webview: invalid UTF-8 script");
		return;
	}
	[handle->webView evaluateJavaScript:source // DevSkim: ignore DS165746
	                  completionHandler:^(id result, NSError *error) {
		if (error != nil) {
			const char *errUtf8 = [error.localizedDescription UTF8String];
			cb(eval_id, "", errUtf8 != NULL ? errUtf8 : "eval failed");
			return;
		}
		if (result == nil || result == [NSNull null]) {
			cb(eval_id, "", "");
			return;
		}
		NSString *str = [result isKindOfClass:[NSString class]]
		    ? (NSString *)result
		    : [result description];
		const char *resUtf8 = [str UTF8String];
		cb(eval_id, resUtf8 != NULL ? resUtf8 : "", "");
	}];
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

// vulpi_darwin_show shows the NSWindow.
void vulpi_darwin_show(void *handle_ptr) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->window == nil) {
		return;
	}
	[handle->window makeKeyAndOrderFront:nil];
}

// vulpi_darwin_hide hides the NSWindow.
void vulpi_darwin_hide(void *handle_ptr) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->window == nil) {
		return;
	}
	[handle->window orderOut:nil];
}

// vulpi_darwin_focus focuses the NSWindow and activates the app.
void vulpi_darwin_focus(void *handle_ptr) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->window == nil) {
		return;
	}
	[handle->window makeKeyAndOrderFront:nil];
	[[NSApplication sharedApplication] activateIgnoringOtherApps:YES];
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

// NSMenuItem does not retain its target. Each action item is its own
// target, and owns the script and webview until its menu is released.
@interface VulpiDarwinMenuItem : NSMenuItem
@property(nonatomic, retain) WKWebView *menuView;
@property(nonatomic, copy) NSString *menuScript;
- (void)invokeVulpiMenu:(id)sender;
@end

@implementation VulpiDarwinMenuItem
- (void)invokeVulpiMenu:(id)sender {
	(void)sender;
	if (self.isEnabled && self.menuView.window.isVisible && self.menuScript != nil) {
		[self.menuView evaluateJavaScript:self.menuScript completionHandler:nil]; // DevSkim: ignore DS165746
	}
}
- (void)dealloc {
	self.menuView = nil;
	self.menuScript = nil;
	[super dealloc];
}
@end

// The returned root is owned by the caller. NSMenu owns its items,
// and a submenu is retained by its parent item.
static NSMenu *vulpi_darwin_menu_build(WKWebView *view,
    const VulpiMenuEntry *entries, int count) {
	NSMenu *root = [[NSMenu alloc] initWithTitle:@""];
	[root setAutoenablesItems:NO];
	NSMenu **parents = (NSMenu **)calloc((size_t)count, sizeof(NSMenu *));
	if (parents == NULL) {
		[root release];
		return nil;
	}
	for (int i = 0; i < count; ++i) {
		const VulpiMenuEntry *entry = &entries[i];
		NSMenu *parent = entry->parent < 0 ? root : parents[entry->parent];
		if (entry->kind == 2) {
			[parent addItem:[NSMenuItem separatorItem]];
			continue;
		}
		NSString *label = [NSString stringWithUTF8String:entry->label];
		if (label == nil) {
			free(parents);
			[root release];
			return nil;
		}
		NSMenuItem *item;
		if (entry->kind == 1) {
			item = [[NSMenuItem alloc] initWithTitle:label action:NULL keyEquivalent:@""];
			NSMenu *child = [[NSMenu alloc] initWithTitle:label];
			[child setAutoenablesItems:NO];
			[item setSubmenu:child];
			parents[i] = child;
			[child release];
		} else {
			NSString *script = [NSString stringWithUTF8String:entry->script];
			if (script == nil) {
				free(parents);
				[root release];
				return nil;
			}
			VulpiDarwinMenuItem *action = [[VulpiDarwinMenuItem alloc]
			    initWithTitle:label action:@selector(invokeVulpiMenu:) keyEquivalent:@""];
			action.menuView = view;
			action.menuScript = script;
			action.target = action;
			item = action;
		}
		[item setEnabled:entry->enabled != 0];
		[parent addItem:item];
		[item release];
	}
	free(parents);
	return root;
}

int vulpi_darwin_menu_set(void *handle_ptr, const VulpiMenuEntry *entries, int count) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->closed) return 0;
	@autoreleasepool {
		NSMenu *menu = count > 0 ? vulpi_darwin_menu_build(handle->webView, entries, count) : nil;
		if (count > 0 && menu == nil) return 0;
		if (menu != nil || (handle->menu != nil && [NSApp mainMenu] == handle->menu)) {
			[NSApp setMainMenu:menu];
		}
		[handle->menu release];
		handle->menu = menu;
	}
	return 1;
}

int vulpi_darwin_menu_popup(void *handle_ptr, const VulpiMenuEntry *entries, int count) {
	VulpiDarwinHandle *handle = (VulpiDarwinHandle *)handle_ptr;
	if (handle == NULL || handle->closed || count <= 0) return 0;
	@autoreleasepool {
		WKWebView *view = handle->webView;
		NSMenu *menu = vulpi_darwin_menu_build(view, entries, count);
		if (menu == nil) return 0;
		// Let the script-message callback unwind before tracking the
		// menu. The copied block retains both objects, not the handle.
		dispatch_async(dispatch_get_main_queue(), ^{
			NSWindow *window = view.window;
			if (window != nil && window.isVisible) {
				NSPoint point = [view convertPoint:window.mouseLocationOutsideOfEventStream fromView:nil];
				[menu popUpMenuPositioningItem:nil atLocation:point inView:view];
			}
		});
		[menu release];
	}
	return 1;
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

// vulpi_darwin_dispatch_main schedules `fn(data)` on GCD's main queue.
void vulpi_darwin_dispatch_main(VulpiDarwinDispatchFn fn, void *data) {
	if (fn == NULL) {
		return;
	}
	dispatch_async(dispatch_get_main_queue(), ^{
		fn(data);
	});
}

int vulpi_darwin_bounds_get(void *ptr, int *x, int *y, int *w, int *h, int *position) {
    VulpiDarwinHandle *handle = (VulpiDarwinHandle *)ptr;
    if (!handle || handle->closed || !handle->window) return 0;
    NSWindow *window = handle->window;
    if (window.isMiniaturized || window.isZoomed ||
        (window.styleMask & NSWindowStyleMaskFullScreen)) return 0;
    NSRect frame = window.frame;
    *x = (int)frame.origin.x; *y = (int)frame.origin.y;
    *w = (int)frame.size.width; *h = (int)frame.size.height;
    *position = 1;
    return 1;
}
int vulpi_darwin_bounds_set(void *ptr, int x, int y, int w, int h, int position) {
    VulpiDarwinHandle *handle = (VulpiDarwinHandle *)ptr;
    if (!handle || handle->closed || !handle->window) return 0;
    NSWindow *window = handle->window;
    if (window.isMiniaturized || window.isZoomed ||
        (window.styleMask & NSWindowStyleMaskFullScreen)) return 0;
    NSScreen *screen = window.screen ?: [NSScreen mainScreen];
    NSRect desired = NSMakeRect(x, y, w, h);
    if (position) {
        CGFloat best = 0;
        for (NSScreen *candidate in [NSScreen screens]) {
            NSRect intersection = NSIntersectionRect(candidate.visibleFrame, desired);
            CGFloat area = intersection.size.width * intersection.size.height;
            if (area > best) { best = area; screen = candidate; }
        }
    }
    if (!screen) return 0;
    NSRect work = screen.visibleFrame;
    desired.size.width = MIN(w, work.size.width);
    desired.size.height = MIN(h, work.size.height);
    if (!position) desired.origin = window.frame.origin;
    desired.origin.x = MAX(work.origin.x, MIN(desired.origin.x, NSMaxX(work) - desired.size.width));
    desired.origin.y = MAX(work.origin.y, MIN(desired.origin.y, NSMaxY(work) - desired.size.height));
    [window setFrame:desired display:YES];
    return 1;
}
