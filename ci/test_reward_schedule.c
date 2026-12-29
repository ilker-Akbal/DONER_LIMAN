// Standalone test of the exact timing functions compiled into DLBridge.
#include "ios/DLRewardSchedule.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    DLRewardSchedule s = {0};
    const unsigned delays[] = {10, 20, 40, 80, 120, 120};
    double now = 100;
    for (unsigned i = 0; i < sizeof(delays)/sizeof(*delays); i++) {
        assert(DLRewardBegin(&s, now));
        unsigned ticket = s.ticket;
        assert(!DLRewardBegin(&s, now + 1));
        assert(DLRewardFinish(&s, ticket, now + 2, false));
        now += 2 + delays[i];
        assert(s.phase == DLRewardWaiting && s.deadline == now);
        assert(!DLRewardBegin(&s, now - 1));
        assert(!DLRewardFinish(&s, ticket, now, true));
        assert(!DLRewardTake(&s, now));
    }
    assert(DLRewardBegin(&s, now));
    assert(DLRewardFinish(&s, s.ticket, now, true));
    assert(s.phase == DLRewardReady && !s.failures);
    assert(DLRewardTake(&s, now));
    assert(!DLRewardTake(&s, now));
    assert(DLRewardBegin(&s, now));
    unsigned timedOut = s.ticket;
    assert(!DLRewardBegin(&s, now + 60));
    assert(s.phase == DLRewardWaiting && s.deadline == now + 70);
    assert(DLRewardBegin(&s, now + 70));
    assert(!DLRewardFinish(&s, timedOut, now + 71, true));
    assert(DLRewardFinish(&s, s.ticket, now + 72, true));
    now += 72;
    assert(DLRewardFresh(&s, now + 3299));
    assert(!DLRewardTake(&s, now + 3300));
    assert(DLRewardBegin(&s, now + 3300));
    assert(DLRewardFinish(&s, s.ticket, now + 3361, true));
    assert(s.phase == DLRewardWaiting);
    assert(DLRewardBegin(&s, now + 3371));
    assert(DLRewardFinish(&s, s.ticket, now + 3372, true));
    assert(!DLRewardFresh(&s, now));
    assert(DLRewardBegin(&s, now));
    puts("PASS backoff, single use, timeout, late callbacks, expiry and clock reversal");
    return 0;
}
