// Darwin UserNotifications shim for vulpi.webview (Objective-C).
#import <Cocoa/Cocoa.h>
#import <UserNotifications/UserNotifications.h>

// Copied completion blocks retain the ticket until asynchronous
// authorization/submission completes, even if the V owner closes it.
@interface VulpiNotificationJob : NSObject
@property(atomic, assign) int submissionState;
@end

@implementation VulpiNotificationJob
@end

void *vulpi_notification_show(const char *title, const char *body) {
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
		VulpiNotificationJob *job = [[VulpiNotificationJob alloc] init];
		if (!job) return NULL;
		job.submissionState = 0;
		UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
		content.title = heading;
		content.body = message;
		UNNotificationRequest *request = [UNNotificationRequest
		    requestWithIdentifier:[[NSUUID UUID] UUIDString] content:content trigger:nil];
		[content release];
		if (!request) { [job release]; return NULL; }
		[center requestAuthorizationWithOptions:UNAuthorizationOptionAlert
		    completionHandler:^(BOOL granted, NSError *error) {
			if (!granted || error) { job.submissionState = -1; return; }
			[center addNotificationRequest:request withCompletionHandler:^(NSError *submitError) {
				job.submissionState = submitError ? -1 : 1;
			}];
		}];
		return (void *)job;
	}
}

int vulpi_notification_state(void *handle) {
	return ((VulpiNotificationJob *)handle).submissionState;
}

void vulpi_notification_close(void *handle) {
	[(VulpiNotificationJob *)handle release];
}
