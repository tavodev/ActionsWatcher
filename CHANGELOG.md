# Changelog

[Español](CHANGELOG.es.md)

## Unreleased

### Version `2.0.0` (build `3`)

- Follow each change from pull request to production, with a notification when it is your turn to merge or deploy.
- New **Ahora** tab with only what needs action. The full list moved to **Historial**.
- Show the failing job, step, and log excerpt, and open Claude Code with that context.
- Detect runs that exceeded their time limit and Actions billing blocks.
- Ignore failures on deleted branches and closed pull requests. Active, canceled, and skipped runs no longer hide a failure.
- Report runs that finish between checks, during sleep, or while the app is closed.
- Start and recover without a network connection, keep the connected `gh` account, and reread an expired token.
- Successful runs are silent by default. The previous success setting is not carried over.
- Follow the light or dark appearance and the contrast setting of your Mac, or choose a light or dark theme in **Ajustes**. The fixed navy theme and the pointing-hand cursor are gone.
- Redesigned panel that adapts its height, groups related rows, and highlights one action at a time.
- Undo a dismissal, or restore it later from **Historial**.
- One summary for the panel and the menu bar icon, which no longer reports calm when a repository could not be read.
- **Ajustes** opens in its own window and includes repositories, notifications, and Claude Code.
- Jobs expand in place to show their steps, and rows have context menus.
- Show the Actions minutes left in your personal plan and when they renew.
- Keyboard shortcuts for tabs, search, refresh, settings, closing, and quitting.
- `scripts/install.sh` signs with a stable identity and installs in `~/Applications`.
- Fix paste and select all in text fields, incorrect durations for old runs, and CPU use with the panel closed.

### Version `1.0.0` (build `2`)

First local version of **ActionsWatcher**.

- Native menu bar app for macOS 14 and later, built with SwiftUI and AppKit.
- Connect with GitHub CLI or a personal access token stored in Keychain.
- Monitor active and recent workflow runs across up to 10 selected repositories.
- Search and filter runs, and open them from an interactive activity chart.
- Inspect jobs and steps with a progress ring, job map, step bars, and a step inspector.
- Respect macOS **Reduce Motion** and pause animations when the panel closes.
- Use a pointing-hand cursor for interactive controls and retain the text cursor in input fields.
- Navy and cream palette with distinct status colors.
- Failure and success notifications, configurable polling intervals, and launch at login.
- Conditional requests, pagination, tracking for long-running workflows, and backoff for errors and GitHub rate limits.
- Demo mode, build and packaging scripts, native preview rendering, and 24 core tests.
- Renamed Actions Bar to ActionsWatcher, retaining the existing preferences and Keychain identifiers.
