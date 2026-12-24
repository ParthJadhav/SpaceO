// probe8.m — can SpaceO's own display be moved out of the way without disturbing a monitor?
//
//   ./probe8          print this and exit; touches nothing
//   ./probe8 --run    MUTATES THE DISPLAY LAYOUT. Reserved Mac, one display online, about a minute.
//
// probe7 showed that moving a virtual display with kCGConfigureForAppOnly left it attached after
// release and gave later displays no bounds. This tests a narrower sequence (#70): attach small,
// move SpaceO's display with kCGConfigureForSession to the bottom-right corner of the monitor with
// the largest right + bottom, grow to 1920x1080, release, repeat in the same process.
//
// The monitors at risk are virtual stand-ins with a non-SpaceO vendor. macOS places them; this
// probe never sets their position. Every check reads the layout from a second, fresh process, so
// nothing cached here can hide a leak. Exit 0 = PASS, 1 = FAIL, 2 = refused before any change.
//
// Serial numbers are fixed: macOS keeps a ColorSync registration per display identity forever, so
// this probe can add at most four, however often it runs. See docs/DISPLAY_SAFETY.md.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>

@interface CGVirtualDisplayDescriptor : NSObject
@property (nonatomic, assign) unsigned int vendorID, productID, serialNum;
@property (nonatomic, strong) NSString *name;
@property (nonatomic, assign) CGSize sizeInMillimeters;
@property (nonatomic, assign) unsigned int maxPixelsWide, maxPixelsHigh;
@property (nonatomic, assign) CGPoint redPrimary, greenPrimary, bluePrimary, whitePoint;
@property (nonatomic, strong) dispatch_queue_t queue;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)w height:(unsigned int)h refreshRate:(double)r;
@end
@interface CGVirtualDisplaySettings : NSObject
@property (nonatomic, strong) NSArray *modes;
@property (nonatomic, assign) unsigned int hiDPI;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)d;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)s;
@property (nonatomic, readonly) CGDirectDisplayID displayID;
@end

// The object is the display: ARC must not release it after its last use.
#define HELD __attribute__((objc_precise_lifetime))

enum { kSpaceOVendor = 0x1AF2, kStandInVendor = 0x5350 };

typedef struct {
    CGDirectDisplayID id;
    int active, main;
    CGRect bounds;
} Seen;

typedef struct { Seen d[32]; int count; } Layout;   // count < 0: could not be read

#pragma mark - Second process

// One line per online display. Read-only.
static int observe(void) {
    alarm(5);
    CGDirectDisplayID ids[32]; uint32_t n = 0;
    if (CGGetOnlineDisplayList(32, ids, &n) != kCGErrorSuccess || n >= 32) return 1;
    for (uint32_t i = 0; i < n; i++) {
        CGRect b = CGDisplayBounds(ids[i]);
        printf("%u %d %d %.0f %.0f %.0f %.0f\n", ids[i], CGDisplayIsActive(ids[i]) != 0, CGDisplayIsMain(ids[i]) != 0,
               b.origin.x, b.origin.y, b.size.width, b.size.height);
    }
    return 0;
}

static Layout look(void) {
    Layout layout = { .count = -1 };
    NSTask *task = [[NSTask alloc] init];
    NSPipe *pipe = [NSPipe pipe];
    task.executableURL = NSBundle.mainBundle.executableURL;
    task.arguments = @[ @"--observe" ];
    task.standardOutput = pipe;
    if (![task launchAndReturnError:nil]) return layout;
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (task.terminationStatus != 0) return layout;
    int count = 0;
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if (line.length == 0) continue;
        Seen s; double x, y, w, h;
        if (count >= 32 || sscanf(line.UTF8String, "%u %d %d %lf %lf %lf %lf",
                                  &s.id, &s.active, &s.main, &x, &y, &w, &h) != 7) return layout;
        s.bounds = CGRectMake(x, y, w, h);
        layout.d[count++] = s;
    }
    layout.count = count;
    return layout;
}

#pragma mark - Checks

static const Seen *find(const Layout *layout, CGDirectDisplayID id) {
    for (int i = 0; i < layout->count; i++) if (layout->d[i].id == id) return &layout->d[i];
    return NULL;
}

static BOOL same(Seen a, Seen b) {
    return a.id == b.id && a.active == b.active && a.main == b.main && CGRectEqualToRect(a.bounds, b.bounds);
}

// Every display in `before` is unchanged, and the only addition allowed is `extra` (0 for none).
static NSString *drift(const Layout *before, const Layout *now, CGDirectDisplayID extra) {
    if (now->count < 0) return @"the second process could not read the layout";
    for (int i = 0; i < before->count; i++) {
        const Seen *current = find(now, before->d[i].id);
        if (!current) return [NSString stringWithFormat:@"display %u disappeared", before->d[i].id];
        if (!same(before->d[i], *current)) {
            return [NSString stringWithFormat:@"display %u moved or changed: %@ -> %@", current->id,
                    NSStringFromRect(NSRectFromCGRect(before->d[i].bounds)),
                    NSStringFromRect(NSRectFromCGRect(current->bounds))];
        }
    }
    for (int i = 0; i < now->count; i++) {
        if (now->d[i].id != extra && !find(before, now->d[i].id)) {
            return [NSString stringWithFormat:@"unexpected display %u", now->d[i].id];
        }
    }
    return nil;
}

