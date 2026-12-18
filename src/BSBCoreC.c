#include "BSBCoreC.h"

#include <math.h>
#include <string.h>

static const uint64_t BSB_XOR_CODE  = 23442827791579ULL;
static const uint64_t BSB_MASK_CODE = 2251799813685247ULL; /* (1ULL << 51) - 1 */
static const uint64_t BSB_MAX_AID   = 2251799813685248ULL; /* 1ULL << 51 */
static const uint64_t BSB_BASE      = 58ULL;
static const char BSB_ALPHABET[59]  = "FcwAPNKTMug3GV5Lj7EJnHpWsx4tb8haYeviqBz6rkCy12mUSDQX9RdoZf";

static int bsb_alphabet_index(char c) {
    for (int i = 0; i < 58; i++) {
        if (BSB_ALPHABET[i] == c) {
            return i;
        }
    }
    return -1;
}

bool bsb_is_valid_bvid(const char *bvid) {
    if (!bvid) return false;
    if (strlen(bvid) != 12) return false;
    if (bvid[0] != 'B' || bvid[1] != 'V' || bvid[2] != '1') return false;
    for (int i = 3; i < 12; i++) {
        if (bsb_alphabet_index(bvid[i]) < 0) {
            return false;
        }
    }
    return true;
}

bool bsb_aid_to_bvid(uint64_t aid, char out_bvid[13]) {
    if (!out_bvid || aid == 0 || aid >= BSB_MAX_AID) {
        return false;
    }

    char buf[13] = {'B', 'V', '1', '0', '0', '0', '0', '0', '0', '0', '0', '0', '\0'};
    uint64_t tmp = (BSB_MAX_AID | aid) ^ BSB_XOR_CODE;
    int idx = 11;
    while (tmp > 0 && idx >= 3) {
        buf[idx] = BSB_ALPHABET[tmp % BSB_BASE];
        tmp /= BSB_BASE;
        idx--;
    }

    /* Position swaps: 3 <-> 9 and 4 <-> 7 */
    char t = buf[3];
    buf[3] = buf[9];
    buf[9] = t;

    t = buf[4];
    buf[4] = buf[7];
    buf[7] = t;

    memcpy(out_bvid, buf, 13);
    return true;
}

uint64_t bsb_bvid_to_aid(const char *bvid) {
    if (!bsb_is_valid_bvid(bvid)) {
        return 0;
    }

    char buf[13];
    memcpy(buf, bvid, 13);

    /* Reverse swaps: 3 <-> 9 and 4 <-> 7 */
    char t = buf[3];
    buf[3] = buf[9];
    buf[9] = t;

    t = buf[4];
    buf[4] = buf[7];
    buf[7] = t;

    uint64_t tmp = 0;
    for (int i = 3; i < 12; i++) {
        int val = bsb_alphabet_index(buf[i]);
        if (val < 0) return 0;
        tmp = tmp * BSB_BASE + (uint64_t)val;
    }

    return (tmp & BSB_MASK_CODE) ^ BSB_XOR_CODE;
}

static bool bsb_policy_is_auto(int policy, bool already_skipped) {
    /* 4 = auto_skip, 3 = skip_once */
    if (policy == 4) return true;
    if (policy == 3 && !already_skipped) return true;
    return false;
}

BSBSkipDecision bsb_evaluate_skip(
    const BSBSegmentWindow *windows,
    size_t count,
    double current_time,
    double prev_time,
    double video_duration,
    double min_duration,
    bool skip_on_seek_into_middle
) {
    BSBSkipDecision decision;
    decision.should_skip = false;
    decision.target_time = current_time;
    decision.skipped_duration = 0.0;
    decision.matched_index = -1;

    if (!windows || count == 0 || isnan(current_time) || current_time < 0.0) {
        return decision;
    }

    const double kEntryEpsilon = 0.25;
    const double kEndMargin    = 0.35;
    const double kMergeGap     = 0.50;

    int matched = -1;
    double best_end = current_time;

    for (size_t i = 0; i < count; i++) {
        const BSBSegmentWindow *w = &windows[i];
        if (w->is_poi || w->is_mute) continue;
        if (w->user_undid) continue;
        if (!bsb_policy_is_auto(w->action_policy, w->already_skipped)) continue;

        double seg_len = w->end_time - w->start_time;
        if (seg_len < min_duration || seg_len <= 0.1) continue;

        /* Check if current_time is inside [start - eps, end - margin] */
        if (current_time >= (w->start_time - kEntryEpsilon) &&
            current_time < (w->end_time - kEndMargin)) {

            if (!skip_on_seek_into_middle) {
                /* Only trigger if we entered near the start or crossed the start boundary */
                bool near_start = (current_time <= w->start_time + 1.5);
                bool crossed_start = (prev_time >= 0.0 && prev_time < w->start_time && current_time >= w->start_time);
                if (!near_start && !crossed_start) {
                    continue;
                }
            }

            if (matched < 0 || w->end_time > best_end) {
                matched = (int)i;
                best_end = w->end_time;
            }
        }
    }

    if (matched < 0) {
        return decision;
    }

    /* Merge chained/overlapping auto-skip segments into a single jump */
    bool extended = true;
    while (extended) {
        extended = false;
        for (size_t i = 0; i < count; i++) {
            const BSBSegmentWindow *w = &windows[i];
            if (w->is_poi || w->is_mute || w->user_undid) continue;
            if (!bsb_policy_is_auto(w->action_policy, w->already_skipped)) continue;
            if ((w->end_time - w->start_time) < min_duration) continue;

            if (w->start_time <= best_end + kMergeGap && w->end_time > best_end + 0.1) {
                best_end = w->end_time;
                extended = true;
            }
        }
    }

    /* Clamp target time slightly before end of video to avoid breaking auto-next */
    double target = best_end;
    if (video_duration > 2.0 && target >= video_duration - 0.5) {
        target = video_duration - 0.5;
    }

    if (target <= current_time + 0.2) {
        return decision;
    }

    decision.should_skip = true;
    decision.target_time = target;
    decision.skipped_duration = target - current_time;
    decision.matched_index = matched;
    return decision;
}
