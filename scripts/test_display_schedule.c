#include "../HADashboard/Controllers/HADisplaySchedule.h"
#include <assert.h>

int main(void) {
    // Monday 06:00–08:00 and 18:00–23:00; the gap stays dim.
    assert(!HADisplayRangeContains(1, 360, 480, 1, 359));
    assert(HADisplayRangeContains(1, 360, 480, 1, 360));
    assert(HADisplayRangeContains(1, 360, 480, 1, 479));
    assert(!HADisplayRangeContains(1, 360, 480, 1, 480));
    assert(!HADisplayRangeContains(1, 1080, 1380, 1, 1079));
    assert(HADisplayRangeContains(1, 1080, 1380, 1, 1080));
    assert(!HADisplayRangeContains(1, 1080, 1380, 0, 1080));
    // Crossing midnight, including the end of the schedule week.
    assert(HADisplayRangeContains(6, 1320, 60, 6, 1439));
    assert(HADisplayRangeContains(6, 1320, 60, 0, 0));
    assert(HADisplayRangeContains(6, 1320, 60, 0, 59));
    assert(!HADisplayRangeContains(6, 1320, 60, 0, 60));
    assert(HADisplayRangeContains(1, 0, 1440, 1, 1439));
    assert(!HADisplayRangeContains(1, 0, 1440, 2, 0));
    // Reject empty and corrupt values without accidentally enabling the display.
    assert(!HADisplayRangeContains(1, 0, 0, 1, 0));
    assert(!HADisplayRangeContains(1, -1, 1440, 1, 0));
    assert(!HADisplayRangeContains(9, 0, 1440, 1, 0));
    return 0;
}
