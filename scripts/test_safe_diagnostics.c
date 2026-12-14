#include "../HADashboard/Logging/HASafeDiagnosticsPolicy.h"
#include <assert.h>
#include <string.h>

int main(void) {
    assert(HA_DIAGNOSTICS_LIMIT_BYTES == 64U * 1024U);
    assert(HADiagnosticKeychainCode(-34018) == -34018);
    assert(HADiagnosticKeychainCode(-25300) == -25300);
    assert(HADiagnosticKeychainCode(321654987) == HA_DIAGNOSTICS_OTHER_CODE);
    assert(HADiagnosticKeychainCode(0) == 0);
    assert(HADiagnosticAuthCode(3) == 3);
    assert(HADiagnosticAuthCode(5) == HA_DIAGNOSTICS_OTHER_CODE);
    assert(HADiagnosticURLCode(-1009) == -1009);
    assert(HADiagnosticURLCode(-1012) == HA_DIAGNOSTICS_OTHER_CODE);
    assert(HADiagnosticHTTPCode(401) == 401);
    assert(HADiagnosticHTTPCode(429) == 429);
    assert(HADiagnosticHTTPCode(600) == HA_DIAGNOSTICS_OTHER_CODE);
    assert(HADiagnosticWebSocketCode(1006) == 1006);
    assert(HADiagnosticWebSocketCode(4399) == HA_DIAGNOSTICS_OTHER_CODE);

    const char *entries = "one\ntwo\nthree\n";
    size_t size = strlen(entries);
    assert(HADiagnosticTrimPrefix(NULL, 0, 3) == 0);
    assert(HADiagnosticTrimPrefix(entries, size, size) == 0);
    assert(HADiagnosticTrimPrefix(entries, size, size - 1) == 4);
    assert(HADiagnosticTrimPrefix(entries, size, 6) == 8);
    assert(HADiagnosticTrimPrefix(entries, size, 5) == size);
    assert(HADiagnosticTrimPrefix(entries, size, 0) == size);
    return 0;
}
