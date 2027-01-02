# Mysterium

Mysterium connects an AI assistant to the D&D Beyond content you can access. It
runs locally through the [Model Context Protocol (MCP)](https://modelcontextprotocol.io)
and can work with characters, campaigns, sourcebooks, monster and NPC stat
blocks, and other D&D Beyond pages.

> **Important:** D&D Beyond does not provide a supported public API for this
> use case. Mysterium uses the website and services available to your signed-in
> browser. A D&D Beyond update can temporarily break a feature until Mysterium
> is updated.

Mysterium is an independent, MIT-licensed fork of
[ddb-mcp](https://github.com/ddb-mcp/ddb-mcp). It is not affiliated with,
endorsed by, or sponsored by D&D Beyond, Wizards of the Coast, or Hasbro.

## What you can do with Mysterium

Mysterium keeps the useful D&D Beyond access introduced by `ddb-mcp` and
extends it with tools for play and campaign preparation.

- **Work with characters.** List and filter your characters, retrieve complete
  character data, access a character that is shared with you through a
  campaign, show a configured character portrait, and export an owned
  character sheet as a PDF.
- **Review campaigns.** List your campaigns and retrieve the participants,
  notes, and other information D&D Beyond makes visible to your account.
  Permission-sensitive information stays unavailable when the site does not
  expose it to you.
- **Use your sourcebooks.** Discover books available through purchases and
  content sharing, inspect their outlines, read a specific chapter or section,
  continue long passages in manageable chunks, and search globally or within
  one accessible book.
- **Look up monsters and NPCs.** Resolve catalog entries to structured stat
  blocks, distinguish current and Legacy entries, or open a readable viewer
  with copy and PNG export controls.
- **Read or inspect other pages.** Extract bounded text from a D&D Beyond page
  or capture the visible page when a visual check is genuinely useful.
- **Run locally.** The macOS app bundles the server, its runtime and Chromium.
- **Sign in through a normal browser.** The app’s embedded helper opens a visible
  browser for D&D Beyond login. Mysterium never asks an AI model for your
  password.

## Install on macOS

The [first desktop release candidate](releases/v2.0.0-rc.1.md) is for testing on
Apple Silicon Macs with macOS 15 or later. For the stable Docker release,
see [v1.2.0](https://github.com/DavidJBianco/mysterium/releases/tag/v1.2.0).

From a [release](https://github.com/DavidJBianco/mysterium/releases) that offers
`Mysterium.dmg`, download the disk image and its `.sha256` file. In that
directory run `shasum -a 256 -c Mysterium.dmg.sha256`. Open the image, drag
Mysterium to Applications and follow the [first-launch guide](DESKTOP.md).
The app currently has an ad hoc signature and is not notarized. Gatekeeper
may block downloaded copies. For a source build see [build and test](DESKTOP.md#build-and-test).

The app runs in the menu bar. It bundles Node, Playwright and Chromium. On first launch,
choose **Continue** after reviewing the Keychain explanation. If sign-in is
required, choose **Sign In to D&D Beyond…**, complete the login in a temporary Chrome or
bundled browser profile and select **Finish Sign-In**.
Choose [**AI Clients**](DESKTOP.md#connect-an-ai-client) (⌘3) for Codex, Claude
Desktop or a Claude Code project. Choose **Configure Automatically…** to
preview the registration, then confirm **Configure**. Existing entries offer
**Review Changes…** or **Review Removal…** with separate confirmation.
Open **Help** (⌘4) for setup and troubleshooting. You can also copy the stdio configuration
or enable authenticated Streamable HTTP on loopback. Closing the window
keeps the app running in the menu bar.

Click the book icon to see server status, D&D Beyond verification and
current client connections. **Quick Actions** includes session verification,
sign-out, configuration copies, local HTTP, Dock and server controls.
Choose **Show Mysterium** for details and recovery steps.

Later launches start quietly and [check your saved session](DESKTOP.md#session-checks-and-recovery)
once in the background. Chromium exits after the check if no client needs it.
If a tool detects an expired session, sign in again, reconnect your client
and retry. If verification is unavailable, check your connection and choose
**Retry Verification**. Reopening the app brings its window forward, even if you launch
another copy from a different folder.

Multiple clients can use the same account concurrently. Each has a separate
browser context. **Settings → Advanced → Browser Idle Timeout** defaults to 10 minutes.
When the last context closes, Chromium and the Playwright worker exit.
The next browser request starts them again over the same MCP connection.
The app saves an encrypted session under
`~/.config/mysterium/desktop/` and keeps the key in macOS Keychain.
With a saved or verified session, choose **Sign Out…** and confirm to remove
the desktop login and disconnect Mysterium clients. Your browser stays signed in.

## Connect your AI client

Use **Quick Actions** in the menu or **AI Clients → Manual setup** in the window to copy the client configuration. Merge the Mysterium
entry into your client settings, preserve the other servers and restart the
client. Keep Mysterium running. The default stdio command is
`/Applications/Mysterium.app/Contents/MacOS/mysterium`. See
[connection options](DESKTOP.md#connect-an-ai-client) for local HTTP.
Use session-based HTTP or stdio so the client can reuse its private page and
viewer handles. Reconnect after replacing or removing a desktop login.

If upgrading from a Docker release, replace the old client entry and sign in
through the app. The app leaves previous volumes untouched. Never copy
session files between installations.

## Try it

You can ask your assistant questions such as:

- “List my D&D Beyond characters.”
- “Show me the portrait and details for my bard.”
- “Who is in the campaign I run?”
- “Search my available sourcebooks for the rules on exhaustion.”
- “Show me the current stat block for an owlbear.”
- “Open the Player's Handbook outline and summarize the section on resting.”

The assistant decides which Mysterium tools to call and can ask you to clarify
when more than one result matches.

## Feature guide

### Characters and portraits

Character lists can be filtered by name, class, species, campaign, and level,
then sorted by name, level, creation date, or modification date. Filters in
different categories combine with AND; multiple values within one category
combine with OR. Class filtering understands multiclass characters.

Character detail preserves the complete data D&D Beyond provides and includes
a stable, nullable `portraitUrl` convenience field. The portrait tool returns
the configured portrait as display-ready image content. It does not substitute
a decorative frame, backdrop, or generic placeholder when no portrait exists.

Portrait downloads are limited to supported D&D Beyond image hosts and to
5 MiB. They are validated as JPEG, PNG, WebP, or GIF, retained only for the
current request, and never cached or written to disk.

Character PDF export follows D&D Beyond's rendered **Manage** → **Export to
PDF** workflow. It currently applies to owned characters and requires an MCP
client with MCP Apps support. The read-only viewer includes page, zoom, search,
fullscreen, and download controls. PDF data is limited to 25 MiB, held in a
bounded in-memory cache, and never saved to disk by the server.

### Campaigns

Campaign lists can be filtered by name, campaign ID, your role, creation date,
player count, and content-sharing state. Detail results combine the structured
information issued by the campaign page with permission-aware rendered
content.

Visible private DM notes are included by default; callers can explicitly
exclude them. Invite and administration links are excluded by default and
must be requested individually. Destructive controls such as delete,
deactivate, remove, reset, and leave are always omitted.

### Sourcebooks and search

Mysterium can list sourcebooks currently accessible to your account, including
books made available through content sharing. It can return a book or chapter
outline before reading content, which helps an assistant select a relevant
chapter or stable section instead of loading an entire book.

Long reads return bounded Markdown plus a continuation cursor. The default
limit is 10,000 characters and the maximum is 25,000. Content is not persisted
or cached. Search can use D&D Beyond's global rendered index or restrict
results to one accessible book, and can include, exclude, or select only
entries marked Legacy by D&D Beyond.

Only small discovery summaries are cached in memory: library metadata for one
hour and character and campaign summaries for five minutes. Detail responses,
search results, sourcebook text, portraits, and stat blocks are not cached.

### Monsters and NPC stat blocks

Mysterium resolves monsters and NPCs found in D&D Beyond's monster catalog.
When a name is ambiguous, it returns candidates instead of silently choosing
one. Current and Legacy entries remain distinguishable, and edition labels are
reported separately.

Use structured stat-block results when the assistant needs JSON or faithful
Markdown. Clients with MCP Apps support can instead open a selectable-text
viewer with zoom, fullscreen, copy, canonical-page, and local PNG controls.
This does not cover stat blocks found only in sourcebook prose or entries that
are discoverable only as homebrew.

### Other D&D Beyond pages

The page reader is a read-only escape hatch for pages without a dedicated
tool. It can navigate to an allowed D&D Beyond URL, read the current page, and
continue long rendered text with a cursor. Extraction does not alter the live
page.

Page capture returns the visible viewport or one uniquely matched visible
element as in-memory PNG content. Captures are size-limited and never written
to disk. Because authenticated screenshots can contain private or copyrighted
information, use this only when a visual inspection is needed.

## Tool reference

| Tool | What it provides |
| --- | --- |
| `mysterium_list_characters` | Filtered, deterministically sorted character summaries. |
| `mysterium_get_character` | Complete character data and a nullable portrait URL. |
| `mysterium_get_character_portrait` | A validated, display-ready character portrait when configured. |
| `mysterium_export_character_pdf` | An owned character sheet in a read-only PDF viewer. |
| `mysterium_list_campaigns` | Filtered, deterministically sorted campaign summaries. |
| `mysterium_get_campaign` | Permission-aware campaign details, participants, notes, and requested safe links. |
| `mysterium_list_library` | Accessible sourcebooks and their identifiers. |
| `mysterium_read_book` | Book and chapter outlines or bounded section content with continuation. |
| `mysterium_search` | Bounded global or sourcebook-scoped D&D Beyond search results. |
| `mysterium_get_stat_block` | A normalized monster or NPC stat block, candidates, or a not-found result. |
| `mysterium_view_stat_block` | An interactive, read-only stat-block viewer. |
| `mysterium_read_page` | Bounded rendered text from an allowed page or the current page. |
| `mysterium_capture_page` | A bounded in-memory screenshot of the current page or one element. |

`read_pdf_bytes` and `read_stat_block_for_app` are private helpers for the
inline viewers. Compatible clients hide them from the model-facing tool list.

Machine-readable tools publish exact MCP output schemas. Successful JSON
results are returned identically as structured content and as a JSON text
block; failures are returned as MCP tool errors. Image-producing tools add an
independent MCP image content block when an image is available.

## Development and verification

Use Node.js 24 or Node.js 22.13+ on the 22.x line and Make. Run `make deps` and
`npx playwright install chromium` before running `make test`. The suite
runs offline and never reads a saved D&D Beyond session. On Apple Silicon,
`make desktop-dmg` also requires Go and the Xcode command line tools to
build and verify the [macOS installer](DESKTOP.md#build-and-test).
Use `make test-compat` for desktop protocols without Chromium or
`make test-stress` for repeated synthetic load and recovery. The
[local upgrade and rollback checks](DESKTOP.md#build-and-test) use a
trusted previous disk image and disposable settings.

For standalone development, `make run` builds the server and viewers and
starts MCP over stdio. You can also run `make build` once and launch
`node dist/index.js` directly. Neither command requires Go or a running app.

Interactive sign-in is part of the menu bar app. The standalone server
can start signed out. For authenticated development, set
`MYSTERIUM_SESSION_PATH` to the absolute path of an existing Playwright
storage-state file before starting the server. It defaults to
`~/.config/mysterium/session.json` and cannot read the app's
Keychain-protected session. Keep unencrypted session files private and
outside the checkout.

[Live release checks](LIVE_TESTING.md) require separate local authorization.

## License

MIT.
