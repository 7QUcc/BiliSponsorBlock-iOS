#ifndef BSB_CORE_C_H
#define BSB_CORE_C_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Official Bilibili 2024+ AV (aid) -> BV (bvid) conversion.
 * Writes a null-terminated 12-char BV1XXXXXXXXX string into out_bvid (size >= 13).
 * Returns true on success, false if aid == 0 or aid >= (1ULL << 51).
 */
bool bsb_aid_to_bvid(uint64_t aid, char out_bvid[13]);

/**
 * Official Bilibili 2024+ BV (bvid) -> AV (aid) conversion.
 * Returns aid (> 0) on success, or 0 if bvid is invalid.
 */
uint64_t bsb_bvid_to_aid(const char *bvid);

/**
 * Validates whether a string is a properly formatted 12-char BV1XXXXXXXXX ID.
 */
bool bsb_is_valid_bvid(const char *bvid);

/**
 * Pure C representation of a SponsorBlock skip window for deterministic overlap
 * merging and skip-target computation.
 */
typedef struct {
    double start_time;
    double end_time;
    int action_policy; /* 0=disabled, 1=show_only, 2=manual_skip, 3=skip_once, 4=auto_skip */
    bool is_poi;       /* true if actionType == "poi" (point of interest highlight) */
    bool is_mute;      /* true if actionType == "mute" */
    bool already_skipped;
    bool user_undid;
} BSBSegmentWindow;

typedef struct {
    bool should_skip;
    double target_time;
    double skipped_duration;
    int matched_index;
} BSBSkipDecision;

/**
 * Evaluates current playback position against a list of segment windows.
 * Handles:
 *  - Minimum segment duration filter
 *  - Auto-skip & skip-once policies
 *  - Merging overlapping/adjacent auto-skip segments into a single seek
 *  - Clamping near video end (to preserve Bilibili auto-next / ended events)
 *  - Avoiding re-skipping segments that were undone or already skipped (when skip_once)
 *  - Optional "skip when seeking into middle of segment" behavior
 */
BSBSkipDecision bsb_evaluate_skip(
    const BSBSegmentWindow *windows,
    size_t count,
    double current_time,
    double prev_time,
    double video_duration,
    double min_duration,
    bool skip_on_seek_into_middle
);

#ifdef __cplusplus
}
#endif

#endif /* BSB_CORE_C_H */
