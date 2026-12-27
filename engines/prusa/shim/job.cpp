// SPDX-License-Identifier: AGPL-3.0-only
/*
 * job.cpp: one slice, from its plate to the G-code file.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#include "shim.hpp"

namespace sk_prusa {

void with_threads(int, const std::function<void()> &) {
    throw Failure(SK_ERR_UNSUPPORTED, "a job's threads: not in this engine yet");
}

sk_status job_create(sk_engine *, const char *, sk_job **out_job) {
    if (out_job != nullptr) *out_job = nullptr;
    return fail(SK_ERR_UNSUPPORTED, "job_create: not in this engine yet");
}

sk_status job_add_mesh(sk_job *, const char *, const float *, size_t, const uint32_t *, size_t) {
    return fail(SK_ERR_UNSUPPORTED, "job_add_mesh: not in this engine yet");
}

sk_status job_estimate(sk_job *, const char **) {
    return fail(SK_ERR_UNSUPPORTED, "job_estimate: not in this engine yet");
}

sk_status job_run(sk_job *, sk_progress_fn, sk_log_fn, void *) {
    return fail(SK_ERR_UNSUPPORTED, "job_run: not in this engine yet");
}

void job_cancel(sk_job *) {}

sk_status job_result_json(sk_job *, const char **) {
    return fail(SK_ERR_UNSUPPORTED, "job_result_json: not in this engine yet");
}

void job_destroy(sk_job *) {}

} // namespace sk_prusa
