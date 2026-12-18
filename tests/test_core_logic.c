#include "BSBCoreC.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static void test_bvid_aid_conversion(void) {
    char bvid[13] = {0};

    assert(bsb_aid_to_bvid(170001ULL, bvid));
    assert(strcmp(bvid, "BV17x411w7KC") == 0);
    assert(bsb_bvid_to_aid("BV17x411w7KC") == 170001ULL);

    assert(bsb_aid_to_bvid(455017605ULL, bvid));
    assert(strcmp(bvid, "BV1Q541167Qg") == 0);
    assert(bsb_bvid_to_aid("BV1Q541167Qg") == 455017605ULL);

    assert(bsb_is_valid_bvid("BV1bY4y1v7Mb"));
    uint64_t demo_aid = bsb_bvid_to_aid("BV1bY4y1v7Mb");
    assert(demo_aid > 0);
    assert(bsb_aid_to_bvid(demo_aid, bvid));
    assert(strcmp(bvid, "BV1bY4y1v7Mb") == 0);

    uint64_t large_aid = 111298867365120ULL;
    assert(bsb_aid_to_bvid(large_aid, bvid));
    assert(bsb_is_valid_bvid(bvid));
    assert(bsb_bvid_to_aid(bvid) == large_aid);

    assert(!bsb_is_valid_bvid(NULL));
    assert(!bsb_is_valid_bvid("BV1short"));
    assert(!bsb_is_valid_bvid("AV170001"));
    assert(!bsb_is_valid_bvid("BV1000000000"));
    assert(!bsb_aid_to_bvid(0, bvid));
    assert(bsb_bvid_to_aid("invalid") == 0);

    printf("[PASS] test_bvid_aid_conversion\n");
}

static void test_skip_engine(void) {
    BSBSegmentWindow wins[3] = {
        { .start_time = 10.0, .end_time = 25.0, .action_policy = 4, .is_poi = false, .is_mute = false, .already_skipped = false, .user_undid = false },
        { .start_time = 25.3, .end_time = 40.0, .action_policy = 3, .is_poi = false, .is_mute = false, .already_skipped = false, .user_undid = false },
        { .start_time = 90.0, .end_time = 100.0, .action_policy = 4, .is_poi = false, .is_mute = false, .already_skipped = false, .user_undid = false }
    };

    BSBSkipDecision d1 = bsb_evaluate_skip(wins, 3, 10.1, 9.8, 100.0, 1.0, false);
    assert(d1.should_skip && fabs(d1.target_time - 40.0) < 1e-6);

    BSBSkipDecision d2 = bsb_evaluate_skip(wins, 3, 90.1, 89.8, 100.0, 1.0, false);
    assert(d2.should_skip && fabs(d2.target_time - 99.5) < 1e-6);

    wins[0].user_undid = true;
    BSBSkipDecision d3 = bsb_evaluate_skip(wins, 3, 10.1, 9.8, 100.0, 1.0, true);
    assert(!d3.should_skip);

    printf("[PASS] test_skip_engine\n");
}

static void test_danmaku_normalization_and_merge(void) {
    char out1[256] = {0}, out2[256] = {0}, out3[256] = {0};

    /* Chinese laugh / punctuation / full-width collapse */
    bpp_normalize_danmaku_utf8("哈哈哈哈哈哈！！！", out1, sizeof(out1));
    bpp_normalize_danmaku_utf8("哈哈哈哈", out2, sizeof(out2));
    assert(strcmp(out1, "哈哈") == 0);
    assert(strcmp(out1, out2) == 0);

    /* 2333333 & WWWWWW collapse */
    bpp_normalize_danmaku_utf8("23333333", out1, sizeof(out1));
    bpp_normalize_danmaku_utf8("2333", out2, sizeof(out2));
    assert(strcmp(out1, "233") == 0);
    assert(strcmp(out1, out2) == 0);

    bpp_normalize_danmaku_utf8("前方高能！！!", out3, sizeof(out3));
    assert(strcmp(out3, "前方高能") == 0);

    /* Batch time-window merging */
    BPPDanmakuInput batch[6] = {
        { .time_sec = 10.0, .text = "前方高能！" },
        { .time_sec = 12.0, .text = "前方高能!!!" },
        { .time_sec = 14.5, .text = "哈哈哈哈哈哈" },
        { .time_sec = 16.0, .text = "哈哈哈~" },
        { .time_sec = 20.0, .text = "前方高能" },
        { .time_sec = 40.0, .text = "前方高能" } /* outside 15s window from t=10 -> new group */
    };
    BPPDanmakuMergeResult res[6];
    size_t suppressed = bpp_merge_danmaku_batch(batch, 6, 15.0, res);

    assert(suppressed == 3);
    assert(res[0].keep && res[0].merged_count == 3);
    assert(!res[1].keep && res[1].group_leader == 0);
    assert(res[2].keep && res[2].merged_count == 2);
    assert(!res[3].keep && res[3].group_leader == 2);
    assert(!res[4].keep && res[4].group_leader == 0);
    assert(res[5].keep && res[5].merged_count == 1);

    printf("[PASS] test_danmaku_normalization_and_merge\n");
}

