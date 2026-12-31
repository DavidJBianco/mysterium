# Mysterium for macOS

The desktop app supports Apple Silicon Macs running macOS 15 or later.
The app includes its own Node runtime, Playwright and matching Chromium.
No separate runtime or browser installation is necessary.

The amethyst die above an open book identifies the app. The disk image
adds a gold download badge. Mysterium opens a welcome window the first
time you run this version. Later launches start quietly in the menu bar
when Keychain allows access without prompting.
Choose **Open Mysterium…** from the book icon to manage connections.
The header shows the full version, including any alpha, beta or release candidate label.
**Show in Dock** adds a Dock icon while the app runs. Clicking it brings
the window forward.

## Install or update

Open `Mysterium.dmg` and drag **Mysterium** onto the **Applications** shortcut.
If updating, quit the running app first and choose **Replace** when Finder
asks. The app stores your settings and session outside the app bundle.
Eject the disk image once the copy finishes.

The app has an ad hoc signature and has not been notarized.
macOS may block a downloaded copy. For local development you can also run
`bin/desktop/Mysterium.app` directly. Copy your client configuration again
if you move the app after setup.

## First launch

1. Open **Mysterium** from Applications. Read the Keychain explanation and
   choose **Continue** to start the server. macOS may ask for your Mac
   password to protect the encryption key for your session. If you cancel,
   you can retry from this window. If **Session verified** appears after an
   update, you can skip to step 4.
2. Choose **Sign In…**. Mysterium prefers a signed Google Chrome installation
   in Applications or your home Applications folder. Choose **Open Chrome**,
   or **Use Bundled Browser** to use Chrome for Testing. When a suitable
   Chrome installation is unavailable, **Open Browser** uses the bundled
   copy automatically. It may show a testing notice or request its own
   Keychain access.
3. Complete login in the temporary window. Keep it open and choose
   **Finish Sign-In** in Mysterium within five minutes. The embedded helper closes
   the temporary browser and checks the login. Bundled Playwright verifies
   it before replacing a previous session.
4. Choose a connection below and restart your AI client. Keep the menu bar
   app running. Choose **Done** to close the window. Try asking your AI
   client which sourcebooks you can access.

Both sign-in options use a fresh temporary profile, separate from your
everyday browser. A local start page opens D&D Beyond once. If it stays
on screen, click **continue to D&D Beyond**. If the site itself stays
blank before you start typing, press **⌘R** in the browser. You can retry
with **Use Bundled Browser** if Chrome fails. Automated MCP calls always use
the bundled browser.

Opening Mysterium again brings the management window forward. Only one
copy runs per macOS user, even if you open a separate development build.
The first copy owns the server until you choose **Quit Mysterium**.
**Stop Server** leaves the menu and window available. Quit before switching
between builds. Hover over the status row to check the running app’s path.

## Session checks and recovery

When the app finds a saved session at launch, it starts serving MCP clients
immediately and checks the session in the background. This makes one
read-only visit to D&D Beyond in headless Chromium. The check closes its
own browser context immediately. Chromium and the Playwright worker exit
if no client needs them. Changing HTTP settings or reopening the window
won't repeat the check.
Choose **Settings → Verify Session** to check again at any time.

| Status | What to do |
| --- | --- |
| Checking session… | Wait for the result. |
| Session verified | Use your AI client. Choose **Sign Out…** to remove the local login. |
| Unable to verify | Check your connection and choose **Retry**. The saved session is intact. |
| Session expired or Sign-in required | Choose **Sign In…**, finish signing in, then reconnect your AI client. |

Mysterium doesn't poll D&D Beyond. If the session expires during use, the
app updates its status when a tool detects the failure. The tool returns
an MCP error with instructions to sign in again, reconnect and retry.
Other clients stay connected until a successful sign-in or sign-out
disconnects them. Never give a password, cookie, session file or HTTP token
to a chat assistant.

## Connect an AI client

**stdio** works without a network listener. Use the window or menu to copy the
Codex / ChatGPT or Claude Desktop configuration for the current app path.
Merge the Mysterium entry into your client's settings, preserving other
servers. Replace an existing Docker entry for Mysterium if necessary. For
other stdio clients use the following command with no arguments, adjusting
the path if you moved the app.

```text
/Applications/Mysterium.app/Contents/MacOS/mysterium
```

**Streamable HTTP** is off by default. Enable it from the window or menu, then use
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
Changing HTTP settings restarts the server. Reconnect after the server
restarts or you sign in or out.

## Browser and account lifetime

- Up to 12 local connections or HTTP sessions share one account. Each stdio
  connection or HTTP session gets its own MCP capabilities, PDF handles,
  Playwright context and current page. Calls using one context run in order.
  HTTP sessions expire after an hour of inactivity.
