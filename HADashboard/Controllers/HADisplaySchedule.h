#ifndef HADisplaySchedule_h
#define HADisplaySchedule_h

#include <stdbool.h>

// Gregorian weekday indices: 0 = Sunday, 6 = Saturday. Start inclusive, end exclusive.
static inline bool HADisplayRangeContains(int startDay, int start, int end, int today, int minute) {
    if (startDay < 0 || startDay > 6 || today < 0 || today > 6 ||
        start < 0 || start >= 1440 || end < 0 || end > 1440 ||
        minute < 0 || minute >= 1440 || start == end) return false;
    if (start < end) return today == startDay && minute >= start && minute < end;
    return (today == startDay && minute >= start) ||
           (today == (startDay + 1) % 7 && minute < end);
}

#endif
