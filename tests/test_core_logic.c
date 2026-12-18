#include "BSBCoreC.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static void test_bvid_aid_conversion(void) {
    char bvid[13] = {0};

    /* Well-known official Bilibili test vectors */
    assert(bsb_aid_to_bvid(170001ULL, bvid));
    assert(strcmp(bvid, "BV17x411w7KC") == 0);
    assert(bsb_bvid_to_aid("BV17x411w7KC") == 170001ULL);

    assert(bsb_aid_to_bvid(455017605ULL, bvid));
    assert(strcmp(bvid, "BV1Q541167Qg") == 0);
    assert(bsb_bvid_to_aid("BV1Q541167Qg") == 455017605ULL);

    /* BSB official demo video BV1bY4y1v7Mb roundtrip */
    assert(bsb_is_valid_bvid("BV1bY4y1v7Mb"));
    uint64_t demo_aid = bsb_bvid_to_aid("BV1bY4y1v7Mb");
    assert(demo_aid > 0);
    assert(bsb_aid_to_bvid(demo_aid, bvid));
    assert(strcmp(bvid, "BV1bY4y1v7Mb") == 0);

    /* Large modern 2024+ AV IDs (> 2^32) */
    uint64_t large_aid = 111298867365120ULL;
    assert(bsb_aid_to_bvid(large_aid, bvid));
    assert(bsb_is_valid_bvid(bvid));
    assert(bsb_bvid_to_aid(bvid) == large_aid);

    /* Invalid inputs */
    assert(!bsb_is_valid_bvid(NULL));
    assert(!bsb_is_valid_bvid("BV1short"));
    assert(!bsb_is_valid_bvid("AV170001"));
    assert(!bsb_is_valid_bvid("BV1000000000")); /* '0' is not in base58 alphabet */
    assert(!bsb_aid_to_bvid(0, bvid));
    assert(bsb_bvid_to_aid("invalid") == 0);

    printf("[PASS] test_bvid_aid_conversion\n");
}

static void test_skip_single_segment(void) {
    BSBSegmentWindow wins[1] = {
        { .start_time = 30.0, .end_time = 60.0, .action_policy = 4, .is_poi = false, .is_mute = false, .already_skipped = false, .user_undid = false }
    };

    /* Before segment -> no skip */
    BSBSkipDecision d1 = bsb_evaluate_skip(wins, 1, 20.0, 19.75, 300.0, 1.0, false);
    assert(!d1.should_skip);

    /* Entering segment start -> skip to 60.0 */
    BSBSkipDecision d2 = bsb_evaluate_skip(wins, 1, 30.2, 29.95, 300.0, 1.0, false);
    assert(d2.should_skip);
    assert(fabs(d2.target_time - 60.0) < 1e-6);
    assert(d2.matched_index == 0);

    /* Middle of segment when skip_on_seek_into_middle = false -> do not skip */
    BSBSkipDecision d3 = bsb_evaluate_skip(wins, 1, 45.0, 44.75, 300.0, 1.0, false);
    assert(!d3.should_skip);

    /* Middle of segment when skip_on_seek_into_middle = true -> skip */
    BSBSkipDecision d4 = bsb_evaluate_skip(wins, 1, 45.0, 44.75, 300.0, 1.0, true);
    assert(d4.should_skip);
    assert(fabs(d4.target_time - 60.0) < 1e-6);

    /* Undone segment -> never re-skip */
    wins[0].user_undid = true;
    BSBSkipDecision d5 = bsb_evaluate_skip(wins, 1, 30.2, 29.95, 300.0, 1.0, true);
    assert(!d5.should_skip);

    printf("[PASS] test_skip_single_segment\n");
}

static void test_skip_merge_and_end_clamp(void) {
    BSBSegmentWindow wins[3] = {
        { .start_time = 10.0, .end_time = 25.0, .action_policy = 4, .is_poi = false, .is_mute = false, .already_skipped = false, .user_undid = false },
        { .start_time = 25.3, .end_time = 40.0, .action_policy = 3, .is_poi = false, .is_mute = false, .already_skipped = false, .user_undid = false },
        { .start_time = 90.0, .end_time = 100.0, .action_policy = 4, .is_poi = false, .is_mute = false, .already_skipped = false, .user_undid = false }
    };

    /* Adjacent segments [10,25] + [25.3,40] should merge into one seek to 40.0 */
    BSBSkipDecision d1 = bsb_evaluate_skip(wins, 3, 10.1, 9.8, 100.0, 1.0, false);
    assert(d1.should_skip);
    assert(fabs(d1.target_time - 40.0) < 1e-6);

    /* Outro segment ending at video_duration (100.0) should clamp to 99.5 */
    BSBSkipDecision d2 = bsb_evaluate_skip(wins, 3, 90.1, 89.8, 100.0, 1.0, false);
    assert(d2.should_skip);
    assert(fabs(d2.target_time - 99.5) < 1e-6);

    /* SkipOnce already skipped should not merge/skip again */
    wins[1].already_skipped = true;
    BSBSkipDecision d3 = bsb_evaluate_skip(wins, 3, 10.1, 9.8, 100.0, 1.0, false);
    assert(d3.should_skip);
    assert(fabs(d3.target_time - 25.0) < 1e-6);

    printf("[PASS] test_skip_merge_and_end_clamp\n");
}

static void test_min_duration_and_poi(void) {
    BSBSegmentWindow wins[2] = {
        { .start_time = 5.0, .end_time = 5.8, .action_policy = 4, .is_poi = false, .is_mute = false, .already_skipped = false, .user_undid = false },
        { .start_time = 50.0, .end_time = 50.0, .action_policy = 4, .is_poi = true, .is_mute = false, .already_skipped = false, .user_undid = false }
    };

    /* 0.8s segment filtered out by min_duration = 1.0s */
    BSBSkipDecision d1 = bsb_evaluate_skip(wins, 2, 5.1, 4.9, 200.0, 1.0, false);
    assert(!d1.should_skip);

    /* POI highlight never auto-skips via skip engine */
    BSBSkipDecision d2 = bsb_evaluate_skip(wins, 2, 50.0, 49.7, 200.0, 0.0, true);
    assert(!d2.should_skip);

    printf("[PASS] test_min_duration_and_poi\n");
}

int main(void) {
    test_bvid_aid_conversion();
    test_skip_single_segment();
    test_skip_merge_and_end_clamp();
    test_min_duration_and_poi();
    printf("All BiliSponsorBlock core tests passed!\n");
    return 0;
}
