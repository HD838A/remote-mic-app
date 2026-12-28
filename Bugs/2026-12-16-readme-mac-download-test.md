# Mac 下载入口测试仍匹配旧版 README

- 时间：2026-12-16
- 状态：已修复。原失败用例和本地化筛选的 15 项测试全部通过。
- 影响范围：主线 `05538d37` 的 macOS 自动化测试，不影响 App 运行。
- 功能点：中英文 README 的正式版和预览版下载入口。
- 简单描述：测试找不到正式版标题，未能继续核对下载地址。
- 原始记录：公开模式下单独运行 `readmesUseVersionIndependentMacDownloadEntries`，在 `LocalizationTests.swift` 第 209 行查找正式版条目时返回空值。

## 原因和修复

#1373 更新了中英文下载说明。原标题只列 Apple Silicon，现在每个发布渠道分别提供 Apple Silicon 和 Intel 入口。测试仍要求旧标题和旧地址。

采用 #1379 的独立测试改动，按新标题定位条目。每个渠道都检查两种架构的固定链接。保留对 GitHub Releases 预览入口及固定版本标签的检查。

## 验证边界

公开模式下运行 `swift test --disable-keychain --no-parallel --filter LocalizationTests`。另外分别核对两份 README 的架构名称与对应链接。该检查只验证文档内容，不访问下载服务，不涉及安装包或真机验收。
