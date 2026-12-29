#import <UIKit/UIKit.h>
#include <stdlib.h>
#include <string.h>
#import <GoogleMobileAds/GoogleMobileAds.h>
#import <UserMessagingPlatform/UserMessagingPlatform.h>

// Explicit Objective-C selectors on the main-actor Swift storefront.
@interface DLStore : NSObject
- (void)start:(NSArray<NSString *> *)keys reply:(void (^)(NSDictionary *))reply;
- (void)handle:(NSDictionary *)row;
@end

@interface DLBridge : NSObject <GADBannerViewDelegate, GADFullScreenContentDelegate>
@end

@implementation DLBridge {
    DLStore *_store;
    NSString *_nonce;
    NSMutableArray<NSDictionary *> *_events;
    NSMutableDictionary<NSString *, id> *_ads;
    NSMutableDictionary<NSString *, NSDate *> *_loaded;
    NSMutableDictionary<NSString *, NSDate *> *_attempt;
    NSMutableSet<NSString *> *_loading;
    NSDictionary *_units;
    GADBannerView *_banner;
    id _presented;
    NSDictionary *_placement;
    BOOL _online, _allowed, _automatic, _started, _consenting, _initialized, _inStore;
    BOOL _retryQueued, _needsConsent;
    NSUInteger _generation;
}

static DLBridge *service;

// Observe only. No store lookup, network monitor, SDK or modal before Godot
// has actually rendered the interactive menu and sent a fresh session nonce.
__attribute__((constructor)) static void installLimanBridge(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        service = [DLBridge new];
        [NSTimer scheduledTimerWithTimeInterval:0.08 target:service selector:@selector(tick:)
                                        userInfo:nil repeats:YES];
    });
}

- (UIViewController *)root {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive ||
            ![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window.rootViewController;
        }
    }
    return nil;
}

- (void)emit:(NSDictionary *)message {
    NSAssert(NSThread.isMainThread, @"Main thread only");
    NSMutableDictionary *row = message.mutableCopy;
    row[@"session"] = _nonce;
    [_events addObject:row];
}

- (void)state:(NSString *)kind value:(NSString *)value {
    [self emit:@{@"event":@"state", @"kind":kind, @"value":value}];
}

- (void)tick:(NSTimer *)timer {
    if (_needsConsent && _online && !_inStore && !_presented && !_consenting &&
        self.root && !self.root.presentedViewController) {
        [self consent:NO];
    }
    const char *raw = getenv("DL9_COMMAND");
    if (raw) {
        NSData *data = [NSData dataWithBytes:raw length:strlen(raw)];
        unsetenv("DL9_COMMAND");
        NSDictionary *row = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        if ([row isKindOfClass:NSDictionary.class]) [self handle:row];
    }
    if (_events.count && !getenv("DL9_EVENT")) {
        NSData *data = [NSJSONSerialization dataWithJSONObject:_events.firstObject options:0 error:NULL];
        NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (json && setenv("DL9_EVENT",json.UTF8String,1)==0) [_events removeObjectAtIndex:0];
    }
}

- (NSDictionary *)configuredUnits {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    if (![info[@"DLDemoMode"] isKindOfClass:NSNumber.class] ||
        ![info[@"GADDelayAppMeasurementInit"] boolValue]) return nil;
    BOOL demo = [info[@"DLDemoMode"] boolValue];
    if (info[demo ? @"DLAdUnits" : @"DLTestAdUnits"] ||
        info[demo ? @"DLAdsEnabled" : @"DLTestAdsEnabled"] ||
        ![info[demo ? @"DLTestAdsEnabled" : @"DLAdsEnabled"] boolValue]) return nil;
    NSString *app = info[@"GADApplicationIdentifier"];
    NSDictionary *units = info[demo ? @"DLTestAdUnits" : @"DLAdUnits"];
    if (![app isKindOfClass:NSString.class] || ![units isKindOfClass:NSDictionary.class] ||
        units.count != 7 || ![app hasPrefix:@"ca-app-pub-"]) return nil;
    NSArray *parts = [app componentsSeparatedByString:@"~"];
    if (parts.count != 2 || [parts[0] length] != 27 || [parts[1] length] != 10) return nil;
    NSString *prefix = [parts[0] stringByAppendingString:@"/"];
    if (demo != [app hasPrefix:@"ca-app-pub-3940256099942544~"]) return nil;
    if (!demo && [NSSet setWithArray:units.allValues].count != units.count) return nil;
    for (NSString *key in @[@"banner", @"transition", @"gems", @"gold", @"undo", @"compass", @"rescue"]) {
        NSString *value = units[key];
        if (![value isKindOfClass:NSString.class] || ![value hasPrefix:prefix] ||
            value.length != prefix.length + 10) return nil;
    }
    return units;
}

