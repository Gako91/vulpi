// Darwin UserNotifications shim with foreground delegate and click activation (Objective-C).
#import <Cocoa/Cocoa.h>
#import <UserNotifications/UserNotifications.h>

typedef void (*VulpiDarwinNotifActivatedFn)(const char *id, const char *action, const char *token);

static VulpiDarwinNotifActivatedFn g_darwin_notif_cb = NULL;
static void *g_darwin_notif_focus_window = NULL;

void vulpi_notification_set_activated_cb(void *cb) {
	g_darwin_notif_cb = (VulpiDarwinNotifActivatedFn)cb;
}

void vulpi_notification_set_focus_window(void *win) {
	g_darwin_notif_focus_window = win;
}

@interface VulpiNotificationDelegate : NSObject <UNUserNotificationCenterDelegate>
@end

@implementation VulpiNotificationDelegate
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completionHandler {
	(void)center;
	(void)notification;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	UNNotificationPresentationOptions opts = UNNotificationPresentationOptionSound;
	if (@available(macOS 11.0, *)) {
		opts |= UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList;
	} else {
		opts |= UNNotificationPresentationOptionAlert;
	}
#pragma clang diagnostic pop
	completionHandler(opts);
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
    didReceiveNotificationResponse:(UNNotificationResponse *)response
             withCompletionHandler:(void (^)(void))completionHandler {
	(void)center;
	NSString *identCopy = [(response.notification.request.identifier ?: @"") copy];
	NSString *actRaw = response.actionIdentifier ?: @"default";
	if ([actRaw isEqualToString:UNNotificationDefaultActionIdentifier]) {
		actRaw = @"default";
	}
	NSString *actCopy = [actRaw copy];
	dispatch_async(dispatch_get_main_queue(), ^{
		NSApplication *app = [NSApplication sharedApplication];
		[app activateIgnoringOtherApps:YES];
		NSWindow *win = (g_darwin_notif_focus_window != NULL)
		    ? (NSWindow *)g_darwin_notif_focus_window
		    : [app mainWindow];
		if (win == nil && app.windows.count > 0) {
			win = app.windows[0];
		}
		if (win != nil) {
			[win makeKeyAndOrderFront:nil];
		}
		if (g_darwin_notif_cb != NULL) {
			g_darwin_notif_cb([identCopy UTF8String] ?: "",
			    [actCopy UTF8String] ?: "default", "");
		}
		[identCopy release];
		[actCopy release];
	});
	completionHandler();
}
@end

static VulpiNotificationDelegate *g_darwin_notif_delegate = nil;

// Copied completion blocks retain the ticket until asynchronous
// authorization/submission completes, even if the V owner closes it.
@interface VulpiNotificationJob : NSObject
@property(atomic, assign) int submissionState;
@end

@implementation VulpiNotificationJob
@end

void *vulpi_notification_show_ex(const char *id, const char *title, const char *body, const char *action_label) {
	(void)action_label;
	if (![NSThread isMainThread] || CGMainDisplayID() == 0) return NULL;
	@autoreleasepool {
		NSBundle *bundle = [NSBundle mainBundle];
		// UNUserNotificationCenter needs a real application identity.
		if (!bundle.bundleIdentifier ||
		    ![bundle.bundlePath.pathExtension isEqualToString:@"app"]) return NULL;
		NSString *heading = [NSString stringWithUTF8String:title];
		NSString *message = [NSString stringWithUTF8String:body];
		if (!heading || !message) return NULL;
		UNUserNotificationCenter *center = nil;
		@try {
			center = [UNUserNotificationCenter currentNotificationCenter];
		} @catch (NSException *exception) {
			(void)exception;
			return NULL;
		}
		if (!center) return NULL;
		if (g_darwin_notif_delegate == nil) {
			g_darwin_notif_delegate = [[VulpiNotificationDelegate alloc] init];
		}
		if (center.delegate == nil) {
			center.delegate = g_darwin_notif_delegate;
		}
		VulpiNotificationJob *job = [[VulpiNotificationJob alloc] init];
		if (!job) return NULL;
		job.submissionState = 0;
		UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
		content.title = heading;
		content.body = message;
		NSString *reqId = (id != NULL && id[0] != '\0')
		    ? [NSString stringWithUTF8String:id]
		    : [[NSUUID UUID] UUIDString];
		if (reqId == nil || reqId.length == 0) reqId = [[NSUUID UUID] UUIDString];
		UNNotificationRequest *request = [UNNotificationRequest
		    requestWithIdentifier:reqId content:content trigger:nil];
		[content release];
		if (!request) { [job release]; return NULL; }
		[center requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
		    completionHandler:^(BOOL granted, NSError *error) {
			if (!granted || error) { job.submissionState = -1; return; }
			[center addNotificationRequest:request withCompletionHandler:^(NSError *submitError) {
				job.submissionState = submitError ? -1 : 1;
			}];
		}];
		return (void *)job;
	}
}

void *vulpi_notification_show(const char *title, const char *body) {
	return vulpi_notification_show_ex("", title, body, "");
}

int vulpi_notification_state(void *handle) {
	return ((VulpiNotificationJob *)handle).submissionState;
}

void vulpi_notification_close(void *handle) {
	[(VulpiNotificationJob *)handle release];
}
