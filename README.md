# ActionsWatcher

[Español](README.es.md)

ActionsWatcher is a native macOS menu bar app for monitoring GitHub Actions. It uses SwiftUI and AppKit and connects directly to GitHub without third-party packages or intermediary services.

It follows each change from pull request to production and stays quiet until something breaks or it is your turn to act. When a run fails, it shows the error from the log and can open Claude Code in your local clone with the context already written.

## Build and launch

The app runs on **macOS 14 or later**. To build it, you need **Swift 6** and the **macOS 15 SDK or later**, available with Xcode 16, its Command Line Tools, or a newer version compatible with your Mac. [Xcode system requirements](https://developer.apple.com/xcode/system-requirements/)

From the repository root, build and launch the app.

```sh
./scripts/run.sh
```

To explore sample data without connecting to GitHub, quit any running instance of ActionsWatcher and launch demo mode.

```sh
./scripts/run.sh --demo
```

The script creates `build/ActionsWatcher.app` and replaces any running copy. The app appears in the menu bar. The script builds for your Mac's architecture and signs the bundle ad hoc for local use.

For daily use, install a signed copy in `~/Applications`.

```sh
security find-identity -v -p codesigning   # copy the hash of your own identity
echo YOUR_IDENTITY_HASH > .signing-identity   # not tracked by Git
./scripts/install.sh
```

Run `./scripts/install.sh` again to update. A stable identity lets macOS keep the notification permission and Keychain access between versions. Without `.signing-identity`, the script signs ad hoc.

## Connect to GitHub

The app interface is in Spanish. This guide uses the labels shown in the app so you can find each control.

Click **Usar mi sesión de GitHub CLI** to use an existing GitHub CLI session. ActionsWatcher looks for `gh` in standard Homebrew locations and keeps the token in memory during the session. The app remembers which account you connected and keeps using it after `gh auth switch`. To sign in to GitHub CLI, run `gh auth login --hostname github.com`. You can also connect with a personal access token.

1. Click **Conectar con un token personal**, then **Crear token** to create a fine-grained personal access token.
2. Select a resource owner and the repositories you want to monitor.
3. Set **Actions**, **Checks**, **Contents**, and **Pull requests** to **Read-only**. GitHub already includes read access to **Metadata**. Only **Actions** is required. Without the others, the app cannot recognize timeouts and billing blocks, check deleted branches, or follow pull requests. To see your remaining Actions minutes, also set the account permission **Plan** to **Read-only**.
4. Paste the token into the app, click **Conectar**, and select the repositories to monitor.

A fine-grained token has one resource owner. For private organization repositories, GitHub may require SSO during token creation and the organization may require approval. ActionsWatcher connects to `github.com`. [GitHub personal access tokens](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens) · [SSO authorization](https://docs.github.com/en/enterprise-cloud@latest/authentication/authenticating-with-single-sign-on/authorizing-a-personal-access-token-for-use-with-single-sign-on)

## Daily use

The **Ahora** (Now) tab answers one question: do I need to do something?

- **Requiere atención** lists what is broken now, with the cause in up to three lines. **Arreglar con Claude** opens Claude Code. Click the row to see the log excerpt and the jobs. **Descartar** hides that attempt, and a new failure appears again.
- **Te toca** lists changes that wait for you: a pull request ready to merge, one with conflicts, or a merged release ready to deploy. **Ocultar** hides one until it moves forward.
- **En curso** shows changes that advance on their own and the remaining active runs.
- **Recién publicado** shows releases that reached production in the last 6 hours.

After you hide something, **Deshacer** (Undo) stays visible for 8 seconds. Later, use **Recuperar** (Restore) in **Historial**.

The **Historial** (History) tab keeps the full list with search and filters. Open any run to see its jobs, and expand a job to see its steps. Right-click a row for more actions, such as copying its link.

The panel title and the menu bar icon show the same summary, by priority: failures, sign-in or connection trouble, changes that wait for you, and running work. The menu bar counts only releases among the changes that wait for you. Running work and connection trouble never hide a failure. If a repository could not be read, the app does not claim that everything is fine.

### Remaining Actions minutes

The bottom of **Ahora** shows how many included minutes your personal account has left this month and when they renew. It turns orange at 10% and red at zero. Click it to open billing on GitHub.

GitHub grants the allowance in dollars, and its API reports only usage. The app subtracts that usage from the documented allowance of your plan, $12 for Free and $18 for Pro, and shows the result as standard Linux minutes. A Windows minute costs about 1.7 of them and a macOS minute about 10. Public repositories are not counted. The figure is an estimate, it does not cover organizations, and it is hidden for other plans. [GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions)

With GitHub CLI, the token needs the `user` scope. If the minutes do not appear, run this command and reopen the app.

```sh
gh auth refresh -h github.com -s user
```

### Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘1`, `⌘2` | Show **Ahora** or **Historial** |
| `⌘F` | Search in **Historial** |
| `⌘R` | Refresh now |
| `⌘,` | Open **Ajustes** (Settings) |
| `Esc` | Go back from a run |
| `⌘W`, `⌘Q` | Close the window or quit |

### What counts as a failure

- The latest result of each workflow and branch counts. Canceled and skipped runs do not hide an earlier failure.
- A run that GitHub stopped for exceeding its time limit counts as a failure, although GitHub reports it as canceled.
- Failures on deleted branches or closed pull requests are ignored. Failed deployments never expire.
- When GitHub blocks Actions over payments or the spending limit, you see one notice instead of one per run.

### Release tracking

The app reads each workflow's role from its name and file. A name with `deploy` and `staging`, `preview`, or `dev` is staging. A name with `deploy` and `prod`, or just `deploy`, is production. Everything else is a check. It links runs to a pull request through its head and merge commits, and it needs no configuration. Pull requests that target the default branch are treated as releases.

### Fix with Claude

The button opens a `claude-cli://` link with the repository, commit, job, step, and log excerpt. **Nothing is sent until you press Enter in Claude.** The text marks log content as data, not instructions. Claude opens the clone where you last used it. If it cannot find one, choose the folder in **Ajustes → Claude Code**. The link does not change branches. [Claude Code deep links](https://code.claude.com/docs/en/deep-links)

### Notifications

By default you get a notification when something fails or hangs, when a release waits for you, and when one reaches production. Successful runs are silent. Runs that finish between two checks, during sleep, or while the app is closed are also reported, and more than three at once are grouped. The first time you add a repository, its history is silent.

The app polls every 15, 30, 60, or 120 seconds, and at least every 10 seconds while something runs. If the network fails, it retries on its own.

ActionsWatcher monitors GitHub Actions runs. For a deployment that continues after its workflow finishes, check the deployment provider for its status.

## Data and credentials

ActionsWatcher makes read-only requests directly to the GitHub API and has no analytics. It saves manually entered tokens in macOS Keychain and keeps tokens obtained from GitHub CLI in memory. Local preferences store the selected repositories, account name, connection mode, polling interval, theme, notification options, and clone folders. `~/Library/Application Support/ActionsWatcher/ledger.json` remembers which runs were already processed, including titles and branch names. Only your user can read it. Logs stay in memory. The context of a failure leaves the app only when you open Claude or copy it, and in the notification text if you keep that option on.

Click **Desconectar** (Disconnect) to remove the token stored by ActionsWatcher, its local memory, and the repository selection. You can continue using your GitHub CLI session.

## Appearance

By default, ActionsWatcher follows the light or dark appearance of your Mac. To always use one, choose **Claro** (Light) or **Oscuro** (Dark) in **Ajustes → General → Tema**. It also follows the macOS **Increase Contrast** setting. Backgrounds and text use neutral tones.

| Use | Light | Dark |
| --- | --- | --- |
| Accent | `#22396F` | `#FCF1D0` |
| Success | `#1F7A3A` | `#6FD58A` |
| Waiting | `#8F5400` | `#FFB454` |
| Failure | `#BF2C27` | `#FF8078` |

Status icons and labels accompany the colors. Controls have accessibility labels.

## Development and validation

```sh
./scripts/swift-local.sh test
./scripts/build-app.sh
codesign --verify --strict 'build/ActionsWatcher.app'
```

The core tests use mocked HTTP responses. See the development guide for the architecture, demo screenshots, and local validation steps. [Development guide](docs/DEVELOPMENT.md) · [Changelog](CHANGELOG.md)

## Repository layout

| Path | Contents |
| --- | --- |
| `Sources/ActionsWatcherCore` | Monitoring engine, HTTP client, and rules |
| `Sources/ActionsWatcher` | Interface, menu bar, settings, Keychain, and notifications |
| `Tests/ActionsWatcherCoreTests` | HTTP client and monitoring tests |
| `scripts` | Build, packaging, and installation scripts and icon generation |
| `Resources` | macOS bundle metadata |
| `docs` | Development and validation notes |

## License

ActionsWatcher is available under the MIT License. [License text](LICENSE)
