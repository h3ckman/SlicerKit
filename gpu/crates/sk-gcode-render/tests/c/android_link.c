// SPDX-License-Identifier: MPL-2.0
// Links against the Android library (CI, not run): the header's Android entry point and
// the rest of the API resolve in libsk_gcode_render.so.
#include <stdio.h>

#include "sk_gcode_render.h"

int main(void) {
    SKGRContext *context = NULL;
    if (skgr_context_create(&context) != SKGR_OK) {
        printf("%s\n", skgr_last_error());
        return 1;
    }
    SKGRTarget *target = NULL;
    int32_t status = skgr_target_create_android_window(context, NULL, 1, 1, &target);
    skgr_context_destroy(context);
    return status == SKGR_ERR_INVALID_ARGUMENT ? 0 : 1;
}
