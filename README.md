# Chronik

为 [Baizhi-Angelica.github.io](https://baizhi-angelica.github.io/) 打造的**瑞士国际主义排版风格** iPadOS 26 / iOS 原生摄影时间日志伴侣 App。

## 核心功能

- **01 首页（READ）**：内嵌展示线上静态摄影日志站点，自动同步浅/深色主题，发布后实时追踪 GitHub Actions 部署进度并在构建完成后自动刷新。
- **02 写作（WRITE）**：严格遵循站点 `content/YYYY.md` 规范的结构化编辑器：
  - 日期选择 + 重复日期冲突检测（支持一键转为编辑当天日志）
  - 原生相册与文件选择器（每篇 0–2 张图、支持互换顺序、独立 `alt` 说明）
  - **HEIC HDR 原图保留开关**（关闭则按站点同款规则转为长边 ≤ 3200px 的 WebP，并保留 2 MB 画质底线；原图 ≤ 2 MB 直接保留）
  - 导语（Lead）与正文（Body）分区编辑、Markdown 快捷栏、排版预览与本地草稿自动保存
  - 通过 GitHub Git Data API 将图片与 Markdown 改动打包为**单次原子 Commit**，仅触发一次 GitHub Pages 构建
- **03 目录（ARCHIVE）**：并行同步各年份日志索引，支持本地索引快照与图片缩略图缓存（秒开不重复拉图），并在设置中提供「释放缓存」按钮；支持搜索、一键载入编辑旧日志与安全删除。

## 安装与配置

1. 前往本仓库 **Releases** 页面下载最新的 `Chronik-unsigned.ipa`。
2. 在 Windows / macOS 使用 **Sideloadly** 登录 Apple ID 重签安装到 iPad。
3. 首次打开 App，点击右上角设置图标：
   - 在 GitHub 创建一个 **Fine-grained Personal Access Token**
   - `Repository access` 仅勾选 `Baizhi-Angelica.github.io`
   - `Permissions` 开启 `Contents: Read and write` 与 `Actions: Read-only`
   - 粘贴或用 iPad 扫描二维码导入，令牌会加密保存在系统 Keychain 中，之后永久免登录。
