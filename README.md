<p align="center">
  <img src="Resources/AppIcon.png" width="96" alt="拾文应用图标">
</p>
<h1 align="center">拾文 · Gleaner</h1>
<p align="center">把微信合并转发里的文章，整理成一份能检索、能带走的阅读清单。</p>
<p align="center"><a href="README.en.md">English</a> · <a href="#从源码安装">从源码安装</a> · <a href="#先用示例试一遍">试用示例</a> · <a href="#数据和网络">数据和网络</a></p>

收到一条合并转发，里面有十几篇文章。把它分享给拾文，就能在 Mac 上按标题、分享人或正文查找，选出感兴趣的几篇，导成 Markdown 笔记或 Excel 清单。

![拾文的文章列表和阅读界面，使用虚构的读书会内容](docs/preview.png)

## 从源码安装

需要 macOS 14 或更高版本，以及带 Swift 5.10 或更新版本的 Xcode 或 Command Line Tools。首次使用开发工具可运行 `xcode-select --install`，完成后再继续。

```bash
git clone https://github.com/hifunlee/Gleaner.git
cd Gleaner
scripts/build_app.sh --install
open "$HOME/Applications/拾文.app"
```

脚本在本机编译并签名，安装到当前用户的应用程序目录，注册分享扩展。已有同名应用时会停止安装。更新时请先退出旧版并将它移到其他目录。只想编译可运行 `scripts/build_app.sh`，生成的应用位于 `dist.noindex/拾文.app`。

## 先用示例试一遍

把 [reading-list.txt](examples/reading-list.txt) 拖进空列表。示例里有 3 条链接，其中一条重复，导入后会看到 2 条。搜索「阿青」，再点「导出 Excel」，表里应当只有一条城市散步地图。示例采用虚构姓名和外部链接，不会请求公众号正文。

## 导入自己的内容

- **微信分享**　在 Mac 微信里多选消息，依次选择「合并转发」→「其他应用」→「拾文」。如果列表里没有拾文，先打开一次已安装的应用，检查 macOS 的分享扩展设置，并重启微信。
- **文件导入**　拖入导出的 TXT 或 ZIP，也可以按 ⌘O 打开。拾文会识别中英文标签及嵌套的聊天记录。
- **粘贴文本**　按 ⇧⌘V，粘贴带链接的聊天记录或普通文字。

可访问的公众号文章会在后台读取。其他网站和视频号只保存链接及可用的标题。图片帖、验证页、过期文章可能没有完整正文，个别页面只能显示摘要。可以点「打开原文」自行查看。不同微信版本的分享入口和导出格式可能变化。

**导出范围跟随当前筛选和搜索结果。** 可以复制 Markdown、导出单个合集、按篇保存到文件夹，或按 ⌘E 导出 Excel。导出前请留意分享人、时间和原始链接中的参数。

**按批次查看**　每次转发进来的内容是一个批次，新转发会自动切到该批次；也可以在顶部的批次菜单里切换或选「全部批次」。复制和导出只针对当前看到的内容。

**复制为文件**　点「复制为文件」（⇧⌘F），拾文把当前列表生成一个 Markdown 文件放进剪贴板，到微信或其他聊天窗口按 ⌘V 即作为附件发送。适合内容太长、聊天框提示「文本过长」的情况，例如把整期文章发给聊天里的 AI 助手分析。文件名带分享人、日期范围和篇数，如 `示例分享人分享_11-28至12-01_15篇.md`。这些文件存放在 `~/Library/Application Support/Gleaner/Outbox/`，只保留最近 20 个，可在「导出」菜单里打开该文件夹。

## 数据和网络

- 拾文处理你主动分享、打开或粘贴的内容，无需读取微信数据库、屏幕录制或辅助功能权限。
- 分享扩展将文件暂存在本机 App Group 收件箱里，主应用尝试导入后会清理这份临时副本。原始文件由你保管。
- 列表、分享人、链接和正文以明文 JSON 保存在 `~/Library/Application Support/Gleaner/articles-draft.json`。点击「清空」可清空列表，已导出的文件需另行管理。「复制为文件」生成的文件也是明文，存放在同目录的 `Outbox/` 里。
- 导入公众号链接会自动联网访问文章页面，部分页面会在非持久化 WebKit 视图中加载网页资源。拾文不使用你的微信登录会话。只想离线检查文件时，可用下面的 `--parse` 命令。

## 开发与检查

全程使用系统框架，无第三方 Swift 包依赖。主应用使用 SwiftUI，分享扩展使用 AppKit。解析和导出在 [ForwardCore](Sources/ForwardCore)，应用间文件交接在 [SharedInbox](Sources/SharedInbox)。

```bash
scripts/build_app.sh
scripts/check.sh
dist.noindex/拾文.app/Contents/MacOS/WeChatZipReader --parse examples/reading-list.txt
```

离线检查覆盖签名、聊天记录解析、ZIP、链接分类与导出。命令行解析会打印分享人及原始链接，请勿直接粘贴真实输出到公开 Issue。报告问题时请使用虚构的最小样例，并注明 macOS 和微信版本。

拾文是独立开发的非官方工具，与微信及腾讯无隶属关系。请只处理有权使用的内容，尊重文章作者和聊天参与者的权益。

## 开源许可

[MIT](LICENSE) · hifunlee
