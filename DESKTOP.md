# Mysterium for macOS

The desktop app supports Apple Silicon Macs running macOS 15 or later.
The app includes its own Node runtime, Playwright and matching Chromium.
No separate runtime or browser installation is necessary.

The amethyst die above an open book identifies the app. The disk image
adds a gold download badge. Mysterium shows the Keychain explanation during
initial setup. After you choose **Continue**, later launches start quietly
in the menu bar when Keychain allows access without prompting.
Choose **Show Mysterium** from the book icon to open Overview. It reports
the local server, D&D Beyond session and AI client connections separately.
Zero connections is normal between sessions. This count cannot tell you
which clients have saved a configuration.

Click the menu bar icon to see these live statuses without opening Overview.
Sign-in, **Finish Sign-In** and **Retry Verification** appear when needed.
**Quick Actions** includes verification and sign-out for a saved session,
configuration copies, local HTTP controls, **Show in Dock** and **Start Server**
or **Stop Server…**. Signing out and stopping the server require confirmation.
During initial setup, use **Show Mysterium** to review the Keychain explanation
before accessing settings or client configuration.

With the menu open, move with ↑ and ↓ or Tab and Shift-Tab. Press Return or
Space to choose an action. Press → on **Quick Actions** to open it. Press ←
or Escape to return, then Escape to dismiss the menu. Clicking outside closes
it. ⌘, opens Settings and ⌘Q quits Mysterium.

Use the sidebar to open **Overview** (⌘1), **Settings** (⌘2 or ⌘,),
**AI Clients** (⌘3) or **Help** (⌘4). In a narrow window, the navigation
menu beside the page title replaces the sidebar. Press Escape on a
secondary page to return to Overview.

Choose **System Default**, **Light** or **Dark** appearance in Settings.
Expand **Advanced** for idle timeout and local HTTP. Help covers setup,
troubleshooting and the running copy. **About Mysterium** in Help and
the menu bar shows the version, build and bundled license.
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
2. Choose **Sign In to D&D Beyond…**. Mysterium prefers a signed Google Chrome installation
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
   app running. Close the window with ⌘W. Try asking your AI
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
Choose **Stop Server** and confirm to disconnect AI clients and close their
browsers. The menu, window and saved sign-in remain available. Choose
**Start Server** to resume. Quit before switching
between builds. Check **Help → Technical details → Running copy** for the app path.
Finish the account step before stopping the server or changing HTTP settings.

## Session checks and recovery

When the app finds a saved session at launch, it starts serving MCP clients
immediately and checks the session in the background. This makes one
read-only visit to D&D Beyond in headless Chromium. The check closes its
own browser context immediately. Chromium and the Playwright worker exit
if no client needs them. Changing HTTP settings or reopening the window
won't repeat the check.
Choose **Overview → Verify Session** to check again at any time.

| Status | What to do |
| --- | --- |
| Checking session… | Wait for the result. |
| Session verified | Use your AI client. Choose **Sign Out…** to remove the local login. |
| Unable to verify | Check your connection and choose **Retry Verification**. The saved session is intact. |
| Session expired or Sign-in required | Choose **Sign In to D&D Beyond…**, finish signing in, then reconnect your AI client. |

Mysterium doesn't poll D&D Beyond. If the session expires during use, the
app updates its status when a tool detects the failure. The tool returns
an MCP error with instructions to sign in again, reconnect and retry.
Cancelling sign-in or failing verification leaves connected clients alone.
When the app is ready to save a verified replacement or remove the login,
it disconnects all readers and blocks new connections during the change.
Reconnect afterward, even if writing the change failed. Never give a
password, cookie, session file or HTTP token to a chat assistant.

## Connect an AI client

**stdio** works without a network listener. Opening **AI Clients** or
selecting a client checks its local settings without writing. Select Codex
for shared ChatGPT desktop settings. For Claude Code, use **Choose Project…**.
Refresh after editing settings outside Mysterium. The action depends on
the selected client's current `mysterium` entry.

- **Not configured** — Choose **Configure Automatically…**, check the file,
  scope and command, then confirm **Configure** to add the entry.
- **Needs updating** — Choose **Review Changes…** and **Review Replacement…**.
  Confirm **Replace** only if you want to replace all options under this key.
- **Configured** — Choose **Review Removal…** and confirm **Remove** to
  delete only the matching entry.

Cancel leaves the file unchanged. If settings change before review, Mysterium
updates the status and asks you to check it again. Changes during confirmation
also block the write. Claude Code uses the project's `.mcp.json`, which may
be shared through source control. Restart the client after edits.

Before changing an existing file, setup saves a private copy under
`~/.config/mysterium/desktop/client-backups/`. Backups may contain other
clients' secrets. Keep them private and delete unneeded copies. If settings
change during review, inspect them again. Recover individual entries without
overwriting newer edits. If a Claude settings file is empty, inspect and
back it up privately. If you intended to start with an empty configuration,
save `{}` in that file and run setup again.

In **AI Clients → Manual setup**, copy the file path and generated settings
for the selected client. **Quick Actions** also offers Codex and Claude Desktop
configurations. Use the test question after restarting your client.
Merge the Mysterium entry into your client's settings, preserving other
servers. Replace an existing Docker entry for Mysterium if necessary. For
other stdio clients use the following command with no arguments, adjusting
the path if you moved the app.

