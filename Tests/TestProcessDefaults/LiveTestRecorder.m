// With ZEN_LIVE_TESTS_LOG set, logs each process and live ghostty surface a test starts, for bin/live-tests --run.
#import <AppKit/AppKit.h>
#import <fcntl.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <unistd.h>

static int recordFD = -1;
static NSLock *recordLock;
static NSString *runningTest;
static NSString *endedTest;
static IMP originalInvokeTest;
static IMP originalLaunch;
static IMP originalLaunchAndReturnError;
static Class hostSuperclass;

// A Swift Testing test has no XCTestCase, so bin/live-tests places its launches by time in the test event stream.
static NSString *currentTest(void) {
    [recordLock lock];
    NSString *test = runningTest ? [@"xctest\t" stringByAppendingString:runningTest]
                     : endedTest ? [@"after\t" stringByAppendingString:endedTest]
                                 : @"none\t";
    [recordLock unlock];
    return test;
}

static void record(NSString *kind, NSString *detail) {
    NSString *line = [NSString stringWithFormat:@"%@\t%f\t%@\t%@\n", kind, NSDate.date.timeIntervalSince1970, currentTest(),
                      [[detail componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
                          componentsJoinedByString:@" "]];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    write(recordFD, data.bytes, data.length);
}

static NSString *described(NSTask *task) {
    NSArray *argv = [@[ task.executableURL.path ?: @"" ] arrayByAddingObjectsFromArray:task.arguments ?: @[]];
    return [argv componentsJoinedByString:@"\t"];
}

static void invokeTest(id self, SEL _cmd) {
    [recordLock lock];
    runningTest = [[self name] copy];
    [recordLock unlock];
    ((void (*)(id, SEL))originalInvokeTest)(self, _cmd);
    [recordLock lock];
    endedTest = runningTest;
    runningTest = nil;
    [recordLock unlock];
}

static void launch(NSTask *self, SEL _cmd) {
    ((void (*)(id, SEL))originalLaunch)(self, _cmd);
    record(@"process", described(self));
}

static BOOL launchAndReturnError(NSTask *self, SEL _cmd, NSError **error) {
    BOOL launched = ((BOOL (*)(id, SEL, NSError **))originalLaunchAndReturnError)(self, _cmd, error);
    if (launched) record(@"process", described(self));
    return launched;
}

// libghostty gives a surface's host view its Metal layer in ghostty_surface_new, and nothing else gives it one.
static void setLayer(NSView *self, SEL _cmd, CALayer *layer) {
    if ([NSStringFromClass(layer.class) isEqualToString:@"IOSurfaceLayer"]) record(@"surface", @"");
    struct objc_super parent = {self, hostSuperclass};
    ((void (*)(struct objc_super *, SEL, CALayer *))objc_msgSendSuper)(&parent, _cmd, layer);
}

__attribute__((constructor)) static void startRecording(void) {
    const char *path = getenv("ZEN_LIVE_TESTS_LOG");
    if (!path) return;
    recordFD = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (recordFD < 0) return;
    recordLock = [NSLock new];
    Class task = NSClassFromString(@"NSConcreteTask") ?: NSTask.class;
    originalLaunch = method_setImplementation(class_getInstanceMethod(task, @selector(launch)), (IMP)launch);
    originalLaunchAndReturnError = method_setImplementation(
        class_getInstanceMethod(task, @selector(launchAndReturnError:)), (IMP)launchAndReturnError);
    Class testCase = NSClassFromString(@"XCTestCase");
    if (testCase) {
        originalInvokeTest =
            method_setImplementation(class_getInstanceMethod(testCase, @selector(invokeTest)), (IMP)invokeTest);
    }
    Class host = NSClassFromString(@"TerminalKit.GhosttyHostView");
    if (!host) return;
    hostSuperclass = class_getSuperclass(host);
    if (!class_addMethod(host, @selector(setLayer:), (IMP)setLayer, "v@:@")) {
        fprintf(stderr, "LiveTestRecorder: GhosttyHostView defines setLayer:, so no surface is recorded\n");
    }
}