- (void)handle:(NSDictionary *)row {
    NSString *op = row[@"op"];
    if ([op isEqual:@"start"] && !_nonce && [row[@"session"] length]==32) {
        _nonce = row[@"session"];
        _events = [NSMutableArray array];
        _ads = [NSMutableDictionary dictionary];
        _loaded = [NSMutableDictionary dictionary];
        _attempt = [NSMutableDictionary dictionary];
        _loading = [NSMutableSet set];
        _units = [self configuredUnits];
        _store = [DLStore new];
        [_store start:row[@"products"] reply:^(NSDictionary *message) {
            [self emit:message];
            if ([message[@"event"] isEqual:@"online"]) {
                BOOL connected = [message[@"value"] boolValue];
                if (self->_online == connected) return;
                self->_online = connected;
                if (self->_online) [self consent:NO];
                else [self invalidate];
            } else if ([message[@"event"] isEqual:@"verified"]) {
                if ([message[@"sku"] isEqual:@"removeads"] && ![message[@"revoked"] boolValue]) {
                    self->_automatic = NO;
                    [self clearAutomatic];
                }
                self->_inStore = NO;
            } else if ([message[@"event"] isEqual:@"purchase"]) {
                self->_inStore = NO;
            }
        }];
        return;
    }
    if (!_nonce || ![_nonce isEqual:row[@"session"]]) return;
    if ([op isEqual:@"auto"]) {
        _automatic = [row[@"enabled"] boolValue];
        if (_automatic) [self loadAutomatic]; else [self clearAutomatic];
    } else if ([op isEqual:@"banner"]) {
        [_banner removeFromSuperview];
        UIView *view = self.root.view;
        if (_banner && view && _automatic && _allowed && [row[@"enabled"] boolValue]) {
            [view addSubview:_banner];
            _banner.translatesAutoresizingMaskIntoConstraints = NO;
            [NSLayoutConstraint activateConstraints:@[
                [_banner.centerXAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.centerXAnchor],
                [_banner.bottomAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.bottomAnchor]
            ]];
        }
    } else if ([op isEqual:@"show"]) {
        [self show:row];
    } else if ([op isEqual:@"options"]) {
        [self consent:YES];
    } else {
        if ([op isEqual:@"buy"] || [op isEqual:@"restore"]) _inStore = YES;
        [_store handle:row];
        if ([op isEqual:@"refresh"]) {
            if (_allowed) [self preload]; else [self consent:NO];
        }
    }
}

- (void)clearAutomatic {
    [_banner removeFromSuperview];
    _banner.delegate = nil;
    _banner = nil;
    [_ads removeObjectForKey:@"transition"];
    [self emit:@{@"event":@"banner", @"ratio":@0}];
}

- (void)invalidate {
    _generation++;
    _allowed = NO;
    [self clearAutomatic];
    [_ads removeAllObjects];
    [_loading removeAllObjects];
    [_loaded removeAllObjects];
    for (NSString *kind in _units) [self state:kind value:@"unavailable"];
}

