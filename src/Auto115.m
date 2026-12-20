#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#import "Payload.h"
#include "WakeState.h"

// Auto115 1.0.0. Deliberately no filesystem, clipboard, network or logging API.
static LXWakeState AState;
static __weak WKWebView *AView;
static NSString *AID;
static BOOL AReady, ARecovered;
static NSUInteger AResumes;
static NSTimeInterval AStartupUntil;
static NSMutableArray *AObservers;
typedef WKNavigation *(*ALoadFn)(WKWebView *,SEL,NSURLRequest *);
static ALoadFn AOriginal;
static WKContentWorld *AWorld(void) {
    return [WKContentWorld worldWithName:@"local.auto115.task.100"];
}
static BOOL AURL(NSURL *url,BOOL entry) {
    if (!url) return NO;
    NSURLComponents *u=[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES];
    BOOL tls=[u.scheme.lowercaseString isEqual:@"https"];
    if ((!tls && !(entry && [u.scheme.lowercaseString isEqual:@"http"])) ||
        ![u.host.lowercaseString isEqual:@"115.com"] || u.user || u.password || u.fragment.length ||
        (u.port && u.port.integerValue!=(tls?443:80)) || u.percentEncodedQuery.length>96) return NO;
    if (![u.percentEncodedPath isEqual:@"/lx"] && (entry || ![u.percentEncodedPath isEqual:@"/lx/"])) return NO;
    if (entry && u.queryItems.count!=2) return NO;
    unsigned task=0,empty=0,page=0;
    for (NSURLQueryItem *item in u.queryItems) {
        if ([item.name isEqual:@"taskdg"] && [item.value isEqual:@"1"] && !task) task++;
        else if ([item.name isEqual:@"url"] && item.value && !item.value.length && !empty) empty++;
        else if (!entry && [item.name isEqual:@"page"] && !page) {
            NSString *v=item.value;
            if (!v.length || v.length>9 || [v characterAtIndex:0]<'1' || [v characterAtIndex:0]>'9') return NO;
            for (NSUInteger i=1;i<v.length;i++)
                if ([v characterAtIndex:i]<'0' || [v characterAtIndex:i]>'9') return NO;
            page++;
        } else return NO;
    }
    return entry ? task==1 && empty==1 : task==empty;
}
static void ADetach(WKWebView *view,BOOL cancel) {
    AView=nil; AID=nil; AResumes=0;
    if (cancel && view) {
        @try {
            [view callAsyncJavaScript:@"window[Symbol.for('local.auto115.task.100')]?.cancel?.(); return true;"
                arguments:@{} inFrame:nil inContentWorld:AWorld() completionHandler:nil];
        } @catch (__unused NSException *e) {}
    }
}
static void AStop(void) {
    WKWebView *view=AView; BOOL cancel=AState.claimed;
    LXWakeClear(&AState); ADetach(view,cancel);
}
static BOOL AVisible(WKWebView *view) {
    UIWindow *w=view.window;
    if (!w || !w.isKeyWindow || w.windowLevel!=UIWindowLevelNormal ||
        w.windowScene.activationState!=UISceneActivationStateForegroundActive) return NO;
    CGRect box=CGRectIntersection([view convertRect:view.bounds toView:w],w.bounds);
    if (CGRectIsNull(box) || CGRectIsEmpty(box)) return NO;
    for (UIView *v=view;v;v=v.superview)
        if (v.hidden || v.alpha<0.9 || !v.userInteractionEnabled) return NO;
    UIView *hit=[w hitTest:CGPointMake(CGRectGetMidX(box),CGRectGetMidY(box)) withEvent:nil];
    return hit && (hit==view || [hit isDescendantOfView:view]);
}
static void ATry(WKWebView *view) {
    if (!AID || !view || view!=AView) return;
    NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
    if (LXWakeExpired(&AState,now)) {AStop();return;}
    if (!AReady || !AState.configured || !AState.enabled || AState.claimed) return;
    if (view.loading) {AState.loaded=1;return;}
    BOOL active=UIApplication.sharedApplication.applicationState==UIApplicationStateActive;
    if (!active || !LXWakeCanClaim(&AState,now,active,AVisible(view),AURL(view.URL,NO),view.loading)) return;
    // Irrevocable consumption precedes dispatch: no retry on errors or lost replies.
    AState.claimed=1;
    long long remain=(long long)((AState.until-now)*1000);
    NSDictionary *ticket=@{@"autoStart":@YES,@"host":@"PersonalCloud",@"id":AID,
        @"expiresAtMs":@((long long)(NSDate.date.timeIntervalSince1970*1000)+remain)};
    NSString *body=[[NSString alloc] initWithBytes:Auto115Program length:sizeof(Auto115Program)-1 encoding:NSUTF8StringEncoding];
    if (!body) return;
    @try {
        [view callAsyncJavaScript:body arguments:@{@"ticket":ticket} inFrame:nil
            inContentWorld:AWorld() completionHandler:nil];
    } @catch (__unused NSException *e) {} // Remain consumed; never submit twice.
}
static void ASchedule(void) {
    if (!AState.present) return;
    NSUInteger epoch=AState.epoch;
    __weak WKWebView *view=AView;
    static const double times[]={0.02,0.18,0.50,0.95,1.5,2.4,3.8,5.5,8.0,10.5,12.1};
    for (unsigned i=0;i<sizeof(times)/sizeof(*times);i++)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(times[i]*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            if (epoch==AState.epoch) { @try {ATry(view);} @catch (__unused NSException *e) {AStop();} }
        });
}
static void ANavigation(WKWebView *view,NSURL *url) {
    if (!NSThread.isMainThread || !view) return;
    if (!AURL(url,YES)) {
        if (view==AView && !AURL(url,NO)) AStop();
        return;
    }
    NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
    if (view==AView && AID && now-AState.began<1.5) return;
    BOOL active=AReady && UIApplication.sharedApplication.applicationState==UIApplicationStateActive;
    AStop();
    if (!LXWakeCapture(&AState,now,active)) return;
    AView=view; AID=NSUUID.UUID.UUIDString;
    ASchedule(); // Waiting in background does not click or extend the deadline.
}
static void ARecoverView(UIView *view,unsigned depth,unsigned *count) {
    if (!view || depth>24 || *count>=1000 || AState.present || ARecovered || view.hidden || view.alpha<0.9) return;
    ++*count;
    if ([view isKindOfClass:WKWebView.class]) {
        WKWebView *web=(WKWebView *)view;
        if (web.loading && AURL(web.URL,YES)) {
            ARecovered=YES; ANavigation(web,web.URL);
            if (web==AView && web.loading) AState.loaded=1;
        }
        return;
    }
    for (UIView *child in view.subviews) {
        if (*count>=1000 || AState.present || ARecovered) break;
        ARecoverView(child,depth+1,count);
    }
}
static void ARecover(void) {
    if (!AReady || ARecovered || AState.present || NSProcessInfo.processInfo.systemUptime>AStartupUntil ||
        UIApplication.sharedApplication.applicationState!=UIApplicationStateActive) return;
    unsigned count=0;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState!=UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows)
            if (w.isKeyWindow && w.windowLevel==UIWindowLevelNormal) ARecoverView(w,0,&count);
    }
}
static void AAwake(void) {
    @try {
        ARecover();
        if (!AState.present || !AState.configured) return;
        ATry(AView);
        if (!AState.claimed && AResumes++<4) ASchedule();
    } @catch (__unused NSException *e) {AStop();}
}
static WKNavigation *AOpen(WKWebView *view,SEL cmd,NSURLRequest *request) {
    if (NSThread.isMainThread) {
        @try {ANavigation(view,request.URL);} @catch (__unused NSException *e) {AStop();}
    }
    WKNavigation *result=AOriginal(view,cmd,request); // Preserve original exactly once.
    if (NSThread.isMainThread && view==AView && view.loading) AState.loaded=1;
    return result;
}
static BOOL AInstallHook(void) {
    if (AOriginal) return YES;
    if (!NSThread.isMainThread) return NO;
    Method m=class_getInstanceMethod(WKWebView.class,@selector(loadRequest:));
    if (!m || method_getNumberOfArguments(m)!=3) return NO;
    char ret[24]={0},arg[24]={0};
    method_getReturnType(m,ret,sizeof(ret));method_getArgumentType(m,2,arg,sizeof(arg));
    if (ret[0]!='@' || arg[0]!='@') return NO;
    IMP current=method_getImplementation(m);
    if (!current || current==(IMP)AOpen) return NO;
    // A process-wide marker also refuses a second copy with a different filename.
    const void *key=(const void *)NSSelectorFromString(@"auto115_private_owner_100");
    if (objc_getAssociatedObject(WKWebView.class,key)) return NO;
    objc_setAssociatedObject(WKWebView.class,key,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    AOriginal=(ALoadFn)current;
    AOriginal=(ALoadFn)method_setImplementation(m,(IMP)AOpen);
    return AOriginal!=NULL;
}
static void AOn(NSNotificationName name,void (^fn)(NSNotification *)) {
    id token=[NSNotificationCenter.defaultCenter addObserverForName:name object:nil
        queue:NSOperationQueue.mainQueue usingBlock:fn];
    [AObservers addObject:token];
}
static void AStart(void) {
    if (AReady || !AOriginal) return;
    AObservers=[NSMutableArray array];
    LXWakeConfigure(&AState,1); AReady=YES;
    AStartupUntil=NSProcessInfo.processInfo.systemUptime+3.0;
    AOn(UIApplicationDidBecomeActiveNotification,^(__unused NSNotification *n){AAwake();});
    AOn(UIWindowDidBecomeKeyNotification,^(__unused NSNotification *n){AAwake();});
    AOn(UISceneDidActivateNotification,^(__unused NSNotification *n){AAwake();});
    AOn(UIApplicationWillResignActiveNotification,^(__unused NSNotification *n){
        WKWebView *view=AView;
        if (LXWakeResign(&AState)) ADetach(view,YES);
    });
    AOn(UIApplicationDidEnterBackgroundNotification,^(__unused NSNotification *n){
        WKWebView *view=AView; BOOL cancel=AState.claimed;
        if (LXWakeBackground(&AState)) ADetach(view,cancel);
    });
    AAwake();
    static const double scan[]={0.2,0.6,1.2,2.4};
    for (unsigned i=0;i<sizeof(scan)/sizeof(*scan);i++)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(scan[i]*NSEC_PER_SEC)),dispatch_get_main_queue(),^{AAwake();});
}
__attribute__((constructor)) static void Auto115Load(void) {
    @autoreleasepool {
        NSBundle *b=NSBundle.mainBundle;
        // Allows a normal signer to change CFBundleIdentifier, NOT the executable.
        if (![b.bundlePath.pathExtension isEqual:@"app"] ||
            ![[b objectForInfoDictionaryKey:@"CFBundleExecutable"] isEqual:@"PersonalCloud"] ||
            ![b.executablePath.lastPathComponent isEqual:@"PersonalCloud"]) return;
        if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion<16) return;
        if (NSThread.isMainThread) {
            if (!AInstallHook()) return;
            dispatch_async(dispatch_get_main_queue(),^{AStart();});
        } else dispatch_async(dispatch_get_main_queue(),^{if(AInstallHook()) AStart();});
    }
}
