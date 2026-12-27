**N.5 — runtime check.** Three strategies by project type:

| Project type | Strategy |
|---|---|
| `web` | Start the dev server (`devCommand`, else the manifest's script table: `dev`, then `start`, then `serve`), drive the browser, screenshot every changed route, read the screenshots back, stop the server |
| `mobile-android` | Invoke `pipeline:device-verify` (build, install, navigate, screenshot, read back; needs `adb` and one attached device, or `ANDROID_SERIAL` naming one) |
| `other` | Run `verifyCommand`, demand an artefact, read it |

Route mapping is best-effort and says so: map changed files to routes by the framework's convention, else report the mapping failed and check the entry route only. If no server command
resolves for a web project, or no strategy applies, read "No runtime
strategy" in `${CLAUDE_PLUGIN_ROOT}/docs/rare-paths.md`.
Real verification beyond the configured strategy is welcome — report it
as extra evidence, not the configured check.
It never reports verification it did not do. It records what the check
came to with `progress.sh evidence <feature> runtime
<passed|failed|skipped> ["<why>"]`: `skipped` where no strategy applied.
Extra verification never invents a command, on any project type.
<!-- end -->
