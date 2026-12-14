#ifndef HA_SAFE_DIAGNOSTICS_POLICY_H
#define HA_SAFE_DIAGNOSTICS_POLICY_H

#include <limits.h>
#include <stddef.h>

#define HA_DIAGNOSTICS_LIMIT_BYTES (64U * 1024U)
#define HA_DIAGNOSTICS_OTHER_CODE LONG_MIN

// The numeric input is untrusted until classified by event family. Never write
// unknown codes: they could be a request identifier or a value from a server.
static inline long HADiagnosticKeychainCode(long code) {
    switch (code) {
        case 0:                       // errSecSuccess
        case -4:                      // errSecUnimplemented
        case -50:                     // errSecParam
        case -25291:                  // errSecNotAvailable
        case -25293:                  // errSecAuthFailed
        case -25299:                  // errSecDuplicateItem
        case -25300:                  // errSecItemNotFound
        case -25308:                  // errSecInteractionNotAllowed
        case -26275:                  // errSecDecode
        case -34018:                  // errSecMissingEntitlement
            return code;
        default: return HA_DIAGNOSTICS_OTHER_CODE;
    }
}

static inline long HADiagnosticAuthCode(long code) {
    return code >= 0 && code <= 4 ? code : HA_DIAGNOSTICS_OTHER_CODE;
}

static inline long HADiagnosticURLCode(long code) {
    switch (code) {
        case -999:                    // Cancelled
        case -1001:                   // Timed out
        case -1002:                   // Unsupported URL
        case -1003:                   // Cannot find host
        case -1004:                   // Cannot connect to host
        case -1005:                   // Network connection lost
        case -1006:                   // DNS lookup failed
        case -1008:                   // Resource unavailable
        case -1009:                   // Not connected to internet
        case -1011:                   // Bad server response
        case -1020:                   // Data not allowed
        case -1200:                   // Secure connection failed
        case -1201:                   // Certificate has bad date
        case -1202:                   // Certificate untrusted
        case -1203:                   // Certificate has unknown root
        case -1204:                   // Certificate not yet valid
        case -1205:                   // Client certificate rejected
        case -1206:                   // Client certificate required
            return code;
        default: return HA_DIAGNOSTICS_OTHER_CODE;
    }
}

static inline long HADiagnosticHTTPCode(long code) {
    return code >= 100 && code < 600 ? code : HA_DIAGNOSTICS_OTHER_CODE;
}

static inline long HADiagnosticWebSocketCode(long code) {
    switch (code) {
        case 1000: case 1001: case 1002: case 1003:
        case 1005: case 1006: case 1007: case 1008: case 1009:
        case 1010: case 1011: case 1012: case 1013: case 1014: case 1015:
            return code;
        default: return HA_DIAGNOSTICS_OTHER_CODE;
    }
}

// Return the first complete line whose suffix can fit inside the budget.
static inline size_t HADiagnosticTrimPrefix(const char *data, size_t length, size_t budget) {
    if (length <= budget) return 0;
    size_t index = length - budget;
    while (index < length && data[index - 1] != '\n') index++;
    return index;
}

#endif