static void test_bilibili_url_cleaner(void) {
    char cleaned[1024] = {0};

    /* Strips tracking params while keeping meaningful params like p=2 and t=95 */
    const char *dirty = "https://m.bilibili.com/video/BV1bY4y1v7Mb?p=2&vd_source=abc123&spm_id_from=333.1007&t=95&share_source=copy_web&bbid=XYZ";
    assert(bpp_clean_bilibili_url(dirty, cleaned, sizeof(cleaned)));
    assert(strcmp(cleaned, "https://www.bilibili.com/video/BV1bY4y1v7Mb?p=2&t=95") == 0);

    /* Removes all query params cleanly when only trackers exist */
    const char *only_trackers = "https://www.bilibili.com/video/BV1bY4y1v7Mb?vd_source=999&ts=1700000000";
    assert(bpp_clean_bilibili_url(only_trackers, cleaned, sizeof(cleaned)));
    assert(strcmp(cleaned, "https://www.bilibili.com/video/BV1bY4y1v7Mb") == 0);

    /* Non-bilibili URLs untouched */
    assert(!bpp_clean_bilibili_url("https://example.com/test?vd_source=1", cleaned, sizeof(cleaned)));

    /* Already clean URL untouched */
    assert(!bpp_clean_bilibili_url("https://www.bilibili.com/video/BV1bY4y1v7Mb?p=1", cleaned, sizeof(cleaned)));

    printf("[PASS] test_bilibili_url_cleaner\n");
}

static void test_two_column_grid_balancer(void) {
    /* [small, small, small, BIG, small, small, small, small, small] */
    bool is_full[9] = { false, false, false, true, false, false, false, false, false };
    bool keep[9]    = { 0 };

    size_t trimmed = bpp_balance_two_column_grid(is_full, 9, keep);
    /* First run had 3 small -> trim index 2; second run had 5 small -> trim index 8 */
    assert(trimmed == 2);
    assert(keep[0] && keep[1] && !keep[2]);
    assert(keep[3]);
    assert(keep[4] && keep[5] && keep[6] && keep[7] && !keep[8]);

    /* Already even run -> 0 trimmed */
    bool even_full[4] = { false, false, false, false };
    bool even_keep[4] = { 0 };
    assert(bpp_balance_two_column_grid(even_full, 4, even_keep) == 0);
    assert(even_keep[0] && even_keep[1] && even_keep[2] && even_keep[3]);

    printf("[PASS] test_two_column_grid_balancer\n");
}

static void test_mine_page_classifier(void) {
    /* Core protected items must NEVER be hidden regardless of section */
    assert(bpp_classify_mine_item("设置", "bilibili://user_center/setting", "更多服务") == BPP_MINE_ITEM_KEEP);
    assert(bpp_classify_mine_item("离线缓存", "bilibili://user_center/download", "") == BPP_MINE_ITEM_KEEP);
    assert(bpp_classify_mine_item("历史记录", "bilibili://user_center/history", "") == BPP_MINE_ITEM_KEEP);
    assert(bpp_classify_mine_item("我的收藏", "bilibili://user_center/favorite", "") == BPP_MINE_ITEM_KEEP);
    assert(bpp_classify_mine_item("稍后再看", "bilibili://user_center/watch_later", "") == BPP_MINE_ITEM_KEEP);

    /* Creator center section and items */
    assert(bpp_is_mine_creator_section("创作中心"));
    assert(bpp_classify_mine_item("稿件管理", "", "创作中心") == BPP_MINE_ITEM_CREATOR);
    assert(bpp_classify_mine_item("开播福利", "", "创作中心") == BPP_MINE_ITEM_CREATOR);

    /* Annual report / activity banners */
    assert(bpp_classify_mine_item("【年度报告】你的 2026 年报上线啦>>", "", "") == BPP_MINE_ITEM_ACTIVITY);

    /* Recommend / My Services clutter */
    assert(bpp_classify_mine_item("在用小程序", "", "我的服务") == BPP_MINE_ITEM_RECOMMEND);
    assert(bpp_classify_mine_item("我的课程", "", "我的服务") == BPP_MINE_ITEM_RECOMMEND);
    assert(bpp_classify_mine_item("看视频免流量", "", "我的服务") == BPP_MINE_ITEM_RECOMMEND);
    assert(bpp_classify_mine_item("个性装扮", "", "我的服务") == BPP_MINE_ITEM_RECOMMEND);
    assert(bpp_classify_mine_item("游戏中心", "", "我的服务") == BPP_MINE_ITEM_RECOMMEND);
    assert(bpp_classify_mine_item("未来新推广入口", "", "我的服务") == BPP_MINE_ITEM_RECOMMEND);

    /* Secondary items in More Services */
    assert(bpp_classify_mine_item("联系客服", "", "更多服务") == BPP_MINE_ITEM_MORE_EXTRA);
    assert(bpp_classify_mine_item("青少年模式", "", "更多服务") == BPP_MINE_ITEM_MORE_EXTRA);

    printf("[PASS] test_mine_page_classifier\n");
}

int main(void) {
    test_bvid_aid_conversion();
    test_skip_engine();
    test_danmaku_normalization_and_merge();
    test_bilibili_url_cleaner();
    test_two_column_grid_balancer();
    test_mine_page_classifier();
    printf("All BiliPurePlus core tests passed!\n");
    return 0;
}
