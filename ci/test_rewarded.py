"""Exercise the Objective-C rewarded placement logic with a virtual clock on macOS."""
from pathlib import Path
import subprocess
import tempfile


HOST = r'''
#import <Foundation/Foundation.h>
#include "DLRewardSchedule.h"
#include <stdio.h>
#include <stdlib.h>

static double now = 1000;
static int requests, shown, checks;
@class GADRewardedAd;
typedef void (^Completion)(GADRewardedAd *, NSError *);
static NSMutableArray *pending;
static NSMutableArray *events;
static void (^grant)(void);

@interface StubView : NSObject
@property (nonatomic,strong) id presentedViewController;
@end
@implementation StubView
@end

@interface GADRequest : NSObject
@end
@implementation GADRequest
+ (instancetype)request { return [self new]; }
@end

@interface GADRewardedAd : NSObject
@property (nonatomic,weak) id fullScreenContentDelegate;
@end
@implementation GADRewardedAd
+ (void)loadWithAdUnitID:(NSString *)unit request:(GADRequest *)request
       completionHandler:(Completion)done {
    requests++;
    [pending addObject:[done copy]];
}
- (void)presentFromRootViewController:(id)view userDidEarnRewardHandler:(void (^)(void))handler {
    shown++;
    grant = [handler copy];
}
@end
@interface GADInterstitialAd : NSObject
@property (nonatomic,weak) id fullScreenContentDelegate;
@end
@implementation GADInterstitialAd
- (void)presentFromRootViewController:(id)view { abort(); }
@end

// REWARD_SLOT
@interface TestBridge : NSObject {
@public
    NSMutableDictionary<NSString *,DLRewardSlot *> *_rewardSlots;
    NSDictionary *_units, *_placement;
    NSMutableDictionary *_ads, *_loaded, *_attempt;
    NSMutableSet *_loading;
    id _presented;
    NSUInteger _generation;
    NSTimeInterval _nextRewardCheck, _retryConsentAt;
    BOOL _allowed, _consenting, _automatic, _inStore;
}
@property (nonatomic,strong) StubView *root;
@end
@implementation TestBridge
- (void)emit:(NSDictionary *)e { [events addObject:e]; }
- (void)state:(NSString *)kind value:(NSString *)v { [self emit:@{@"kind":kind,@"value":v}]; }
- (void)loadTransition { abort(); }
- (void)clearAutomatic {}
- (BOOL)permitted { return _allowed; }
- (NSTimeInterval)rewardNow { return now; }
// BRIDGE_METHODS
@end

static void expect(BOOL value, const char *description) {
    if (!value) { fprintf(stderr,"FAIL %s\n",description); exit(1); }
    puts(description);
    checks++;
}
static void finish(BOOL success) {
    Completion done = pending.firstObject;
    [pending removeObjectAtIndex:0];
    done(success ? [GADRewardedAd new] : nil,
         success ? nil : [NSError errorWithDomain:@"test" code:1 userInfo:nil]);
}
static BOOL last(NSString *value) {
    return [events.lastObject[@"value"] isEqual:value];
}

int main(void) {
    @autoreleasepool {
        pending = [NSMutableArray array];
        events = [NSMutableArray array];
        TestBridge *b = [TestBridge new];
        b.root = [StubView new];
        NSArray *names = @[@"gems", @"gold", @"undo", @"compass", @"rescue"];
        NSMutableDictionary *ids = [NSMutableDictionary dictionary];
        for (NSString *kind in names) ids[kind] = @"sample";
        b->_units = [ids copy];
        [b checkRewards:YES];
        expect(requests==0,"no request without consent");
        b->_allowed = YES;
        [b checkRewards:NO];
        [b checkRewards:YES];
        expect(requests==1 && last(@"loading"),"one sample request for five buttons");
        finish(NO);
        expect(last(@"retrying") && b->_nextRewardCheck==1010,"error schedules recovery");
        now = 1009;
        [b checkRewards:YES];
        expect(requests==1,"shop cannot bypass retry delay");
        now = 1010;
        b->_inStore = YES;
        [b checkRewards:NO];
        expect(requests==1 && b->_nextRewardCheck==1012,"defer during StoreKit");
        b->_inStore = NO;
        now = 1012;
        [b checkRewards:NO];
        finish(YES);
        expect(requests==2 && last(@"ready") && [events.lastObject[@"placements"] isEqual:names],
               "successful retry updates all five choices");
        NSDictionary *choice = @{@"kind":@"gold", @"id":@"session1"};
        [b show:choice];
        expect(shown==1 && b->_presented!=nil,"present the shared ad");
        [b checkRewards:YES];
        expect(requests==2,"no duplicate while presenting");
        [b end:b->_presented event:@"closed"];
        expect(requests==3 && last(@"loading"),"replace consumed ad");
        grant();
        expect([events.lastObject[@"event"] isEqual:@"earned"] &&
               [events.lastObject[@"kind"] isEqual:@"gold"] &&
               [events.lastObject[@"id"] isEqual:@"session1"],"late earned event retains selection");
        now += 60;
        [b checkRewards:NO];
        expect(last(@"retrying") && b->_nextRewardCheck==now+10,"lost callback times out");
        now += 10;
        [b checkRewards:NO];
        finish(YES);
        expect(requests==4 && last(@"loading"),"late success cannot replace a newer request");
        [b invalidate];
        [b checkRewards:YES];
        finish(YES);
        expect(!b->_rewardSlots && !b->_nextRewardCheck && requests==4,"old permission epoch discarded");
        b->_allowed = YES;
        for (NSString *kind in names) ids[kind] = kind;
        b->_units = [ids copy];
        [b checkRewards:NO];
        expect(requests==9 && pending.count==5,"five distinct units remain isolated");
        while (pending.count) finish(YES);
        now += 3300;
        [b checkRewards:NO];
        expect(requests==14 && last(@"loading"),"stale ads replaced before presentation");
        while (pending.count) finish(YES);
        [b show:@{@"kind":@"rescue",@"id":@"session2"}];
        [b end:b->_presented event:@"failed"];
        expect(requests==14 && last(@"retrying"),"failed presentation backs off");
        [b show:@{@"kind":@"undo",@"id":@"session3"}];
        expect(shown==3,"unrelated reward still available");
        grant();
        expect([events.lastObject[@"kind"] isEqual:@"undo"],"selection stays independent");
        [b end:b->_presented event:@"closed"];
        expect(requests==15,"refill only consumed unit");
        printf("%d native reward checks passed\n",checks);
    }
    return 0;
}
'''


def main():
    root = Path(__file__).resolve().parent / "ios"
    source = (root / "DLBridge.m").read_text()
    slot = source[source.index("@interface DLRewardSlot"):source.index("// Explicit Objective-C")]
    methods = source[source.index("- (void)invalidate {"):source.index("- (void)consent:")]
    methods += source[source.index("- (void)publishSlot:"):source.index("- (void)adWillPresentFullScreenContent:")]
    methods += source[source.index("- (void)end:"):source.index("- (void)adDidDismissFullScreenContent:")]
    with tempfile.TemporaryDirectory() as tmp:
        code, exe = Path(tmp)/"reward.m", Path(tmp)/"reward"
        code.write_text(HOST.replace("// REWARD_SLOT",slot).replace("// BRIDGE_METHODS",methods))
        subprocess.run(["xcrun","--sdk","macosx","clang","-fobjc-arc","-fblocks",
                        "-I",str(root),"-framework","Foundation",str(code),"-o",str(exe)],check=True)
        subprocess.run([str(exe)],check=True)


if __name__ == "__main__":
    main()
