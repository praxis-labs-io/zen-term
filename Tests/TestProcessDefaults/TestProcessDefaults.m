#import <Foundation/Foundation.h>

// A titled window's open and close animation holds a GCD worker until the display draws, so asleep it drains the pool.
__attribute__((constructor)) static void stopWindowAnimations(void) {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{@"NSAutomaticWindowAnimationsEnabled": @NO}];
}