static BOOL overlaps(const Layout *layout) {
    for (int i = 0; i < layout->count; i++) for (int j = i + 1; j < layout->count; j++) {
        CGRect shared = CGRectIntersection(layout->d[i].bounds, layout->d[j].bounds);
        if (!CGRectIsNull(shared) && shared.size.width > 0 && shared.size.height > 0) return YES;
    }
    return NO;
}

// Poll until `ready` is satisfied, then once more after a pause: a late push must not be missed.
static BOOL settle(Layout *out, BOOL (^ready)(const Layout *)) {
    for (int attempt = 0; attempt < 40; attempt++) {
        *out = look();
        if (out->count >= 0 && ready(out)) {
            usleep(500000);
            *out = look();
            return out->count >= 0 && ready(out);
        }
        usleep(250000);
    }
    return NO;
}

#pragma mark - Displays

static BOOL resize(CGVirtualDisplay *display, unsigned width, unsigned height) {
    CGVirtualDisplaySettings *settings = [[objc_getClass("CGVirtualDisplaySettings") alloc] init];
    settings.modes = @[ [[objc_getClass("CGVirtualDisplayMode") alloc] initWithWidth:width height:height refreshRate:60.0] ];
    settings.hiDPI = 1;
    return [display applySettings:settings];
}

static CGVirtualDisplay *attach(NSString *name, unsigned vendor, unsigned serial, CGSize size, CGSize largest) {
    CGVirtualDisplayDescriptor *d = [[objc_getClass("CGVirtualDisplayDescriptor") alloc] init];
    d.name = name; d.vendorID = vendor; d.productID = 1; d.serialNum = serial;
    d.maxPixelsWide = largest.width; d.maxPixelsHigh = largest.height;
    d.sizeInMillimeters = CGSizeMake(largest.width / 4.0, largest.height / 4.0);
    d.redPrimary = CGPointMake(0.68, 0.32);
    d.greenPrimary = CGPointMake(0.265, 0.69);
    d.bluePrimary = CGPointMake(0.15, 0.06);
    d.whitePoint = CGPointMake(0.3127, 0.3290);
    d.queue = dispatch_queue_create("probe8", DISPATCH_QUEUE_SERIAL);
    CGVirtualDisplay *display = [[objc_getClass("CGVirtualDisplay") alloc] initWithDescriptor:d];
    return display && resize(display, size.width, size.height) ? display : nil;
}

static int fail(NSString *reason) {
    printf("FAIL: %s\n", reason.UTF8String);
    return 1;
}

// Attach, move, grow and release one SpaceO display beside `monitors`.
static NSString *pass(const Layout *monitors, unsigned serial) {
    CGDirectDisplayID did = 0;
    @autoreleasepool {
        HELD CGVirtualDisplay *display = attach(@"probe8 SpaceO", kSpaceOVendor, serial,
                                           CGSizeMake(64, 64), CGSizeMake(1920, 1080));
        if (!display) return @"the small display was refused";
        did = display.displayID;
        Layout now;
        BOOL (^live)(const Layout *) = ^BOOL(const Layout *l) {
            const Seen *s = find(l, did);
            return s && s->active && !CGRectIsEmpty(s->bounds);
        };
        if (!settle(&now, live)) return @"the small display never became active with bounds";
        NSString *problem = drift(monitors, &now, did);
        if (problem) return [@"attach: " stringByAppendingString:problem];
        printf("  attached %u at %s\n", did, NSStringFromRect(NSRectFromCGRect(find(&now, did)->bounds)).UTF8String);

        CGRect far = monitors->d[0].bounds;
        for (int i = 1; i < monitors->count; i++) {
            CGRect b = monitors->d[i].bounds;
            if (CGRectGetMaxX(b) + CGRectGetMaxY(b) > CGRectGetMaxX(far) + CGRectGetMaxY(far)) far = b;
        }
        CGPoint corner = CGPointMake(CGRectGetMaxX(far), CGRectGetMaxY(far));
        CGDisplayConfigRef config;
        if (CGBeginDisplayConfiguration(&config) != kCGErrorSuccess) return @"the move could not start";
        if (CGConfigureDisplayOrigin(config, did, corner.x, corner.y) != kCGErrorSuccess) {
            CGCancelDisplayConfiguration(config);
            return @"the move was refused";
        }
        if (CGCompleteDisplayConfiguration(config, kCGConfigureForSession) != kCGErrorSuccess) {
            return @"the move did not complete";
        }
        BOOL (^cornered)(const Layout *) = ^BOOL(const Layout *l) {
            const Seen *s = find(l, did);
            return s && s->active && CGPointEqualToPoint(s->bounds.origin, corner);
        };
        BOOL settled = settle(&now, cornered);
        if ((problem = drift(monitors, &now, did))) return [@"move: " stringByAppendingString:problem];
        if (!settled) return @"the display did not stay at the corner";

        if (!resize(display, 1920, 1080)) return @"the larger mode was refused";
        settled = settle(&now, ^BOOL(const Layout *l) {
            return cornered(l) && CGSizeEqualToSize(find(l, did)->bounds.size, CGSizeMake(1920, 1080));
        });
        if ((problem = drift(monitors, &now, did))) return [@"grow: " stringByAppendingString:problem];
        if (!settled) return @"the display did not reach 1920x1080 at the corner";
        if (overlaps(&now)) return @"grow: displays overlap";
        printf("  moved and grown at %s\n", NSStringFromRect(NSRectFromCGRect(find(&now, did)->bounds)).UTF8String);
        display = nil;   // release
    }
    Layout after;
    if (!settle(&after, ^BOOL(const Layout *l) { return find(l, did) == NULL; })) {
        return @"the display was still attached about 10 seconds after release";
    }
    NSString *problem = drift(monitors, &after, 0);
    if (problem) return [@"release: " stringByAppendingString:problem];
    printf("  released; every monitor is where it was\n");
    return nil;
}

