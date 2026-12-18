# BiliSponsorBlock iOS Dylib (哔哩哔哩空降助手 iOS 注入插件)

适用于官方哔哩哔哩 iOS App 的 **零外部依赖纯 Objective-C 动态库插件（`.dylib`）**，专为**非越狱 IPA 重签名注入**（轻松签 / ESign、Feather、Sideloadly、TrollStore / TrollFools、`insert_dylib` 等）设计。

兼容社区维护的 **Re:BilibiliSponsorBlock**（[BilibiliSponsorBlock/plugin](https://github.com/BilibiliSponsorBlock/plugin) & [BilibiliSponsorBlock/server_list](https://github.com/BilibiliSponsorBlock/server_list)）公开 API 协议。

> **为什么强调零外部依赖？**  
> 本插件完全使用 Objective-C Runtime Method Swizzling，**不链接 CydiaSubstrate / ElleKit / Substitute**，仅依赖苹果系统原生框架（`Foundation` / `UIKit` / `AVFoundation` / `CoreMedia` / `QuartzCore`），签名注入即可直接运行，不会因缺少越狱运行时库而闪退。

---

## 核心功能

- **多通道视频识别**：自动监听播放页接口与播放器对象，提取当前视频的 `BV` 号（内置官方 2024+ `AV ↔ BV` 转换算法）及分 P `CID`。
- **隐私前缀查询**：仅发送 `SHA-256(BVID)` 前 4 位哈希前缀至 `/api/skipSegments/{prefix}`，不上传 B 站账号信息或观看历史，并内置 10 分钟内存哈希桶缓存。
- **10 种分类独立策略**：支持赞助广告/恰饭、自我推广、三连提醒、过场开场、鸣谢片尾、回顾预告、离题填充、非音乐部分、精彩空降点、整片推广标记；每类均可单独配置为：
  - `总是跳过`
  - `仅跳过一次`
  - `手动跳过提示`
  - `仅进度条标色`
  - `禁用`
- **智能跳过引擎**：
  - 自动合并相邻/重叠的跳过片段，避免连续卡顿跳转
  - 片尾自动预留 0.5 秒余量，不破坏多 P / 番剧自动连播
  - 跳过后弹出深色磨砂提示条，提供 **5 秒「撤销」按钮**；手动拖回片段内不再弹回
  - 自动在播放器进度条上叠加彩色分类标记（不遮挡拖动操作）
- **完善的原生 iOS 插件菜单（支持深色模式）**：
  - **三种唤出方式**：
    1. 自动注入 B 站原生「我的 → 设置」页面顶部入口卡片与导航栏按钮
    2. 任意界面 **双指长按 0.6 秒** 震动唤出
    3. 可选开启 **屏幕边缘自动贴边悬浮球**
  - 内置当前视频片段列表（支持一键空降跳转与单视频白名单）
  - 内置 Re:BSB 官方主节点与社区镜像选择、自定义服务器地址、一键延迟测试（`/api/ready`）及一键同步 GitHub 最新 `servers.json`
  - 内置累计跳过次数/节省时长统计，以及实时 Hook / 播放器诊断面板

---

## 编译产出 `.dylib`

### 方式一：GitHub Actions 云端一键编译（推荐，无需 Mac）

1. 将本目录 `BiliSponsorBlockDylib` 推送到你的 GitHub 仓库（公开或私有均可）。
2. 在 GitHub 仓库页面打开 **Actions → Build BiliSponsorBlock iOS Dylib → Run workflow**。
3. 等待约 30 秒，在构建结果页面的 **Artifacts** 中下载 `BiliSponsorBlock-iOS-arm64-dylib`，解压即得 `BiliSponsorBlock.dylib`（已为 `arm64` iOS 15.0+ 并完成 ad-hoc 签名与零依赖校验）。

### 方式二：macOS 本地编译

需要安装 Xcode Command Line Tools：

```bash
cd BiliSponsorBlockDylib
make test   # 运行核心算法与跳过引擎单元测试
make macos  # 编译产出 dist/BiliSponsorBlock.dylib
```

---

## IPA 签名注入指南

拿到 `BiliSponsorBlock.dylib` 后，可任选以下方式注入已脱壳的哔哩哔哩 `.ipa`：

- **轻松签 (ESign) / Feather / 全能签**：导入脱壳版 B 站 IPA → 选择「签名」→「更多设置 / 注入动态库」→ 添加 `BiliSponsorBlock.dylib` → 签名安装。
- **Sideloadly**：展开 `Advanced Options` → `Inject dylibs/frameworks` → 添加 `BiliSponsorBlock.dylib` → Start。
- **TrollFools（巨魔设备）**：直接选择已安装的哔哩哔哩 App → 注入 `BiliSponsorBlock.dylib`。
- **命令行脚本**：
  ```bash
  ./scripts/inject_ipa.sh Bilibili_decrypted.ipa dist/BiliSponsorBlock.dylib Bilibili_BSB.ipa
  ```

---

## 目录结构

```text
BiliSponsorBlockDylib/
├── src/
│   ├── BSBCoreC.h / .c               # 纯 C：官方 AV↔BV 算法 & 片段合并/跳过决策引擎
│   ├── BSBConfig.h / .m              # 偏好持久化、分类策略、节点列表与统计
│   ├── BSBBvidConverter.h / .m       # CommonCrypto SHA-256 前缀与 URL 参数提取
│   ├── BSBSegment.h / .m             # 空降片段数据模型
│   ├── BSBAPIClient.h / .m           # Re:BSB HTTP 客户端、缓存、去重与节点同步
│   ├── BSBPlayerBridge.h / .m        # 零依赖 ObjC Runtime Hook、播放器轮询与跳过控制
│   ├── BSBToastHUD.h / .m            # 悬浮提示条（撤销/手动跳过/空降）与进度条彩色标记
│   ├── BSBSettingsViewController.h/.m# 原生 iOS 插件设置菜单、当前视频片段列表与诊断页
│   ├── BSBMenuEntry.h / .m           # B 站设置页注入、双指长按手势、边缘贴边悬浮球
│   └── BSBEntry.m                    # __attribute__((constructor)) 动态库加载入口
├── scripts/
│   ├── build_macos.sh                # macOS Xcode SDK 编译脚本
│   └── inject_ipa.sh                 # insert_dylib 命令行注入脚本
├── tests/
│   └── test_core_logic.c             # 核心算法与跳过状态机单元测试
├── .github/workflows/
│   └── build-dylib.yml               # GitHub Actions macOS 自动编译工作流
└── Makefile
```

## 排错说明

1. **注入后如何确认插件已生效？**  
   打开 B 站任意页面，**双指长按屏幕 0.6 秒**，或进入「我的 → 设置」查看顶部是否出现「⚡ 空降助手」卡片。
2. **播放视频没有跳过？**  
   打开插件菜单 →「运行状态与 Hook 诊断」，检查：
   - 「当前视频」是否识别到了 `BV` 号
   - 「播放器类」是否已激活（如 `IJKFFMoviePlayerController`）
   - 「测试当前节点连通性与延迟」是否返回成功（国内直连部分节点可能需要切换 EdgeOne/国内镜像或开启代理）
   - 可用官方测试视频 **`BV1bY4y1v7Mb`** 验证空降效果。
