#ifndef DL_REWARD_SCHEDULE_H
#define DL_REWARD_SCHEDULE_H

// One schedule per distinct rewarded unit. No SDK, clock, or network access.
// The calling bridge owns the actual ad and runs this on the main thread.
#include <stdbool.h>

typedef enum {
    DLRewardEmpty, DLRewardLoading, DLRewardWaiting, DLRewardReady
} DLRewardPhase;

typedef struct {
    DLRewardPhase phase;
    unsigned failures;
    unsigned ticket;
    double since;
    double deadline;
} DLRewardSchedule;

static inline void DLRewardFailed(DLRewardSchedule *s, double now) {
    // Back off after no fill or a transport failure. Neither visiting another
    // tab nor repeatedly pressing Refresh is allowed to bypass the deadline.
    static const unsigned waits[] = {10, 20, 40, 80, 120};
    s->phase = DLRewardWaiting;
    s->since = now;
    s->deadline = now + waits[s->failures];
    if (s->failures < 4) s->failures++;
}

static inline bool DLRewardFresh(const DLRewardSchedule *s, double now) {
    return s->phase == DLRewardReady && now >= s->since && now < s->deadline;
}

static inline bool DLRewardBegin(DLRewardSchedule *s, double now) {
    if (s->phase != DLRewardEmpty && now >= s->since && now < s->deadline) return false;
    if (s->phase == DLRewardLoading) {
        // The original callback may still arrive. Wait before replacing it.
        DLRewardFailed(s, now);
        return false;
    }
    s->phase = DLRewardLoading;
    s->since = now;
    s->deadline = now + 60;
    s->ticket++;
    return true;
}

static inline bool DLRewardFinish(DLRewardSchedule *s, unsigned ticket, double now, bool success) {
    if (s->phase != DLRewardLoading || s->ticket != ticket) return false;
    if (!success || now >= s->deadline || now < s->since) {
        DLRewardFailed(s, now);
    } else {
        s->phase = DLRewardReady;
        s->failures = 0;
        s->since = now;
        s->deadline = now + 55 * 60;
    }
    return true;
}

static inline bool DLRewardTake(DLRewardSchedule *s, double now) {
    if (!DLRewardFresh(s, now)) return false;
    s->phase = DLRewardEmpty;
    s->deadline = 0;
    return true;
}
#endif
