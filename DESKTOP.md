# Mysterium for macOS

This local preview supports Apple Silicon Macs running macOS 15 or later.
The app includes its own Node runtime, Playwright and matching Chromium.
Docker and a separate browser installation are unnecessary.

The amethyst die above an open book identifies the app. The disk image
adds a gold download badge. Mysterium starts in the menu bar. Choose
**Show in Dock** to keep the full-color icon in the Dock while the app
runs. Clicking it reopens the menu.

## First launch

1. Open the disk image, drag **Mysterium** to Applications, and launch it.
   For a development build, open `bin/desktop/Mysterium.app` directly.
   The preview has an ad hoc signature and has not been notarized.
2. Choose **Sign In to D&D Beyond** from the book icon in the menu bar.
   Complete the normal login in the temporary browser window. Keep it open.
3. Within five minutes choose **Finish Sign-In**. The helper closes the
   temporary browser and checks the login. Mysterium checks that Playwright
   can restore it before replacing a previous session.
4. Choose a connection below and restart your AI client. Keep the menu bar
   app running. Try asking which sourcebooks you can access.

**Session saved** means a locally valid session is present. **Verify Session**
performs a read-only visit to D&D Beyond and reports the result. If it fails,
check your connection and try signing in again. Never give a password,
cookie, session file or HTTP token to a chat assistant.

## Connect an AI client

**stdio** works without a network listener. Use the menu to copy the
Codex / ChatGPT or Claude Desktop configuration for the current app path.
Merge the Mysterium entry into your client's settings, preserving other
servers. Replace an existing Docker entry for Mysterium if necessary. For
other stdio clients use the following command with no arguments, adjusting
the path if you moved the app.

```text
/Applications/Mysterium.app/Contents/MacOS/mysterium
```

**Streamable HTTP** is off by default. Enable it from the menu, then use
**Copy HTTP URL** and **Copy Bearer Token**. The default address is
`http://127.0.0.1:47831/mcp`. Configure your client's bearer token field or
its `Authorization` header using the Bearer scheme. The token is sensitive.
The app clears its clipboard copy after one minute if it is still current.
Use **Rotate Bearer Token** if it was exposed.

The server accepts local clients only. It checks the Host header, rejects
unexpected browser origins, and authenticates every HTTP request.
Use a client compatible with the bundled SDK's session-based Streamable HTTP
protocol (through revision 2025-11-25). Do not expose the port through a
proxy or tunnel. Use **Change Port** if another program occupies the port.
Changing HTTP settings restarts the server. Reconnect after restarts,
successful sign-in or forgetting a session.

## Browser and account lifetime

- Up to 12 local connections or HTTP sessions share one account. Each stdio
  connection or HTTP session gets its own MCP capabilities, PDF handles,
  Playwright context and current page. Calls using one context run in order.
  HTTP sessions expire after an hour of inactivity.
- Tool discovery needs no browser. The first authenticated browser call
  opens headless Chromium on demand. A context closes after 60 seconds
  without browser work, even if its MCP connection stays open. The last
  context closing shuts down Chromium. To resume generic page reading after
  that, reopen the URL and start a new cursor. Sourcebook reads can resume
  using the original book, chapter and cursor.
- Only connect trusted apps. Local processes running as your user can
  access the stdio socket. All clients can read content available to your
  account, and an AI provider may receive returned data.
- The app stores an AES-GCM encrypted Playwright session at
  `~/.config/mysterium/desktop/session.v1.enc`. macOS Keychain holds its
  random encryption key and a separate HTTP token. The app passes secrets
  to the worker over private pipes. It never imports the Docker volume.
  **Forget Session** removes the encrypted file and disconnects clients.
  Use the D&D Beyond account controls to revoke a server-side login.

## Build and test

Build on Apple Silicon with Xcode command line tools, Node, Go and Make.
Run `make deps` and install the matching browser with
`npx playwright install chromium` if it is missing. Then run the desired
target from the project root.

| Target | Result |
| --- | --- |
| `make desktop-icons` | Render both macOS icon sets and a light and dark menu preview under `bin/artwork/` |
| `make desktop` | Build `bin/desktop/Mysterium.app` |
| `make desktop-test` | Build and check menu startup and shutdown, bundled Chromium and two stdio clients |
| `make desktop-dmg` | Run the package checks and create `bin/Mysterium.dmg` |
| `make test-core` | Run the cross-platform server tests, including synthetic concurrent stdio and HTTP clients |
| `make test` | Run the full non-live suite including Docker regression coverage |

The editable [SVG artwork](companion/artwork/) uses the same die and
download badge conventions as [Concordium](https://github.com/DavidJBianco/Concordium).
The build sets the installer icon on the local DMG and on the mounted
volume. File transfers can strip the Finder metadata from the DMG file.
The badge on the mounted volume travels inside the image.

The packager downloads and checks a pinned standalone Node archive on the
first build. Set `MYSTERIUM_NODE_ARCHIVE` to a cached copy of
`node-v24.24.0-darwin-arm64.tar.gz` for an offline build with dependencies
already installed. Build products stay under the ignored `bin/` directory.
Do not distribute this development image as a signed release.

The native smoke check substitutes a test key and a temporary home. It
does not access real Keychain entries or exercise interactive login.
See [live testing](LIVE_TESTING.md#desktop-preview-suite) for separate
opt-in account verification. Before distributing the preview, verify real
Keychain persistence across restarts, browser sign-in and both client
connections on a clean Mac.

The Swift shell provides OS credential storage and process management.
The TypeScript worker owns encrypted session storage, MCP and browser
lifetime. Windows and Linux still need native shells, credential providers,
platform-specific local IPC and packaging.
