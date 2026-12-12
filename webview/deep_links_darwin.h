// Cocoa Apple event URL inbox. No automatic JS or network delivery.
#ifndef VULPI_DEEP_LINKS_DARWIN_H
#define VULPI_DEEP_LINKS_DARWIN_H
#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#include <stdlib.h>
#include <string.h>

@interface VulpiDeepLinkInbox : NSObject
@property(nonatomic, retain) NSMutableArray *urls;
- (void)handleURL:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply;
@end
@implementation VulpiDeepLinkInbox
- (void)handleURL:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
    (void)reply;
    NSString *url = [[event paramDescriptorForKeyword:keyDirectObject] stringValue];
    if (url && [url lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= 8192 &&
        self.urls.count < 32) [self.urls addObject:url];
}
- (void)dealloc { self.urls = nil; [super dealloc]; }
@end

static VulpiDeepLinkInbox *vulpi_active_inbox = nil;
static void *vulpi_deep_link_open(void) {
    if (![NSThread isMainThread] || vulpi_active_inbox) return NULL;
    [NSApplication sharedApplication];
    VulpiDeepLinkInbox *inbox = [[VulpiDeepLinkInbox alloc] init];
    inbox.urls = [NSMutableArray arrayWithCapacity:32];
    if (!inbox || !inbox.urls) { [inbox release]; return NULL; }
    [[NSAppleEventManager sharedAppleEventManager] setEventHandler:inbox
        andSelector:@selector(handleURL:reply:) forEventClass:kInternetEventClass
        andEventID:kAEGetURL];
    vulpi_active_inbox = inbox;
    return inbox;
}
static char *vulpi_deep_link_take(void *handle) {
    VulpiDeepLinkInbox *inbox = (VulpiDeepLinkInbox *)handle;
    if (![NSThread isMainThread] || inbox != vulpi_active_inbox || !inbox.urls.count)
        return NULL;
    @autoreleasepool {
        NSString *value = [inbox.urls objectAtIndex:0];
        const char *utf8 = value.UTF8String;
        char *copy = NULL;
        if (utf8 && strnlen(utf8, 8193) == [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding])
            copy = strdup(utf8);
        [inbox.urls removeObjectAtIndex:0];
        return copy;
    }
}
static void vulpi_deep_link_free(char *value) { free(value); }
static void vulpi_deep_link_close(void *handle) {
    VulpiDeepLinkInbox *inbox = (VulpiDeepLinkInbox *)handle;
    if (![NSThread isMainThread] || !inbox || inbox != vulpi_active_inbox) return;
    [[NSAppleEventManager sharedAppleEventManager] removeEventHandlerForEventClass:kInternetEventClass
        andEventID:kAEGetURL];
    vulpi_active_inbox = nil;
    [inbox release];
}
#endif
