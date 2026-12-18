#ifndef BSB_CORE_C_H
#define BSB_CORE_C_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Bilibili AV (aid) <-> BV (bvid) Official 2024+ Algorithm
 * ========================================================================= */

bool bsb_aid_to_bvid(uint64_t aid, char out_bvid[13]);
uint64_t bsb_bvid_to_aid(const char *bvid);
bool bsb_is_valid_bvid(const char *bvid);

/* =========================================================================
 * 2. SponsorBlock Skip Decision Engine
 * ========================================================================= */

typedef struct {
    double start_time;
    double end_time;
    int action_policy; /* 0=disabled, 1=show_only, 2=manual_skip, 3=skip_once, 4=auto_skip */
    bool is_poi;
    bool is_mute;
    bool already_skipped;
    bool user_undid;
} BSBSegmentWindow;

typedef struct {
    bool should_skip;
    double target_time;
    double skipped_duration;
    int matched_index;
} BSBSkipDecision;

BSBSkipDecision bsb_evaluate_skip(
    const BSBSegmentWindow *windows,
    size_t count,
    double current_time,
    double prev_time,
    double video_duration,
    double min_duration,
    bool skip_on_seek_into_middle
);

/* =========================================================================
 * 3. Danmaku Normalization & Pakku-style Time-Window Merging Engine
 * ========================================================================= */

/**
 * Normalizes a UTF-8 danmaku string for duplicate/spam detection:
 *  - Trims whitespace and trailing/leading decorative punctuation (! ? ~ 。 ！ ？ ～ , ， …)
 *  - Lowercases ASCII characters
 *  - Collapses consecutive repeated UTF-8 codepoints of length >= 3 down to 2
 *    (e.g. "哈哈哈哈哈!!!" -> "哈哈", "2333333" -> "233", "前方高能！！" -> "前方高能")
 * Returns length written (excluding NUL terminator).
 */
size_t bpp_normalize_danmaku_utf8(const char *input, char *out_buf, size_t out_cap);

typedef struct {
    double time_sec;
    const char *text;
} BPPDanmakuInput;

typedef struct {
    bool keep;          /* false if merged into an earlier representative */
    int merged_count;   /* >= 1 for kept items; 0 for suppressed duplicates */
    int group_leader;   /* index of the leader item in the batch */
} BPPDanmakuMergeResult;

/**
 * Performs Pakku-style sliding time-window merging on a batch of danmaku items.
 * Assumes `out_results` has at least `count` entries.
 * Returns the total number of duplicate danmaku suppressed.
 */
size_t bpp_merge_danmaku_batch(
    const BPPDanmakuInput *items,
    size_t count,
    double window_sec,
    BPPDanmakuMergeResult *out_results
);

/* =========================================================================
 * 4. Bilibili Share URL Tracking Parameter Cleaner
 * ========================================================================= */

/**
 * Strips Bilibili tracking query parameters (vd_source, spm_id_from, share_*,
 * bbid, ts, unique_k, buvid, mid, etc.) and normalizes m.bilibili.com/video/
 * to www.bilibili.com/video/.
 * Returns true if the URL was modified, false otherwise.
 */
bool bpp_clean_bilibili_url(const char *url, char *out_buf, size_t out_cap);

/* =========================================================================
 * 5. Home Feed 2-Column Grid Even-Pair Balancer
 * ========================================================================= */

/**
 * Given a sequence of feed cards where `is_full_width[i]` is true for full-width
 * single-column cards (e.g. large_cover_*) and false for 2-column cards
 * (small_cover_*), computes `out_keep[i]` such that every contiguous run of
 * 2-column cards has an EVEN length (eliminating blank half-row gaps after ad removal).
 * Returns the number of cards trimmed for alignment.
 */
size_t bpp_balance_two_column_grid(const bool *is_full_width, size_t count, bool *out_keep);

/* =========================================================================
 * 6. Mine Page ("我的") Item & Section Classifier
 * ========================================================================= */

typedef enum {
    BPP_MINE_ITEM_KEEP       = 0, /* Protected core items (离线缓存, 历史记录, 我的收藏, 稍后再看, 设置) */
    BPP_MINE_ITEM_CREATOR    = 1, /* Creator / Live studio items */
    BPP_MINE_ITEM_ACTIVITY   = 2, /* Annual reports & promotional activity banners */
    BPP_MINE_ITEM_RECOMMEND  = 3, /* Non-core recommended services (小程序, 课程, 免流量, 装扮, 钱包, 游戏, 会员购...) */
    BPP_MINE_ITEM_MORE_EXTRA = 4  /* Secondary utility items (联系客服, 青少年模式, 社区公约...) */
} BPPMineItemCategory;

bool bpp_is_mine_protected_item(const char *title, const char *uri);
bool bpp_is_mine_creator_section(const char *section_title);
BPPMineItemCategory bpp_classify_mine_item(const char *title, const char *uri, const char *section_title);

#ifdef __cplusplus
}
#endif

#endif /* BSB_CORE_C_H */