- (void)consent:(BOOL)options {
    if (!_units || !_online || _consenting) return;
    if (_presented || _inStore || !self.root || self.root.presentedViewController) {
        if (!options) _needsConsent = YES;
        return;
    }
    _needsConsent = NO;
    _consenting = YES;
    [self invalidate];
    NSUInteger generation = _generation;
    UMPConsentInformation *info = UMPConsentInformation.sharedInstance;
    void (^finished)(NSError *) = ^(NSError *error) {
        self->_consenting = NO;
        if (generation != self->_generation) {
            self->_needsConsent = self->_online;
            return;
        }
        [self emit:@{@"event":@"privacy", @"required":@(info.privacyOptionsRequirementStatus ==
                           UMPPrivacyOptionsRequirementStatusRequired)}];
        if (error || !self->_online || !info.canRequestAds) return;
        self->_allowed = YES;
        if (self->_started) { [self preload]; return; }
        self->_started = YES;
        GADRequestConfiguration *config = GADMobileAds.sharedInstance.requestConfiguration;
        config.publisherPrivacyPersonalizationState = GADPublisherPrivacyPersonalizationStateDisabled;
        [config setPublisherFirstPartyIDEnabled:NO];
        config.maxAdContentRating = GADMaxAdContentRatingGeneral;
        NSNumber *age = [NSBundle.mainBundle objectForInfoDictionaryKey:@"DLAgeTreatment"];
        if (age) config.ageRestrictedTreatment = (GADAgeRestrictedTreatment)age.integerValue;
        [GADMobileAds.sharedInstance startWithCompletionHandler:^(GADInitializationStatus *status) {
            self->_initialized = YES;
            [self preload];
        }];
    };
    if (options) {
        [UMPConsentForm presentPrivacyOptionsFormFromViewController:self.root completionHandler:finished];
    } else {
        UMPRequestParameters *params = [UMPRequestParameters new];
        params.tagForUnderAgeOfConsent = [[NSBundle.mainBundle objectForInfoDictionaryKey:@"DLUnderAge"] boolValue];
        [info requestConsentInfoUpdateWithParameters:params completionHandler:^(NSError *error) {
            if (error || generation != self->_generation || !self.root ||
                self.root.presentedViewController || self->_presented || self->_inStore) {
                self->_consenting = NO;
                self->_needsConsent = !error && self->_online;
                return;
            }
            [UMPConsentForm loadAndPresentIfRequiredFromViewController:self.root completionHandler:finished];
        }];
    }
}

- (BOOL)permitted {
    return _units && _online && _allowed && _initialized && UMPConsentInformation.sharedInstance.canRequestAds;
}

- (void)retryPreload {
    if (_retryQueued) return;
    _retryQueued = YES;
    [NSTimer scheduledTimerWithTimeInterval:60 repeats:NO block:^(NSTimer *timer) {
        self->_retryQueued = NO;
        if (!self.permitted) return;
        if (!self.root || self->_inStore || self->_presented) {
            [self retryPreload];
            return;
        }
        [self preload];
    }];
}

- (BOOL)throttled:(NSString *)kind {
    if (_attempt[kind] && [_attempt[kind] timeIntervalSinceNow]>-30) {
        [self retryPreload];
        return YES;
    }
    _attempt[kind] = NSDate.date;
    return NO;
}

- (void)loadAutomatic {
    if (!_automatic || !self.permitted) return;
    if (!self.root) { [self retryPreload]; return; }
    [self load:@"transition"];
    if (_banner || [self throttled:@"banner"]) return;
    CGFloat width = floor(self.root.view.safeAreaLayoutGuide.layoutFrame.size.width);
    if (width<320) { [self retryPreload]; return; }
    GADAdSize adSize = GADLargePortraitAnchoredAdaptiveBannerAdSizeWithWidth(width);
    _banner = [[GADBannerView alloc] initWithAdSize:adSize];
    _banner.adUnitID = _units[@"banner"];
    _banner.delegate = self;
    _banner.rootViewController = self.root;
    [_banner loadRequest:[GADRequest request]];
}

- (void)bannerViewDidReceiveAd:(GADBannerView *)view {
    if (view!=_banner || !_automatic || !self.permitted) return;
    CGFloat height = self.root.view.bounds.size.height;
    if (height>0) [self emit:@{@"event":@"banner", @"ratio":@(view.adSize.size.height/height)}];
}

