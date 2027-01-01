#include "caudex.h"

_Static_assert(CAUDEX_MAX_PAYLOAD_BYTES == 4194304u, "portable payload limit");
_Static_assert(CAUDEX_MAX_EXECUTION_REQUEST_BYTES == 4195328u, "execution envelope limit");
_Static_assert(CAUDEX_MAX_RESULT_BYTES == 1048576u, "result limit");
_Static_assert(CAUDEX_STATUS_OUTPUT_LIMIT_REACHED == 6, "hard output limit");
_Static_assert(CAUDEX_STATUS_INSUFFICIENT_OUTPUT == 7, "retryable output size");
_Static_assert(CAUDEX_STATUS_INPUT_LIMIT_REACHED == 8, "hard input limit");

static caudex_status use_c_api(caudex_runtime **runtime) {
    uint32_t version = caudex_abi_version();
    if (version != CAUDEX_ABI_VERSION) {
        return CAUDEX_STATUS_UNSUPPORTED_VERSION;
    }
    return caudex_runtime_create(runtime);
}
