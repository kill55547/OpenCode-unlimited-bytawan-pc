# Changelog

All notable changes to `tawan opencode unlimited - PC` are documented here.

## [pc-1.0.0] - 2026-12-25

### Added

- Native Windows x64 / ARM64 installer for OpenCode CLI `1.19.5` and Unlimited Proxy engine `v1.5.2`.
- Two launch modes: Unlimited Proxy only (port `8080`) and Dual Gateway with the OpenRouter bridge (port `8085`).
- Built-in 9-model `tawan-unlimited` OpenCode configuration, default `deepseek-v4.1-flash-free`, compaction defaults, and automatic GLM model patch for the pinned CLI.
- PowerShell command launcher with menu, `--mode 1/2`, `-1/-2`, and direct CLI argument passthrough.
- Proxy manager with health checks, log rotation, background watchdog, and validated process handling.
- OpenRouter bridge with Python stdlib-only HTTP/1.1 SSE streaming, proxy egress probing, retries, CORS, and optional system-prompt override.
- `doctor` diagnostics and `doctor --fix` / `repair` self-healing for configs, wrappers, PATH, services, stale PID files, DB check/repair, and manifest verification.
- Transactional updates via `opencode update check|status|apply|skip` with installer SHA-256 verification, config/DB snapshots, version verification, and rollback.
- Backups: manual `backup-*`, pre-install `preinstall-*`, and update `update-*`, with `opencode backup list --all`, restore, and prune.
- SQLite maintenance through `opencode db info|checkpoint|repair|vacuum|prune` using Python's built-in `sqlite3`.
- Installer checksums for CLI (SHA-512), engine (SHA-256), config backup safety, and SHA-256 install manifest.
- Uninstaller that preserves user configs/data/backups by default and supports explicit `--purge`.

### Security

- Managed files are verified against `state\manifest.sha256`.
- Update installer downloads are accepted only when they match `install.ps1.sha256`.
- Existing configuration files are merged and retained; invalid files are backed up with an `.invalid-<timestamp>.bak` name before replacement.
