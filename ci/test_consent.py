"""Run DLBridge's real consent methods on macOS with deterministic SDK doubles.

No ad SDK is linked. This covers decisions and stale callbacks, not actual
network transfer or the publisher's live consent message.
"""
import json
import os
from pathlib import Path
import subprocess
import tempfile


HOST = r'''
#import <Foundation/Foundation.h>
#include <stdlib.h>

typedef void (^Callback)(NSError *);
enum { UMPPrivacyOptionsRequirementStatusRequired=1,
       GADPublisherPrivacyPersonalizationStateDisabled=2 };
typedef NSInteger GADAgeRestrictedTreatment;
static NSString *const GADMaxAdContentRatingGeneral = @"G";
static BOOL deferred;
static Callback pending;
static int starts, loads, optionsOpened, clears;
static BOOL lastRequired;

@interface FakeView : NSObject
@property (nonatomic, strong) id presentedViewController;
@end
@implementation FakeView
@end

@interface UMPRequestParameters : NSObject
@property BOOL tagForUnderAgeOfConsent;
@end
@implementation UMPRequestParameters
@end

@interface UMPConsentInformation : NSObject
@property BOOL canRequestAds;
@property NSInteger privacyOptionsRequirementStatus;
+ (instancetype)sharedInstance;
- (void)requestConsentInfoUpdateWithParameters:(id)params completionHandler:(Callback)done;
@end
@implementation UMPConsentInformation
+ (instancetype)sharedInstance {
    static UMPConsentInformation *info;
    if (!info) info=[self new];
    return info;
}
- (void)requestConsentInfoUpdateWithParameters:(id)params completionHandler:(Callback)done {
    if (deferred) pending=[done copy]; else done(nil);
}
@end
@interface UMPConsentForm : NSObject
@end
@implementation UMPConsentForm
+ (void)presentPrivacyOptionsFormFromViewController:(id)view completionHandler:(Callback)done {
    optionsOpened++; done(nil);
}
+ (void)loadAndPresentIfRequiredFromViewController:(id)view completionHandler:(Callback)done {
    done(nil);
}
@end
@interface GADRequestConfiguration : NSObject
@property NSInteger publisherPrivacyPersonalizationState;
@property BOOL publisherFirstPartyIDEnabled;
@property (strong) NSString *maxAdContentRating;
@property NSInteger ageRestrictedTreatment;
@end
@implementation GADRequestConfiguration
@end
@interface GADInitializationStatus : NSObject
@end
@interface GADMobileAds : NSObject
@property (strong) GADRequestConfiguration *requestConfiguration;
+ (instancetype)sharedInstance;
@end
@implementation GADMobileAds
+ (instancetype)sharedInstance {
    static GADMobileAds *ad;
    if (!ad) {
        ad=[self new]; ad.requestConfiguration=[GADRequestConfiguration new];
        ad.requestConfiguration.publisherFirstPartyIDEnabled=YES;
    }
    return ad;
}
- (void)startWithCompletionHandler:(void (^)(GADInitializationStatus *))done {
    starts++; done(nil);
}
@end
@interface Gate : NSObject {
@public
    BOOL _online, _allowed, _initialized, _consenting, _inStore, _needsConsent, _started;
    NSUInteger _generation;
    id _presented;
    NSDictionary *_units;
    NSMutableDictionary *_ads, *_loaded, *_rewardSlots;
    NSTimeInterval _nextRewardCheck, _retryConsentAt;
    NSMutableSet *_loading;
}
@property (nonatomic, strong) FakeView *root;
- (BOOL)permitted;
@end
@implementation Gate
- (void)emit:(NSDictionary *)message { lastRequired=[message[@"required"] boolValue]; }
- (void)state:(id)kind value:(id)value {}
- (void)clearAutomatic { clears++; }
- (void)preload { if (self.permitted) loads++; }
// CONSENT_METHODS
@end

static void check(BOOL ok, const char *name) {
    if (!ok) { fprintf(stderr,"Failed: %s\n",name); exit(1); }
    puts(name);
}

int main(void) {
    @autoreleasepool {
        Gate *g=[Gate new];
        g.root=[FakeView new];
        UMPConsentInformation *info=UMPConsentInformation.sharedInstance;
        info.privacyOptionsRequirementStatus=1;
        info.canRequestAds=YES;
        g->_online=YES;
        [g consent:NO];
        check(!starts && !g.permitted,"disabled channel prevents startup");
        g->_units=@{@"gold":@"non-serving"};
        g->_online=NO;
        [g consent:NO];
        check(!starts && !g.permitted,"offline start");
        g->_online=YES;
        info.canRequestAds=NO;
        [g consent:NO];
        check(!starts && !loads && lastRequired && !g.permitted,"no request permission, keep options");
        g->_inStore=YES;
        [g consent:NO];
        check(g->_needsConsent && !starts,"defer during store UI");
        g->_inStore=NO;
        deferred=YES;
        info.canRequestAds=YES;
        [g consent:NO];
        check(g->_consenting && !starts && pending!=nil,"no ads while update pending");
        g->_online=NO;
        [g invalidate];
        pending(nil);
        check(!g.permitted && !starts && !g->_consenting,"stale success after disconnect");
        deferred=NO;
        g->_online=YES;
        [g consent:NO];
        check(starts==1 && loads==1 && g.permitted,"permission allows one initialization");
        GADRequestConfiguration *config=GADMobileAds.sharedInstance.requestConfiguration;
        check(config.publisherPrivacyPersonalizationState==2 && !config.publisherFirstPartyIDEnabled &&
              [config.maxAdContentRating isEqual:@"G"],"nonpersonalized and publisher ID disabled");
        g->_ads=[@{@"gold":@1} mutableCopy];
        g->_loaded=[@{@"gold":@1} mutableCopy];
        g->_loading=[NSMutableSet setWithObject:@"gold"];
        int previous=clears;
        info.canRequestAds=NO;
        [g consent:YES];
        check(!g.permitted && optionsOpened==1 && loads==1 && !g->_ads.count &&
              !g->_loaded.count && !g->_loading.count && clears>previous,"withdrawal clears automatic and rewarded ads");
        info.canRequestAds=YES;
        [g consent:YES];
        check(g.permitted && starts==1 && loads==2,"reallow without double initialization");
        deferred=YES;
        [g consent:NO];
        pending([NSError errorWithDomain:@"OfflineTest" code:1 userInfo:nil]);
        check(!g.permitted && !g->_consenting && loads==2 && g->_retryConsentAt > 0,"error does not allow ads");
    }
    return 0;
}
'''

def main():
    source = (Path(__file__).parent / "ios/DLBridge.m").read_text()
    methods = source[source.index("- (void)invalidate {"):source.index("- (void)retryPreload {")]
    with tempfile.TemporaryDirectory() as tmp:
        code, exe = Path(tmp)/"gate.m", Path(tmp)/"gate"
        code.write_text(HOST.replace("// CONSENT_METHODS",methods))
        subprocess.run(["xcrun","--sdk","macosx","clang","-fobjc-arc","-fblocks","-framework",
                        "Foundation",str(code),"-o",str(exe)],check=True)
        cases = subprocess.check_output([str(exe)],text=True).splitlines()
    assert len(cases)==11
    out=Path(os.environ["OUT"])
    out.mkdir(exist_ok=True,parents=True)
    (out/"consent-test.json").write_text(json.dumps(
        {"source":os.environ["GITHUB_SHA"],"simulated":True,"cases":cases},indent=2))
    print("11 consent gate checks passed with isolated test doubles")

if __name__=="__main__":
    main()
