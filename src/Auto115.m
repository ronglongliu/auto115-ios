#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#import "Payload.h"
#include "WakeState.h"

// Auto115 1.0.1. Deliberately no filesystem, clipboard, network or logging API.
static LXWakeState AState;
static __weak WKWebView *AView;
static NSString *AID;
static BOOL AReady, ARecovered;
static NSUInteger AResumes;
static NSTimeInterval AStartupUntil, AExternalUntil;
static NSMutableArray *AObservers;
typedef WKNavigation *(*ALoadFn)(WKWebView *,SEL,NSURLRequest *);
typedef void (*ASceneOpenFn)(id,SEL,UIScene *,NSSet<UIOpenURLContext *> *);
typedef void (*ASceneConnectFn)(id,SEL,UIScene *,UISceneSession *,UISceneConnectionOptions *);
typedef BOOL (*AAppOpenFn)(id,SEL,UIApplication *,NSURL *,NSDictionary *);
static ALoadFn AOriginal;
static ASceneOpenFn ASceneOpenOriginal;
static ASceneConnectFn ASceneConnectOriginal;
static AAppOpenFn AAppOpenOriginal;
static void AAwake(void);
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
    if (![u.percentEncodedPath isEqual:@"/lx"] && ![u.percentEncodedPath isEqual:@"/lx/"]) return NO;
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
static BOOL AExternalActive(NSTimeInterval now) {
    return AExternalUntil>0 && now<AExternalUntil;
}
// A cross-app jump arrives as SceneDelegate URL context before 115 rewrites or loads
// its /lx/ page. Arm only when the embedded URL is the explicit empty entry.
static void AArmExternal(NSURL *incoming) {
    if (!incoming) return;
    @try {
        NSURL *inner=nil;
        NSString *s=incoming.absoluteString;
        NSString *prefix=@"oof.disk://openurl/";
        if (s.length>0 && s.length<=768 && [incoming.scheme.lowercaseString isEqual:@"oof.disk"] &&
            [s.lowercaseString hasPrefix:prefix]) {
            NSString *rest=[s substringFromIndex:prefix.length];
            inner=[NSURL URLWithString:rest];
            if (!AURL(inner,YES)) {
                NSString *decoded=[rest stringByRemovingPercentEncoding];
                if (decoded && ![decoded isEqual:rest]) inner=[NSURL URLWithString:decoded];
            }
        } else if (AURL(incoming,YES)) inner=incoming;
        if (inner && AURL(inner,YES)) {
            AExternalUntil=NSProcessInfo.processInfo.systemUptime+12.0;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.25*NSEC_PER_SEC)),dispatch_get_main_queue(),^{AAwake();});
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.0*NSEC_PER_SEC)),dispatch_get_main_queue(),^{AAwake();});
        }
    } @catch (__unused NSException *e) {}
}
static void AObserveContexts(NSSet<UIOpenURLContext *> *contexts) {
    if (![contexts isKindOfClass:NSSet.class]) return;
    for (id obj in contexts) {
        if (![obj isKindOfClass:UIOpenURLContext.class]) continue;
        NSURL *url=((UIOpenURLContext *)obj).URL;
        if (url) AArmExternal(url);
    }
}
static void ASceneOpen(id obj,SEL cmd,UIScene *scene,NSSet<UIOpenURLContext *> *contexts) {
    @try {AObserveContexts(contexts);} @catch (__unused NSException *e) {}
    if (ASceneOpenOriginal) ASceneOpenOriginal(obj,cmd,scene,contexts);
}
static void ASceneConnect(id obj,SEL cmd,UIScene *scene,UISceneSession *session,UISceneConnectionOptions *options) {
    @try {AObserveContexts(options.URLContexts);} @catch (__unused NSException *e) {}
    if (ASceneConnectOriginal) ASceneConnectOriginal(obj,cmd,scene,session,options);
}
static BOOL AAppOpen(id obj,SEL cmd,UIApplication *app,NSURL *url,NSDictionary *options) {
    @try {AArmExternal(url);} @catch (__unused NSException *e) {}
    return AAppOpenOriginal ? AAppOpenOriginal(obj,cmd,app,url,options) : NO;
}
static Class ASceneDelegateClass(void) {
    @try {
        NSBundle *b=NSBundle.mainBundle;
        id manifest=[b objectForInfoDictionaryKey:@"UIApplicationSceneManifest"];
        if ([manifest isKindOfClass:NSDictionary.class]) {
            id configs=((NSDictionary *)manifest)[@"UISceneConfigurations"];
            if ([configs isKindOfClass:NSDictionary.class]) {
                id roles=((NSDictionary *)configs)[@"UIWindowSceneSessionRoleApplication"];
                if ([roles isKindOfClass:NSArray.class]) for (id cfg in (NSArray *)roles) {
                    if (![cfg isKindOfClass:NSDictionary.class]) continue;
                    id name=((NSDictionary *)cfg)[@"UISceneDelegateClassName"];
                    if (![name isKindOfClass:NSString.class]) continue;
                    Class c=NSClassFromString(name);
                    if (c) return c;
                }
            }
        }
    } @catch (__unused NSException *e) {}
    Class c=NSClassFromString(@"PersonalCloud.SceneDelegate");
    if (c) return c;
    return objc_getClass("_TtC13PersonalCloud13SceneDelegate");
}
static BOOL AInstallSceneHooks(void) {
    Class c=ASceneDelegateClass();
    if (!c) return NO;
    if (!ASceneOpenOriginal) {
        Method m=class_getInstanceMethod(c,@selector(scene:openURLContexts:));
        if (m && method_getNumberOfArguments(m)==4) {
            char ret[8]={0}; method_getReturnType(m,ret,sizeof(ret));
            BOOL ok=ret[0]=='v';
            for (unsigned i=2;i<4&&ok;i++) {char t[8]={0};method_getArgumentType(m,i,t,sizeof(t));if(t[0]!='@')ok=NO;}
            if (ok) {
                IMP current=method_getImplementation(m);
                if (current && current!=(IMP)ASceneOpen) {
                    ASceneOpenOriginal=(ASceneOpenFn)current;
                    ASceneOpenOriginal=(ASceneOpenFn)method_setImplementation(m,(IMP)ASceneOpen);
                }
            }
        }
    }
    if (!ASceneConnectOriginal) {
        Method m=class_getInstanceMethod(c,@selector(scene:willConnectToSession:options:));
        if (m && method_getNumberOfArguments(m)==5) {
            char ret[8]={0}; method_getReturnType(m,ret,sizeof(ret));
            BOOL ok=ret[0]=='v';
            for (unsigned i=2;i<5&&ok;i++) {char t[8]={0};method_getArgumentType(m,i,t,sizeof(t));if(t[0]!='@')ok=NO;}
            if (ok) {
                IMP current=method_getImplementation(m);
                if (current && current!=(IMP)ASceneConnect) {
                    ASceneConnectOriginal=(ASceneConnectFn)current;
                    ASceneConnectOriginal=(ASceneConnectFn)method_setImplementation(m,(IMP)ASceneConnect);
                }
            }
        }
    }
    return ASceneOpenOriginal || ASceneConnectOriginal;
}
static void AInstallAppDelegateHook(void) {
    if (AAppOpenOriginal) return;
    @try {
        id delegate=UIApplication.sharedApplication.delegate;
        if (!delegate) return;
        Method m=class_getInstanceMethod(object_getClass(delegate),@selector(application:openURL:options:));
        if (!m || method_getNumberOfArguments(m)!=5) return;
        char ret[8]={0}; method_getReturnType(m,ret,sizeof(ret));
        if (ret[0]!='B' && ret[0]!='c') return;
        for (unsigned i=2;i<5;i++) {char t[8]={0};method_getArgumentType(m,i,t,sizeof(t));if(t[0]!='@')return;}
        IMP current=method_getImplementation(m);
        if (!current || current==(IMP)AAppOpen) return;
        AAppOpenOriginal=(AAppOpenFn)current;
        AAppOpenOriginal=(AAppOpenFn)method_setImplementation(m,(IMP)AAppOpen);
    } @catch (__unused NSException *e) {}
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
    NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
    BOOL entry=AURL(url,YES);
    BOOL external=!entry && AExternalActive(now) && AURL(url,NO);
    if (!entry && !external) {
        if (view==AView && !AURL(url,NO)) AStop();
        return;
    }
    if (AExternalActive(now)) AExternalUntil=0; // consume the scene-armed jump before capture.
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
        NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
        BOOL direct=web.loading && AURL(web.URL,YES);
        BOOL external=AExternalActive(now) && AURL(web.URL,NO) && AVisible(web);
        if (direct || external) {
            ARecovered=YES; ANavigation(web,web.URL);
            if (web==AView) AState.loaded=1;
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
    @synchronized (WKWebView.class) {
        if (AOriginal) return YES;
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
}
static void AOn(NSNotificationName name,void (^fn)(NSNotification *)) {
    id token=[NSNotificationCenter.defaultCenter addObserverForName:name object:nil
        queue:NSOperationQueue.mainQueue usingBlock:fn];
    [AObservers addObject:token];
}
static void AStart(void) {
    if (AReady || !AOriginal) return;
    AObservers=[NSMutableArray array];
    AInstallSceneHooks();
    AInstallAppDelegateHook();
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
        AInstallSceneHooks();
        if (!AInstallHook()) return;
        dispatch_async(dispatch_get_main_queue(),^{
            AInstallSceneHooks();
            AInstallAppDelegateHook();
            AStart();
        });
    }
}
