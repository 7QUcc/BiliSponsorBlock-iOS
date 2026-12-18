#include "BSBCoreC.h"

#include <ctype.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* =========================================================================
 * 1. Bilibili AV <-> BV Conversion
 * ========================================================================= */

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

/* =========================================================================
 * 2. SponsorBlock Skip Decision Engine
 * ========================================================================= */

static bool bsb_policy_is_auto(int policy, bool already_skipped) {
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

        if (current_time >= (w->start_time - kEntryEpsilon) &&
            current_time < (w->end_time - kEndMargin)) {
            if (!skip_on_seek_into_middle) {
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

/* =========================================================================
 * 3. Danmaku UTF-8 Normalization & Pakku-Style Batch Merger
 * ========================================================================= */

static size_t utf8_decode_one(const unsigned char *s, uint32_t *cp) {
    if (!s || s[0] == 0) return 0;
    if (s[0] < 0x80) {
        *cp = s[0];
        return 1;
    } else if ((s[0] & 0xE0) == 0xC0 && (s[1] & 0xC0) == 0x80) {
        *cp = ((uint32_t)(s[0] & 0x1F) << 6) | (uint32_t)(s[1] & 0x3F);
        return 2;
    } else if ((s[0] & 0xF0) == 0xE0 && (s[1] & 0xC0) == 0x80 && (s[2] & 0xC0) == 0x80) {
        *cp = ((uint32_t)(s[0] & 0x0F) << 12) | ((uint32_t)(s[1] & 0x3F) << 6) | (uint32_t)(s[2] & 0x3F);
        return 3;
    } else if ((s[0] & 0xF8) == 0xF0 && (s[1] & 0xC0) == 0x80 && (s[2] & 0xC0) == 0x80 && (s[3] & 0xC0) == 0x80) {
        *cp = ((uint32_t)(s[0] & 0x07) << 18) | ((uint32_t)(s[1] & 0x3F) << 12) | ((uint32_t)(s[2] & 0x3F) << 6) | (uint32_t)(s[3] & 0x3F);
        return 4;
    }
    *cp = s[0];
    return 1;
}

static size_t utf8_encode_one(uint32_t cp, char *out, size_t rem) {
    if (cp < 0x80) {
        if (rem < 1) return 0;
        out[0] = (char)cp;
        return 1;
    } else if (cp < 0x800) {
        if (rem < 2) return 0;
        out[0] = (char)(0xC0 | (cp >> 6));
        out[1] = (char)(0x80 | (cp & 0x3F));
        return 2;
    } else if (cp < 0x10000) {
        if (rem < 3) return 0;
        out[0] = (char)(0xE0 | (cp >> 12));
        out[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    } else {
        if (rem < 4) return 0;
        out[0] = (char)(0xF0 | (cp >> 18));
        out[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
        out[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[3] = (char)(0x80 | (cp & 0x3F));
        return 4;
    }
}

static bool is_ignorable_danmaku_punct(uint32_t cp) {
    switch (cp) {
        case ' ': case '\t': case '\r': case '\n':
        case '!': case '?': case '~': case '.': case ',':
        case ';': case ':': case '-': case '_': case '*':
        case 0x3000: /* Full-width space */
        case 0x3001: /* 、 */
        case 0x3002: /* 。 */
        case 0xFF01: /* ！ */
        case 0xFF1F: /* ？ */
        case 0xFF5E: /* ～ */
        case 0xFF0C: /* ， */
        case 0xFF1A: /* ： */
        case 0xFF1B: /* ； */
        case 0x2026: /* … */
        case 0x00B7: /* · */
            return true;
        default:
            return false;
    }
}

size_t bpp_normalize_danmaku_utf8(const char *input, char *out_buf, size_t out_cap) {
    if (!out_buf || out_cap == 0) return 0;
    out_buf[0] = '\0';
    if (!input || !input[0]) return 0;

    uint32_t cps[256];
    size_t n = 0;
    const unsigned char *p = (const unsigned char *)input;

    while (*p && n < 256) {
        uint32_t cp = 0;
        size_t adv = utf8_decode_one(p, &cp);
        if (adv == 0) break;
        p += adv;

        /* Convert full-width ASCII (FF01..FF5E) to half-width */
        if (cp >= 0xFF01 && cp <= 0xFF5E) {
            cp -= 0xFEE0;
        }
        if (cp >= 'A' && cp <= 'Z') {
            cp = cp - 'A' + 'a';
        }
        if (is_ignorable_danmaku_punct(cp)) {
            continue;
        }
        cps[n++] = cp;
    }

    if (n == 0) {
        return 0;
    }

    /* Collapse runs of >= 3 identical codepoints down to 2 (e.g. 哈哈哈哈哈 -> 哈哈, 233333 -> 233) */
    uint32_t collapsed[256];
    size_t cn = 0;
    uint32_t prev_cp = 0;
    int run_len = 0;

    for (size_t i = 0; i < n; i++) {
        uint32_t cp = cps[i];
        if (i > 0 && cp == prev_cp) {
            run_len++;
            if (run_len <= 2) {
                collapsed[cn++] = cp;
            }
        } else {
            prev_cp = cp;
            run_len = 1;
            collapsed[cn++] = cp;
        }
    }

    /* Encode normalized codepoints back to UTF-8 */
    size_t written = 0;
    for (size_t i = 0; i < cn; i++) {
        size_t enc = utf8_encode_one(collapsed[i], out_buf + written, out_cap - 1 - written);
        if (enc == 0) break;
        written += enc;
    }
    out_buf[written] = '\0';
    return written;
}

static uint64_t fnv1a_64(const char *s) {
    uint64_t h = 14695981039346656037ULL;
    while (*s) {
        h ^= (unsigned char)(*s++);
        h *= 1099511628211ULL;
    }
    return h;
}

size_t bpp_merge_danmaku_batch(
    const BPPDanmakuInput *items,
    size_t count,
    double window_sec,
    BPPDanmakuMergeResult *out_results
) {
    if (!items || !out_results || count == 0) return 0;
    if (window_sec < 0.0) window_sec = 0.0;

    char **norm_strs = (char **)calloc(count, sizeof(char *));
    uint64_t *hashes = (uint64_t *)calloc(count, sizeof(uint64_t));
    if (!norm_strs || !hashes) {
        free(norm_strs);
        free(hashes);
        for (size_t i = 0; i < count; i++) {
            out_results[i].keep = true;
            out_results[i].merged_count = 1;
            out_results[i].group_leader = (int)i;
        }
        return 0;
    }

    char tmp[512];
    for (size_t i = 0; i < count; i++) {
        out_results[i].keep = true;
        out_results[i].merged_count = 1;
        out_results[i].group_leader = (int)i;

        size_t len = bpp_normalize_danmaku_utf8(items[i].text, tmp, sizeof(tmp));
        if (len > 0) {
            norm_strs[i] = (char *)malloc(len + 1);
            if (norm_strs[i]) {
                memcpy(norm_strs[i], tmp, len + 1);
                hashes[i] = fnv1a_64(norm_strs[i]);
            }
        }
    }

    size_t suppressed = 0;
    for (size_t i = 0; i < count; i++) {
        if (!norm_strs[i]) continue;
        /* Look backward for an active leader within window_sec */
        for (size_t j = i; j > 0; j--) {
            size_t idx = j - 1;
            if (!out_results[idx].keep || !norm_strs[idx]) continue;

            double dt = fabs(items[i].time_sec - items[idx].time_sec);
            if (dt > window_sec) {
                /* If input is time-sorted, older leaders beyond window can be skipped */
                if (items[i].time_sec >= items[idx].time_sec) {
                    continue;
                }
                continue;
            }

            if (hashes[i] == hashes[idx] && strcmp(norm_strs[i], norm_strs[idx]) == 0) {
                out_results[i].keep = false;
                out_results[i].merged_count = 0;
                out_results[i].group_leader = (int)idx;
                out_results[idx].merged_count++;
                suppressed++;
                break;
            }
        }
    }

    for (size_t i = 0; i < count; i++) {
        free(norm_strs[i]);
    }
    free(norm_strs);
    free(hashes);
    return suppressed;
}

/* =========================================================================
 * 4. Bilibili Share URL Tracking Parameter Cleaner
 * ========================================================================= */

static bool is_bilibili_tracking_param(const char *key, size_t key_len) {
    static const char *const kTrackers[] = {
        "vd_source",
        "spm_id_from",
        "from_spmid",
        "share_source",
        "share_medium",
        "share_plat",
        "share_session_id",
        "share_tag",
        "share_times",
        "share_from",
        "bbid",
        "ts",
        "unique_k",
        "buvid",
        "mid",
        "is_story_h5",
        "p_from",
        "from",
        "seid",
        "plat_id",
        "up_id"
    };
    const size_t n = sizeof(kTrackers) / sizeof(kTrackers[0]);
    for (size_t i = 0; i < n; i++) {
        if (strlen(kTrackers[i]) == key_len && strncmp(kTrackers[i], key, key_len) == 0) {
            return true;
        }
    }
    return false;
}

bool bpp_clean_bilibili_url(const char *url, char *out_buf, size_t out_cap) {
    if (!url || !out_buf || out_cap == 0) return false;
    out_buf[0] = '\0';

    /* Only touch bilibili.com URLs */
    if (!strstr(url, "bilibili.com")) {
        return false;
    }

    bool modified = false;
    char working[2048];
    const char *m_host = strstr(url, "://m.bilibili.com/video/");
    if (m_host) {
        size_t prefix_len = (size_t)(m_host - url);
        if (prefix_len + 24 + strlen(m_host + 24) >= sizeof(working)) return false;
        memcpy(working, url, prefix_len);
        memcpy(working + prefix_len, "://www.bilibili.com/video/", 26);
        strcpy(working + prefix_len + 26, m_host + 24);
        modified = true;
    } else {
        if (strlen(url) >= sizeof(working)) return false;
        strcpy(working, url);
    }

    char *qmark = strchr(working, '?');
    if (!qmark) {
        if (modified) {
            strncpy(out_buf, working, out_cap - 1);
            out_buf[out_cap - 1] = '\0';
        }
        return modified;
    }

    char *hash = strchr(qmark + 1, '#');
    char fragment[256] = {0};
    if (hash) {
        strncpy(fragment, hash, sizeof(fragment) - 1);
        *hash = '\0';
    }

    *qmark = '\0';
    char *query = qmark + 1;

    char cleaned_query[1536] = {0};
    size_t cq_len = 0;
    char *cursor = query;

    while (cursor && *cursor) {
        char *amp = strchr(cursor, '&');
        size_t pair_len = amp ? (size_t)(amp - cursor) : strlen(cursor);

        if (pair_len > 0) {
            char *eq = (char *)memchr(cursor, '=', pair_len);
            size_t key_len = eq ? (size_t)(eq - cursor) : pair_len;

            if (is_bilibili_tracking_param(cursor, key_len)) {
                modified = true;
            } else {
                if (cq_len + pair_len + 2 < sizeof(cleaned_query)) {
                    if (cq_len > 0) cleaned_query[cq_len++] = '&';
                    memcpy(cleaned_query + cq_len, cursor, pair_len);
                    cq_len += pair_len;
                    cleaned_query[cq_len] = '\0';
                }
            }
        }
        cursor = amp ? (amp + 1) : NULL;
    }

    if (!modified) {
        return false;
    }

    size_t needed = strlen(working) + (cq_len > 0 ? 1 + cq_len : 0) + strlen(fragment) + 1;
    if (needed > out_cap) return false;

    strcpy(out_buf, working);
    if (cq_len > 0) {
        strcat(out_buf, "?");
        strcat(out_buf, cleaned_query);
    }
    if (fragment[0]) {
        strcat(out_buf, fragment);
    }
    return true;
}

/* =========================================================================
 * 5. Home Feed 2-Column Grid Even-Pair Balancer
 * ========================================================================= */

size_t bpp_balance_two_column_grid(const bool *is_full_width, size_t count, bool *out_keep) {
    if (!is_full_width || !out_keep || count == 0) return 0;

    for (size_t i = 0; i < count; i++) {
        out_keep[i] = true;
    }

    size_t trimmed = 0;
    size_t i = 0;
    while (i < count) {
        if (is_full_width[i]) {
            i++;
            continue;
        }
        size_t run_start = i;
        while (i < count && !is_full_width[i]) {
            i++;
        }
        size_t run_len = i - run_start;
        if ((run_len % 2) == 1) {
            /* Trim the trailing odd 2-column card in this run so every row is a clean pair */
            out_keep[i - 1] = false;
            trimmed++;
        }
    }
    return trimmed;
}

/* =========================================================================
 * 6. Mine Page ("我的") Item & Section Classifier
 * ========================================================================= */

static bool str_contains_any(const char *haystack, const char *const *needles, size_t count) {
    if (!haystack || !haystack[0]) return false;
    for (size_t i = 0; i < count; i++) {
        if (strstr(haystack, needles[i]) != NULL) {
            return true;
        }
    }
    return false;
}

bool bpp_is_mine_protected_item(const char *title, const char *uri) {
    if (title && title[0]) {
        if (strcmp(title, "设置") == 0 ||
            strcmp(title, "設定") == 0 ||
            strcmp(title, "Settings") == 0 ||
            strcmp(title, "离线缓存") == 0 ||
            strcmp(title, "離線緩存") == 0 ||
            strcmp(title, "历史记录") == 0 ||
            strcmp(title, "歷史記錄") == 0 ||
            strcmp(title, "我的收藏") == 0 ||
            strcmp(title, "稍后再看") == 0 ||
            strcmp(title, "稍後再看") == 0) {
            return true;
        }
    }
    if (uri && uri[0]) {
        static const char *const kProtectedURIs[] = {
            "user_center/setting",
            "main/setting",
            "bilibili://setting",
            "user_center/download",
            "user_center/history",
            "user_center/favorite",
            "user_center/watch_later",
            "bilibili://history",
            "bilibili://collect"
        };
        if (str_contains_any(uri, kProtectedURIs, sizeof(kProtectedURIs) / sizeof(kProtectedURIs[0]))) {
            return true;
        }
    }
    return false;
}

bool bpp_is_mine_creator_section(const char *section_title) {
    if (!section_title || !section_title[0]) return false;
    static const char *const kCreatorSections[] = {
        "创作中心",
        "創作中心",
        "主播中心",
        "创作服务",
        "直播中心"
    };
    return str_contains_any(section_title, kCreatorSections, sizeof(kCreatorSections) / sizeof(kCreatorSections[0]));
}

BPPMineItemCategory bpp_classify_mine_item(const char *title, const char *uri, const char *section_title) {
    if (bpp_is_mine_protected_item(title, uri)) {
        return BPP_MINE_ITEM_KEEP;
    }

    if (bpp_is_mine_creator_section(section_title)) {
        return BPP_MINE_ITEM_CREATOR;
    }

    static const char *const kCreatorTitles[] = {
        "创作中心", "稿件管理", "创作激励", "开播福利", "主播中心",
        "直播数据", "主播活动", "我的稿件", "创作首页", "我要开播",
        "创作学院", "粉丝管理", "必剪", "打卡挑战", "投稿"
    };
    if (str_contains_any(title, kCreatorTitles, sizeof(kCreatorTitles) / sizeof(kCreatorTitles[0]))) {
        return BPP_MINE_ITEM_CREATOR;
    }

    static const char *const kActivityTitles[] = {
        "年度报告", "年报", "有奖活动", "点击前往", "领福利", "活动中心", "周年"
    };
    if (str_contains_any(title, kActivityTitles, sizeof(kActivityTitles) / sizeof(kActivityTitles[0]))) {
        return BPP_MINE_ITEM_ACTIVITY;
    }

    static const char *const kMoreExtraTitles[] = {
        "联系客服", "客服", "青少年模式", "未成年", "社区公约",
        "帮助", "反馈", "家长护航", "听视频", "定时关闭", "隐私"
    };
    if (str_contains_any(title, kMoreExtraTitles, sizeof(kMoreExtraTitles) / sizeof(kMoreExtraTitles[0]))) {
        return BPP_MINE_ITEM_MORE_EXTRA;
    }

    static const char *const kRecommendTitles[] = {
        "小程序", "课程", "课堂", "免流量", "个性装扮", "装扮",
        "钱包", "游戏中心", "游戏", "会员购", "商城", "我的直播",
        "直播", "漫画", "必火", "社区中心", "能量加油站", "邀好友",
        "公益", "大航海", "勋章", "大会员", "工房", "充电",
        "收藏集", "魔力赏", "市集", "周边", "福利", "小黑屋", "风纪"
    };
    if (str_contains_any(title, kRecommendTitles, sizeof(kRecommendTitles) / sizeof(kRecommendTitles[0]))) {
        return BPP_MINE_ITEM_RECOMMEND;
    }

    if (section_title && section_title[0]) {
        if (strstr(section_title, "我的服务") != NULL || strstr(section_title, "推荐服务") != NULL) {
            return BPP_MINE_ITEM_RECOMMEND;
        }
        if (strstr(section_title, "更多服务") != NULL) {
            return BPP_MINE_ITEM_MORE_EXTRA;
        }
    }

    return BPP_MINE_ITEM_KEEP;
}
