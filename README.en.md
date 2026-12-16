<p align="center"><img src="Resources/AppIcon.png" width="96" alt="Gleaner"></p>
<h1 align="center">Gleaner · 拾文</h1>
<p align="center">Turn forwarded WeChat messages into a searchable reading list on your Mac.</p>
<p align="center"><a href="README.md">简体中文</a></p>

Share a conversation, drop an exported TXT or ZIP file, or paste text with links. Search by sender, title, publisher, URL or article text. Export the filtered results to a Markdown collection, individual notes or an Excel workbook.

![Gleaner with a fictional reading group](docs/preview.png)

## Build from source

You need macOS 14 or later and Xcode or Command Line Tools with Swift 5.10 or later. The interface is in Chinese. There are no third-party Swift package dependencies.

```bash
git clone https://github.com/hifunlee/Gleaner.git
cd Gleaner
scripts/build_app.sh --install
open "$HOME/Applications/拾文.app"
```

The script builds and signs the app locally, then registers its share extension. It stops if the destination already exists. Quit and move any previous copy before updating. Omit `--install` to build in `dist.noindex/` only (the suffix keeps Spotlight from listing a second copy).

## Try it offline

Drop [the sample transcript](examples/reading-list.txt) into an empty list. The three links should become two entries after deduplication. Search for **阿青** and export to Excel to get a single row. The sample contains only fictional senders and example.org links.

In WeChat for Mac, select messages and choose the combined forwarding option, then **Other Apps → 拾文**. If the extension is missing, open the installed app once and check the sharing extensions in System Settings. Export formats vary across WeChat versions. You can also use ⌘O to open files or ⇧⌘V to paste text.

Each share or file you import becomes a batch. A new share switches the list to its batch, and copying or exporting applies to what is shown. Use the batch menu to switch back to all items.

**Copy as file** (⇧⌘F) writes the current list to a Markdown file and puts the file on the clipboard. Press ⌘V in a chat window to send it as an attachment, which avoids chat apps rejecting very long pasted text. Files are kept in `~/Library/Application Support/Gleaner/Outbox/`, newest 20 only.

## Privacy and limits

The share extension temporarily stages files in a local App Group inbox. The main app attempts to remove each handoff after import. The reading list, sender details, source links and text are stored as plain JSON at `~/Library/Application Support/Gleaner/articles-draft.json`. Clearing the list leaves your exported files intact.

Imported WeChat public account links **automatically trigger network requests**. Some pages load additional resources in a nonpersistent WebKit view. Gleaner does not use your WeChat login session. Unavailable pages, image posts and verification prompts may yield a summary or a link only. External articles and Channels videos are kept as links.

## Development

```bash
scripts/build_app.sh
scripts/check.sh
dist.noindex/拾文.app/Contents/MacOS/WeChatZipReader --parse examples/reading-list.txt
```

The checks run offline. The parser prints sender names and original URLs. Use synthetic inputs when reporting issues and include the macOS and WeChat versions. Never post private chats, personal links or draft files.

Gleaner is an independent project unaffiliated with WeChat or Tencent. Respect the rights of authors and conversation participants.

## License

[MIT](LICENSE) · hifunlee