- Choose **Browser Idle Timeout** in Settings or the menu bar. Options are
  1, 5, 10 (default), 15, 30 and 60 minutes. Mysterium saves the selection
  on this Mac and applies it immediately to all clients. Shortening the
  timeout can close a page that has already been idle that long.
- Each client's timer starts when its last browser request finishes. Tool
  discovery and chat messages don't reset it. The last context closing
  shuts down Chromium and the Playwright worker. The MCP server stays
  connected and starts a fresh worker on the next browser request.
  To resume generic page reading after a timeout, reopen the URL and
  start a new cursor. Sourcebook reads can resume using the original
  book, chapter and cursor.
- Only connect trusted apps. Local processes running as your user can
  access the stdio socket. All clients can read content available to your
  account, and an AI provider may receive returned data.
- The app stores an AES-GCM encrypted Playwright session at
  `~/.config/mysterium/desktop/session.v1.enc`. macOS Keychain holds its
  random encryption key and a separate HTTP token. The app passes secrets
  to the worker over private pipes. The desktop session stays separate from any earlier installation.
  Confirming **Sign Out…** removes the encrypted file and disconnects clients.
  It leaves your regular browser session alone.
  Use the D&D Beyond account controls to revoke a server-side login.

## Build and test

Build on Apple Silicon with Xcode command line tools, Node, Go and Make.
Run `make deps` and install the matching browser with
`npx playwright install chromium` if it is missing. Then run the desired
target from the project root. Only the disk image target also needs `uv`.
It installs the locked Finder metadata tools into a build cache under
`bin/` on first use. These tools do not ship with the app.

| Target | Result |
| --- | --- |
| `make desktop-icons` | Render both macOS icon sets and a light and dark menu preview under `bin/artwork/` |
| `make desktop` | Build `bin/desktop/Mysterium.app` |
| `make test-desktop-helper` | Check Go formatting, test and vet the embedded sign-in helper and stdio relay |
| `make desktop-test` | Build and check menu startup and shutdown, bundled Chromium and two stdio clients |
| `make desktop-dmg` | Build and test `bin/Mysterium.dmg` and write `bin/Mysterium.dmg.sha256` |
| `make test` | Run offline host, MCP and browser tests including concurrent stdio and HTTP clients |

The editable [SVG artwork](companion/artwork/) uses the same die and
download badge conventions as [Concordium](https://github.com/DavidJBianco/Concordium).
The build sets the installer icon on the local DMG and on the mounted
volume. File transfers can strip the Finder metadata from the DMG file.
The badge on the mounted volume travels inside the image.

The image includes a Retina background and saved Finder icon positions.
`bin/artwork/Mysterium-installer-preview.png` is a design rendering.
After any layout change, eject old copies, open the finished DMG in Finder
and check that the title, arrow, large icons and both lines of first-launch
instructions are visible without scrolling. Finder can ignore incomplete
view settings even when the background file itself opens successfully.

The build mounts the compressed image read-only, checks its layout, verifies
the app signature and simulates installing and replacing the bundle in a
temporary Applications folder. After ejecting the image, the installer test
launches the copied app's actual executable with isolated preferences and a
temporary home. It requires a visible welcome window and menu icon without
accessing Keychain or starting login. It then runs the menu,
Chromium, stdio and loopback HTTP checks against the copied bundle.
Verify the local checksum with `(cd bin && shasum -a 256 -c Mysterium.dmg.sha256)`.

The packager downloads and checks a pinned standalone Node archive on the
first build. Set `MYSTERIUM_NODE_ARCHIVE` to a cached copy of
`node-v24.24.0-darwin-arm64.tar.gz` for an offline build with dependencies
already installed. Build products stay under the ignored `bin/` directory.
Release builds include a checksum. An ad hoc signature does not establish developer identity.

The native smoke check uses a test key, isolated preferences and a temporary
home. It checks welcome and quiet launches, reopening from a separate copy,
and the single-instance lock while the server is stopped. It renders the
Keychain explanation and setup view at `bin/artwork/Mysterium-keychain.png`
and `bin/artwork/Mysterium-welcome.png`. It does not access real Keychain
entries or exercise interactive login.
See [live testing](LIVE_TESTING.md#desktop-release-suite) for separate
opt-in account verification. Before releasing, verify real
Keychain persistence across restarts, browser sign-in and both client
connections on a clean Mac.

The Swift shell provides OS credential storage and process management.
The Node server manages MCP connections and starts a separate Playwright
worker over a private pipe. The worker handles sign-in and browser operations.
Windows and Linux still need native shells, credential providers,
platform-specific local IPC and packaging. A possible future optimization
is to move connection management into Go so Node can also exit while idle.
