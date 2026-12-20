// Pure C lifecycle reducer, also exercised unchanged by qa/wake-state.c.
#pragma once
typedef struct {
    unsigned epoch;
    double began, until;
    int present, claimed, loaded, configured, enabled, fromActive;
} LXWakeState;
static inline void LXWakeClear(LXWakeState *s) {
    ++s->epoch;
    s->present=s->claimed=s->loaded=0;
    s->began=s->until=0;
}
static inline void LXWakeConfigure(LXWakeState *s, int enabled) {
    s->configured=1;s->enabled=!!enabled;
    if (!enabled) LXWakeClear(s);
}
static inline int LXWakeCapture(LXWakeState *s,double now,int active) {
    if (s->configured && !s->enabled) return 0;
    LXWakeClear(s);
    s->present=1;s->began=now;s->until=now+12.0;s->fromActive=!!active;
    return 1;
}
static inline int LXWakeExpired(const LXWakeState *s,double now) {
    return s->present && now>=s->until;
}
static inline int LXWakeResign(LXWakeState *s) {
    // Incoming URL transitions can briefly resign/become active before showing UI.
    // A pending capture survives. A dispatched JS operation must be cancelled.
    if (!s->present || !s->claimed) return 0;
    LXWakeClear(s);return 1;
}
static inline int LXWakeBackground(LXWakeState *s) {
    // Do not revive an old foreground run when the user deliberately leaves.
    // A new URL received while inactive/background may wait for its activation.
    if (!s->present || (!s->claimed && !s->fromActive)) return 0;
    LXWakeClear(s);return 1;
}
static inline int LXWakeCanClaim(const LXWakeState *s,double now,
                                int active,int visible,int landing,int loading) {
    return s->present && s->configured && s->enabled && !s->claimed &&
        now<s->until && s->loaded && active && visible && landing && !loading;
}
