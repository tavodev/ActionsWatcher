# ActionsWatcher development guide

[Español](DEVELOPMENT.es.md)

Swift Package Manager organizes the project into three targets, `ActionsWatcher`, `ActionsWatcherCore`, and `ActionsWatcherCoreTests`. The app uses frameworks from the macOS SDK.

## Build and run

Install the tools listed in the README, then run these commands from the repository root. [Build requirements](../README.md#build-and-launch)

```sh
./scripts/build-app.sh
open build/ActionsWatcher.app
```

`build-app.sh` builds in release mode, assembles the app bundle, generates the icon from code, and signs the bundle. For a debug bundle, run `CONFIGURATION=debug ./scripts/build-app.sh`. Open `Package.swift` to work in Xcode and use the script to produce the `.app` bundle.

`scripts/swift-local.sh` keeps SwiftPM caches and configuration in `.build/`. It disables SwiftPM's build sandbox so the compiler can run in environments that already impose a sandbox. This setting applies to the build process.

Git excludes `.build/`, `.swiftpm/`, `build/`, and `artifacts/`. The script builds for the host Mac's architecture and signs ad hoc by default. Use `SIGN_IDENTITY` to select another signing identity. `install.sh` also reads it from the untracked `.signing-identity` file, verifies the signature, and replaces the copy in `~/Applications`. To distribute a binary signed with Developer ID, enable Hardened Runtime, include a secure timestamp, and notarize the app. [Apple's macOS notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

Include the copyright notice and license text when distributing copies of the project. [MIT License](../LICENSE)

## Architecture

| Component | Responsibility |
| --- | --- |
| `ActionsWatcherApp.swift` | App lifecycle, `NSStatusItem`, popover, menu and shortcuts, notifications, and native preview rendering |
| `MonitorEngine.swift` | Session, polling cycle, retries, failure investigation, and events |
| `MonitorSummary.swift` | The single summary shown by the panel title and the menu bar icon, and Spanish plurals |
| `ActionsAllowance.swift` | Included Actions usage left this month, from the plan and the billing report |
| `MonitorLedger.swift` | Persistent memory of processed runs, open failures, and dismissals |
| `Attention.swift` | Rules for what counts as an open failure |
| `ReleaseTrain.swift` | Stages of a change from pull request to production |
| `RunDiagnosis.swift`, `LogExcerpt.swift` | Cause of a failure and its log excerpt |
| `ClaudeHandoff.swift` | Prompt and link for Claude Code |
| `MonitorStore.swift` | UI state, preferences, polling timer, and network changes |
| `Notifier.swift` | macOS notifications and their actions |
| `RootView.swift`, `DashboardView.swift` | Panel screens, header, **Ahora**, and **Historial** |
| `InboxRows.swift` | Failure, release, and run rows with their context menus |
| `Components.swift` | Buttons, grouped rows, notices, and the scroll view that fits its content |
| `SettingsWindow.swift`, `SettingsView.swift` | Settings window and its panes |
| `RepositoriesView.swift`, `OnboardingView.swift` | Repository picker and first connection |
| `Credentials.swift` | GitHub CLI token retrieval and personal access token storage in Keychain |
| `GitHubClient.swift` | GET requests to GitHub, in-memory ETag caching, pagination, and rate limits |
| `Models.swift` | Run states, workflow roles, repository validation, and sorting |
| `WorkflowProgress.swift` | Progress counts, job priority, and commit hash abbreviation |
| `ProgressVisuals.swift` | Status icons, stage track, step segments, and recent activity strip |
| `RunDetailView.swift` | Cause of the failure and expandable job list |
| `Theme.swift` | Adaptive colors, sizes, and time formats |

The engine and the HTTP client are Swift actors, and UI state is isolated to the main actor. The engine returns a snapshot per cycle with the state to show and the events to announce. The interface makes no monitoring decisions.

The app polls up to three repositories at a time. For each one, it fetches the 100 most recent runs and the 40 most recently updated pull requests. Every tenth cycle it also looks for older active runs and refreshes the workflow list, the default branch, and unresolved failures that left the list. Unchanged responses return 304 and reuse the decoded value.

Billing is read apart from the cycle, every 10 minutes, or on a manual refresh if the last read is over a minute old. Its errors never affect the connection state. GitHub does not expose the included allowance, so `ActionsAllowance.includedByPlan` copies it from the documentation and must be updated if GitHub changes it.

A failed cycle retries after 30 seconds at the default interval and doubles up to 5 minutes. Manual refresh, wake, and network recovery skip that wait, but never a GitHub rate limit. A 401 rereads the token once before asking the user to act. The app never stops `gh auth token` early because interrupting a token renewal can lose the stored session.

Logs come from the step log endpoint, which redirects to temporary storage on another host. `RedirectGuard` removes the token from any redirect that leaves the API origin. If `LogExcerpt` does not recognize a cause, it shows the last lines and does not guess. To support another tool, add a rule and a test with a sample of its output.

The app fetches paginated jobs for the run attempt when you open or refresh a run. The list shows failed, active, and waiting jobs first, in that order, and groups canceled and skipped jobs at the end.

Activity animations use `TimelineView` and pause when the popover closes. The macOS **Reduce Motion** setting disables continuous motion and animated transitions.

The panel is 380 points wide and grows with its content up to 600 points. It uses five system text styles, from `title3` to `caption`, a radius of 10 for groups and 6 for controls, and spacing of 4, 8, 12, or 16. Each screen has at most one prominent button. The popover sets its appearance from the app because, by default, it copies the menu bar, which can be dark in light mode. It also paints an opaque background so text stays readable over any window.

## Local data and bundle identity

**ActionsWatcher** is the product, executable, and package name. The app keeps the original `dev.tavodev.actions-bar` identifier in `Info.plist` and in its Keychain service so existing installs retain their preferences and stored credentials. Changes to these identifiers require a data migration.

Preferences store selected repositories, the account name, the connection mode, the polling interval, the theme, notification options, and clone folders. The ledger is a JSON file with mode `0600` in `~/Library/Application Support/ActionsWatcher/`. It never contains logs or tokens. Personal access tokens are stored in Keychain. Tokens retrieved from GitHub CLI and cached API responses are held in memory. Disconnecting from ActionsWatcher leaves the GitHub CLI session active.

## Validation

```sh
./scripts/swift-local.sh test
./scripts/build-app.sh
codesign --verify --strict build/ActionsWatcher.app
plutil -lint build/ActionsWatcher.app/Contents/Info.plist
git diff --check
```

The tests use mocked HTTP responses and cover progress, states, sorting, completion tracking, workflow retries, pagination, and rate limits. The manual checks below cover the interface and connection to a real account.

With the bundle built and an active macOS desktop session, generate screenshots using sample data.

```sh
build/ActionsWatcher.app/Contents/MacOS/ActionsWatcher --preview artifacts/previews
```

The panel previews are `dashboard`, `undo`, `history`, `history-dismissed`, `calm`, `detail`, `detail-failure`, `detail-waiting`, `setup-repositories`, and `onboarding`. The settings previews are `settings-general`, `settings-repositories`, `settings-notifications`, and `settings-claude`. Each one has a dark `.png` and a `-light.png` version. AppKit renders the native controls and needs access to macOS graphics services even when the build itself succeeds in a sandbox.

The command also captures three pairs of activity indicator frames. Compare them with Python 3.

```sh
python3 - <<'PY'
from pathlib import Path

for name, expected_equal in [
    ("motion", False),
    ("reduced-motion", True),
    ("paused-motion", True),
]:
    first = Path(f"artifacts/previews/{name}-1.png").read_bytes()
    second = Path(f"artifacts/previews/{name}-2.png").read_bytes()
    assert (first == second) == expected_equal, name
    print(f"{name}: OK")
PY
```

For manual validation, connect to GitHub and select repositories. Open a run, expand its jobs, dismiss a failure and undo it, try the shortcuts, open Settings, and verify a completion notification. Switch macOS between light and dark with the panel open. Repeat the animation and navigation checks with macOS **Reduce Motion** enabled.