static NSString *runBesideStandIns(const Layout *original) {
    CGSize main = original->d[0].bounds.size;
    // Size alone decides the side: wider than main goes right, wide and very short goes above.
    CGSize beside = CGSizeMake(main.width + 400, 1080);
    CGSize above = CGSizeMake(main.width, floor(main.width / 8));
    HELD CGVirtualDisplay *right = attach(@"probe8 monitor A", kStandInVendor, 81, beside, beside);
    HELD CGVirtualDisplay *top = right ? attach(@"probe8 monitor B", kStandInVendor, 82, above, above) : nil;
    if (!right || !top) return @"a stand-in monitor was refused";
    CGDirectDisplayID a = right.displayID, b = top.displayID;
    Layout monitors;
    BOOL placed = settle(&monitors, ^BOOL(const Layout *l) {
        const Seen *r = find(l, a), *t = find(l, b);
        return l->count == 3 && r && t && r->active && t->active
            && CGRectEqualToRect(r->bounds, (CGRect){ CGPointMake(main.width, 0), beside })
            && CGRectEqualToRect(t->bounds, (CGRect){ CGPointMake(0, -above.height), above });
    });
    for (int i = 0; i < monitors.count; i++) {
        printf("monitor %u at %s%s\n", monitors.d[i].id,
               NSStringFromRect(NSRectFromCGRect(monitors.d[i].bounds)).UTF8String, monitors.d[i].main ? " main" : "");
    }
    if (!placed) return @"macOS did not place the stand-ins right of and above main; the placement rules differ here";
    // The first identity twice, then a fresh one: a reused identity can return to a saved place.
    unsigned serials[] = { 83, 83, 84 };
    for (int i = 0; i < 3; i++) {
        printf("pass %d\n", i + 1);
        NSString *problem = pass(&monitors, serials[i]);
        if (problem) return [NSString stringWithFormat:@"pass %d: %@", i + 1, problem];
    }
    return nil;
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc == 2 && strcmp(argv[1], "--observe") == 0) return observe();
    if (argc != 2 || strcmp(argv[1], "--run") != 0) {
        fprintf(stderr, "usage: probe8 --run\n"
                "Changes the display layout. Use a reserved Mac with no external monitor attached and\n"
                "no SpaceO daemon running. See docs/LIVE_TESTS.md.\n");
        return 2;
    }
    // Exiting removes every virtual display this process owns, so a hang ends the experiment too.
    alarm(180);
    @autoreleasepool {
        Layout original = look();
        if (original.count != 1 || !original.d[0].active || !original.d[0].main
            || !CGPointEqualToPoint(original.d[0].bounds.origin, CGPointZero)) {
            fprintf(stderr, "refused: exactly one online display is required, and it must be the active main display\n");
            return 2;
        }
        NSString *problem;
        @autoreleasepool { problem = runBesideStandIns(&original); }
        Layout end;
        BOOL cleared = settle(&end, ^BOOL(const Layout *l) { return l->count == 1; });
        NSString *residue = drift(&original, &end, 0);
        if (problem) printf("FAIL: %s\n", problem.UTF8String);
        if (!cleared || residue) {
            return fail([@"the original layout did not return: " stringByAppendingString:residue ?: @"displays remain"]);
        }
        if (problem) return 1;
        printf("PASS: monitors never moved, every display was removed, and the original layout is back\n");
        return 0;
    }
}