- (void)bannerView:(GADBannerView *)view didFailToReceiveAdWithError:(NSError *)error {
    if (view==_banner) {
        [view removeFromSuperview];
        _banner = nil;
        [self emit:@{@"event":@"banner", @"ratio":@0}];
        [self retryPreload];
    }
}

- (void)preload {
    [self loadAutomatic];
    for (NSString *kind in @[@"gems",@"gold",@"undo",@"compass",@"rescue"]) [self load:kind];
}

- (void)load:(NSString *)kind {
    BOOL transition = [kind isEqual:@"transition"];
    if (!self.permitted || (transition && !_automatic) || [_loading containsObject:kind] ||
        _ads[kind] || !_units[kind] || [self throttled:kind]) return;
    [_loading addObject:kind];
    [self state:kind value:@"loading"];
    NSUInteger generation = _generation;
    void (^done)(id, NSError *) = ^(id ad, NSError *error) {
        if (generation!=self->_generation) return;
        [self->_loading removeObject:kind];
        if (error || !ad || !self.permitted || (transition && !self->_automatic)) {
            [self state:kind value:@"unavailable"];
            if (self.permitted && (!transition || self->_automatic)) [self retryPreload];
            return;
        }
        self->_ads[kind] = ad;
        self->_loaded[kind] = NSDate.date;
        [self state:kind value:@"ready"];
    };
    if (transition) {
        [GADInterstitialAd loadWithAdUnitID:_units[kind] request:[GADRequest request]
            completionHandler:^(GADInterstitialAd *ad, NSError *error) { done(ad,error); }];
    } else {
        [GADRewardedAd loadWithAdUnitID:_units[kind] request:[GADRequest request]
            completionHandler:^(GADRewardedAd *ad, NSError *error) { done(ad,error); }];
    }
}

- (void)show:(NSDictionary *)row {
    NSString *kind = row[@"kind"];
    id ad = _ads[kind];
    BOOL transition = [kind isEqual:@"transition"];
    if (!ad || _presented || _inStore || !self.permitted || !self.root ||
        self.root.presentedViewController || (transition && !_automatic) ||
        [_loaded[kind] timeIntervalSinceNow]<-3300) {
        [self emit:@{@"event":@"failed",@"id":row[@"id"],@"kind":kind}];
        [_ads removeObjectForKey:kind];
        [self state:kind value:@"unavailable"];
        [self load:kind];
        return;
    }
    _placement = row;
    _presented = ad;
    [_ads removeObjectForKey:kind];
    if (transition) {
        GADInterstitialAd *screen = ad;
        screen.fullScreenContentDelegate = self;
        [screen presentFromRootViewController:self.root];
    } else {
        GADRewardedAd *reward = ad;
        reward.fullScreenContentDelegate = self;
        [reward presentFromRootViewController:self.root userDidEarnRewardHandler:^{
            // Capture the original command even if dismissal happens first.
            [self emit:@{@"event":@"earned",@"id":row[@"id"],@"kind":kind}];
        }];
    }
}

- (void)adWillPresentFullScreenContent:(id<GADFullScreenPresentingAd>)ad {
    if (ad==_presented)
        [self emit:@{@"event":@"shown",@"id":_placement[@"id"],@"kind":_placement[@"kind"]}];
}

- (void)end:(id)ad event:(NSString *)event {
    if (ad!=_presented) return;
    NSString *kind = _placement[@"kind"];
    [self emit:@{@"event":event,@"id":_placement[@"id"],@"kind":kind}];
    _presented = nil;
    _placement = nil;
    if ([event isEqual:@"closed"]) [_attempt removeObjectForKey:kind];
    else [self state:kind value:@"unavailable"];
    [self load:kind];
}

- (void)adDidDismissFullScreenContent:(id<GADFullScreenPresentingAd>)ad {
    [self end:ad event:@"closed"];
}

- (void)ad:(id<GADFullScreenPresentingAd>)ad didFailToPresentFullScreenContentWithError:(NSError *)error {
    [self end:ad event:@"failed"];
}
@end
