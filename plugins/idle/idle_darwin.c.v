module idle

#include <CoreGraphics/CoreGraphics.h>
#flag darwin -framework CoreGraphics

fn C.CGEventSourceSecondsSinceLastEventType(stateID int, eventType u32) f64

// platform_user_idle_ms returns macOS combined-session user idle milliseconds.
fn platform_user_idle_ms() ?u64 {
	// kCGEventSourceStateCombinedSessionState = 0, kCGAnyInputEventType = ~0U
	secs := C.CGEventSourceSecondsSinceLastEventType(0, ~u32(0))
	if secs < 0.0 {
		return none
	}
	return u64(secs * 1000.0)
}
