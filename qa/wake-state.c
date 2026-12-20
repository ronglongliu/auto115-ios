#include <stdio.h>
#include "../src/WakeState.h"
static unsigned checks, failures;
#define CHECK(x) do { ++checks; if (!(x)) { ++failures; printf("FAIL line %u\n",__LINE__); } } while(0)
static int claim(LXWakeState *s,double now,int active,int visible,int landing,int loading) {
    int ok=LXWakeCanClaim(s,now,active,visible,landing,loading);
    if(ok) s->claimed=1;
    return ok;
}
static void scenarios(void) {
    LXWakeState s={0};
    CHECK(LXWakeCapture(&s,100,0)); unsigned epoch=s.epoch;
    s.loaded=1;
    CHECK(!claim(&s,101,1,1,1,0)); // config not yet read
    CHECK(!LXWakeResign(&s) && s.present && s.epoch==epoch);
    CHECK(!LXWakeBackground(&s) && s.present);
    LXWakeConfigure(&s,1);
    CHECK(s.until==112 && s.epoch==epoch); // no new deadline
    CHECK(!claim(&s,102,0,1,1,0)); // cannot execute in background
    CHECK(claim(&s,103,1,1,1,0));
    CHECK(!claim(&s,103,1,1,1,0));
    CHECK(LXWakeResign(&s) && !s.present && s.epoch!=epoch);
    CHECK(!claim(&s,104,1,1,1,0)); // dispatched->inactive: never replay
    CHECK(LXWakeCapture(&s,110,0));
    s.loaded=1;
    CHECK(!LXWakeBackground(&s) && s.present); // incoming background URL
    CHECK(claim(&s,111,1,1,1,0));
    CHECK(LXWakeBackground(&s) && !s.present);
    CHECK(LXWakeCapture(&s,120,1));s.loaded=1;
    CHECK(!LXWakeResign(&s) && s.present); // transient inactive, not background
    CHECK(claim(&s,121,1,1,1,0));
    LXWakeClear(&s);
    CHECK(LXWakeCapture(&s,130,1));s.loaded=1;
    CHECK(LXWakeBackground(&s) && !s.present); // outgoing user action
    CHECK(!claim(&s,131,1,1,1,0));
    CHECK(LXWakeCapture(&s,140,0));s.loaded=1;
    CHECK(LXWakeExpired(&s,152));
    CHECK(!claim(&s,152,1,1,1,0));
    CHECK(s.until==152); // wake notifications do not extend
    LXWakeConfigure(&s,0);
    CHECK(!s.present && !LXWakeCapture(&s,153,0));
    LXWakeConfigure(&s,1);
    CHECK(!s.present && !claim(&s,154,1,1,1,0)); // enabled without entry is no trigger
    CHECK(LXWakeCapture(&s,160,0)); epoch=s.epoch;s.loaded=1;
    CHECK(LXWakeCapture(&s,161,0) && s.epoch!=epoch && !s.loaded && !s.claimed);
    CHECK(!claim(&s,162,1,1,1,0)); // fresh navigation must load
    s.loaded=1;CHECK(claim(&s,162,1,1,1,0));
    // Cold start then disabled config must discard the provisional capture.
    s=(LXWakeState){0};CHECK(LXWakeCapture(&s,170,0));s.loaded=1;
    LXWakeConfigure(&s,0);
    CHECK(!s.present && !claim(&s,171,1,1,1,0));
}
static void matrix(void) {
    for(unsigned bits=0;bits<2048;bits++) {
        LXWakeState s={.epoch=4,.began=100,.until=112,
          .present=!!(bits&1),.claimed=!!(bits&2),.loaded=!!(bits&4),
          .configured=!!(bits&8),.enabled=!!(bits&16)};
        int active=!!(bits&32),visible=!!(bits&64),landing=!!(bits&128),loading=!!(bits&256);
        double now=(bits&512)?112:((bits&1024)?111.999:100.001);
        int expected=s.present&&s.configured&&s.enabled&&!s.claimed&&s.loaded&&active&&visible&&landing&&!loading&&now<112;
        CHECK(LXWakeCanClaim(&s,now,active,visible,landing,loading)==expected);
    }
}
static void sequences(LXWakeState s,unsigned depth,double now) {
    if(depth==0)return;
    for(unsigned op=0;op<9;op++) {
        LXWakeState t=s;double deadline=t.until;unsigned before=t.epoch;
        switch(op) {
        case 0: LXWakeCapture(&t,now,0);break;
        case 1: LXWakeCapture(&t,now,1);break;
        case 2: LXWakeConfigure(&t,0);break;
        case 3: LXWakeConfigure(&t,1);break;
        case 4: t.loaded=1;break;
        case 5: LXWakeResign(&t);break;
        case 6: LXWakeBackground(&t);break;
        case 7: LXWakeClear(&t);break;
        case 8: {
            int accepted=claim(&t,now,1,1,1,0);
            CHECK(!accepted || (s.configured&&s.enabled&&s.present&&s.loaded&&!s.claimed&&now<s.until));
            CHECK(!accepted || !claim(&t,now,1,1,1,0));
            break;
        }}
        CHECK(t.epoch>=before);
        if(op!=0&&op!=1&&t.present)CHECK(t.until==deadline);
        if(t.configured&&!t.enabled)CHECK(!t.present);
        sequences(t,depth-1,now+0.4);
    }
}
int main(void) {
    scenarios();matrix();sequences((LXWakeState){0},5,200);
    printf("checks=%u passed=%u failures=%u\n",checks,checks-failures,failures);
    return failures?1:0;
}