```text
/Applications/Mysterium.app/Contents/MacOS/mysterium
```

**Streamable HTTP** is off by default. Configure it manually. Setup never
writes your Keychain token into client settings. Turn on **Allow local HTTP connections** in **Settings → Advanced**, then use
**Copy URL** and **Copy Token**. The menu also offers these under **Quick Actions**. The default address is
`http://127.0.0.1:47831/mcp`. Configure your client's bearer token field or
its `Authorization` header using the Bearer scheme. The token is sensitive.
The app clears its clipboard copy after one minute if it is still current.
Use **Rotate Bearer Token** if it was exposed.

The server accepts local clients only. It checks the Host header, rejects
unexpected browser origins, and authenticates every HTTP request.
Use a client compatible with the bundled SDK's session-based Streamable HTTP
protocol (through revision 2025-11-25). Automatic negotiation can fall back
to this protocol. Clients pinned to stateless HTTP must use stdio or enable
session-based HTTP instead. Do not expose the port through a
proxy or tunnel. Use **Change Port** if another program occupies the port.
Changing HTTP settings restarts the server. Reconnect after the server
restarts or you sign in or out.

## Browser and account lifetime

- Up to 12 local connections or HTTP sessions share one account. Each stdio
  connection or HTTP session gets its own MCP capabilities, PDF handles,
  Playwright context and current page. Calls using one context run in order.
  Established stdio clients can stay connected indefinitely. HTTP sessions
  expire one hour after the last active call finishes.
- Send the first MCP message within 10 seconds. Keep each input message at
  or below 1 MiB. The server admits up to 64 simultaneous requests across
  all clients. The browser also limits unfinished tool calls to 64, including
  cancelled work that is still running. If a request was refused as busy,
  wait a few seconds before retrying. Check the outcome of any interrupted
  write before trying again. Read replies promptly, especially large PDF
  results. A stdio connection closes if its output queue exceeds 64 MiB or
  a write stalls for 30 seconds.
- Choose **Settings → Advanced → Browser Idle Timeout**. Options are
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

Build on Apple Silicon with Xcode command line tools including SwiftPM,
Node.js 24 or 22.13+ on the 22.x line, Go and Make. Include development
dependencies. The npm lock pins all four Artificium packages to
[GitHub Release assets](https://github.com/DavidJBianco/Artificium/releases).
Both SwiftPM menu targets require the `ArtificiumDesktop` and `ArtificiumUI`
products from `node_modules/artificium-desktop`. The app bundle includes
the native library’s MIT license.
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
| `make desktop-test` | Check menu startup, its server and Go relay, browser launch, shutdown and socket recovery |
| `make desktop-dmg` | Build and test `bin/Mysterium.dmg` and write `bin/Mysterium.dmg.sha256` |
| `make test` | Run offline host, MCP and browser tests including concurrent stdio and HTTP clients |
| `make test-compat` | Build and test desktop transport and client configuration without launching Chromium |
| `make test-clean-install` | Fetch locked dependencies with strict engine checks and an empty npm cache in a temporary directory, then run `test-compat` |
| `make test-stress` | Repeat browser recovery, cancellation, slow-reader and mixed-client load tests locally |
| `make test-upgrade PREVIOUS_DMG=/path/to/Mysterium.dmg` | Replace an earlier installation with the current build in a disposable folder |
| `make test-rollback PREVIOUS_DMG=/path/to/Mysterium.dmg` | Exercise the same upgrade, then restore and retest the previous bundle |

The local transition targets execute code from the supplied image. Use a
trusted earlier Mysterium build with the offline `--check-startup` probe
and its matching `Mysterium.dmg.sha256` alongside it. Save both outside
the build output directory. The tests verify the checksum, copy and eject
the image, and launch each installed menu with an empty temporary home.
The current native test harness uses a substitute Keychain to check saved
preferences and supervise each bundle's worker. A legacy MCP client uses
the same disposable stdio registration to verify the relay, tool list and
both viewers at each step. The tests leave the installed app in
`/Applications` and real client settings alone.

The stress target runs three passes. Each pass includes 20 rounds of 12
concurrent readers sharing stdio and HTTP. It checks reader cleanup and
stale PDF access after each account change. Memory samples cover the test
clients and server together and are diagnostic only.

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
and `bin/artwork/Mysterium-welcome.png`. It also exercises appearance
persistence, keyboard navigation, review and cancellation,
busy account safeguards, client settings and recovery. Window renders can
include the app path. Use a disposable install for review. Set
`MYSTERIUM_TEST_MENU_PREVIEW=1` only when running `bin/menu-check` locally
to capture the harness’s own menu and windows. Use
`MYSTERIUM_TEST_AX=1` on an unlocked desktop for the separate interactive
accessibility checks for Overview, client selection, review, Settings and About.
These checks press the sidebar, client selector, review and stop controls
through the test process’s own accessibility tree. They also exercise appearance,
the local HTTP switch, manual setup copies to a private pasteboard, Help and the license sheet. The normal check exercises
shortcuts at 848 and 390 points, menu actions, stop confirmation and cancellation. The harness exports path-bearing
previews only for an opted-in copy under `/private/tmp/`. It does not access real Keychain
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
