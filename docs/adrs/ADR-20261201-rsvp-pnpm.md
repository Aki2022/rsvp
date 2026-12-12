---
id: ADR-20261201-rsvp-pnpm
status: superseded
scope: development
created_at: 2026-12-01
updated_at: 2026-12-13
source_workstreams: []
source_issues: []
related_specs: []
related_guides: [GUIDE-rsvp-clipboard]
supersedes: ""
superseded_by: "ADR-20261213-rsvp-retire-raycast-standalone-app"
---

# Decision: Use pnpm instead of npm for the RSVP Clipboard project

## Context

The project owner decided on 2026-11-27 to use pnpm as the one package manager on their development machine, and approved moving this project. The project is small: one dependency (`@raycast/api`), no CI workflow, no branch protection, and no published package. It was installed with npm (`package-lock.json`, `npm ci` in `mise.toml`, `npm run` in two script hooks and in the docs). [ADR-20260927-raycast-extension-speed-preferences](ADR-20260927-raycast-extension-speed-preferences.md) still says `npm install` and `npm run dev`; it is a historical record and was not edited.

Before changing anything, the npm build and the pnpm build were compared in a scratch copy of the same commit (isolated home directory, empty npmrc files, public registry only, no tokens; Node 22.23.2, npm 10.9.8, pnpm 10.34.9). The results that shaped this decision:

- `pnpm import` of `package-lock.json` resolved 104 packages, all of which are in the npm lockfile. npm's lockfile has four more: `@types/node`, `@types/react`, `csstype`, and `undici-types`. They are type declarations only; `@raycast/api` lists the first two both as dependencies and as optional peers, and pnpm treats a name that is an optional peer as a peer and does not install it. This project is JavaScript without a `tsconfig`, and the build does not need them.
- The frozen install, the test command, `build` and `dev` (the `predev` and `prebuild` hooks both run under pnpm) all finished with exit code 0, as they do under npm. The build output differs from npm's in three of 20 files: `package.json` (the edits below), the bundled command (the one message string changed below), and its source map. The signed reader app is byte-identical.
- Only `esbuild` has an install script (`postinstall`). `pnpm-lock.yaml` does not record install scripts (no `requiresBuild`), so this was found by reading the installed packages. npm ran that script, which replaces esbuild's JavaScript launcher with a 10 MB native executable. pnpm 10 skips it with a warning; the launcher runs the same binary, and `ray build` passes either way.

## Decision

- Use pnpm **10.34.9**, pinned in both `package.json` (`packageManager`) and `mise.toml` (`[tools]`). Reasons: it is the pnpm that `mise` already installs on the owner's machine, so `mise run setup` needs no download; pnpm 10 treats a skipped dependency install script as a warning, which keeps the esbuild decision below explicit and visible; and `packageManager` makes any other pnpm 10 on the `PATH` switch to this version (checked with the system pnpm 10.34.5). A newer major (pnpm 11) was not tried: it needs its own check of the install-script settings, and nothing in this project needs it.
- `pnpm-lock.yaml`, made by `pnpm import` from the npm lockfile, is the only lockfile. `package-lock.json` is deleted in the same change, so two lockfiles never exist.
- `pnpm-workspace.yaml` lists `esbuild` under `ignoredBuiltDependencies`: its install script is not run, on purpose. Without the entry, pnpm 10 prints "Ignored build scripts: esbuild" at every install (checked).
- `predev` and `prebuild` call `pnpm run build:reader`. The mise tasks call `pnpm install --frozen-lockfile` and `pnpm test`. The launcher's "rebuild" toast says `pnpm run dev`.
- `tests/package-manager.test.js`, part of `pnpm test`, keeps this true: `packageManager` is an exact `pnpm@x.y.z`; `mise.toml` declares the same version; `pnpm-lock.yaml` is the only lockfile; no package script or mise task calls `npm`, `npx`, or `yarn`; and every installed dependency with an install script is listed as ignored or allowed. Each rule was checked by breaking its target and seeing the test fail.
- Docs and the two active issues' `verify:` lines use pnpm. Flags for `ray` are written without `--`: pnpm passes a literal `--` to the script (checked; npm drops it), and `ray build` then stops with "Unexpected arguments" (checked), so `pnpm run build -- --non-interactive` is not the pnpm spelling of the npm command.

## Alternatives Considered

- Stay on npm: the owner wants one package manager; this project is the easiest one to move.
- Keep `package-lock.json` as well: two lockfiles resolve differently and nothing checks both. Rejected.
- Allow esbuild's install script (`onlyBuiltDependencies`): it only swaps a launcher for the binary it launches. Running dependency code at install for a start-up optimization is not worth it here. Switching later is one line in `pnpm-workspace.yaml`.
- Pin the version only in `mise.toml`, or only in `packageManager`: the first does not reach people who do not use mise, and the second does not make `mise run` use it. Both are kept equal, and a test fails when they differ.
- pnpm 11: see Decision.

## Consequences

### Positive

- A second checkout or worktree no longer needs a full copy of `node_modules`: pnpm links into a shared store. Measured here: `node_modules` is 47,636 KB with pnpm against 52,360 KB with npm (logical size), and the 67,712 KB store is shared across projects. The cost of a second checkout in this project was not measured.
- One tool and one lockfile on the machine.

### Negative or Follow-up

- `pnpm install` does not remove a `node_modules` that npm made. In each existing checkout, delete `node_modules` first, then run `pnpm install --frozen-lockfile`; otherwise the old npm layout stays beside the new one and the size doubles.
- The four type-only packages above are no longer installed. If TypeScript sources are added later, declare `@types/node` and `@types/react` as dependencies.
- `ray lint` was not run (it is not a project script); Raycast's store checks expect an npm lockfile. The project is local and is not submitted to the store.
- Not verified: `ray develop` against a running Raycast app (the `--help` path was run), Linux, pnpm 11, and any CI (there is none).

## Links

- Affected guide: [GUIDE-rsvp-clipboard](../guides/GUIDE-rsvp-clipboard.md)
- Check: `tests/package-manager.test.js`
- Earlier record that mentions npm: [ADR-20260927-raycast-extension-speed-preferences](ADR-20260927-raycast-extension-speed-preferences.md)

## Superseded

Superseded by [ADR-20261213-rsvp-retire-raycast-standalone-app](ADR-20261213-rsvp-retire-raycast-standalone-app.md): the Raycast extension is retired in favor of a standalone app.
