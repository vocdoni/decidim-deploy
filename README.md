# decidim-vocdoni

How Vocdoni runs Decidim: the production app behind <https://decidim.vocdoni.dev>
(Railway) and the dev instance <https://decidim-dev.vocdoni.net> (z4), both on one
image, `ghcr.io/vocdoni/decidim-vocdoni`.

The app pins two git sources in `Gemfile.lock`:

- [vocdoni/decidim](https://github.com/vocdoni/decidim) `develop`: Decidim plus the
  elections changes Vocdoni proposes upstream;
- [vocdoni/decidim-secure_elections](https://github.com/vocdoni/decidim-secure_elections)
  `main`: the `decidim-elections-vocdoni` module.

| Path | What |
| --- | --- |
| `ci/` | scripts the workflows run, with their tests |
| `docs/` | design and plans of the pipeline |

## Build

A merge to `main` touching the app makes the `Image` workflow push
`ghcr.io/vocdoni/decidim-vocdoni:sha-<12>` and `:develop` (the tag decidim-dev
follows). The image is built from the repository root with `Dockerfile`.

## Pipeline

1. `Pin bump`, dispatched by a watcher on z4 when either branch moves, moves either pin to its branch head: merged by itself
   when the bump is mechanical, otherwise a PR labelled `needs-review`.
2. A merge to `main` touching the app makes `Image` push `sha-<12>` and `:develop`.
3. decidim-dev follows `:develop` within ~2 minutes, with checks and automatic rollback
   (z4 runtime and watcher: `dev/decidim-dev` in vocdoni/vocdoni-infra).
4. `scripts/apply.sh try` in vocdoni/vocdoni-infra deploys the pinned digest to Railway
   (see [railway/decidim-vocdoni](https://github.com/vocdoni/vocdoni-infra/tree/main/railway/decidim-vocdoni)
   in vocdoni/vocdoni-infra for deploying, rollback, variables and crons).

## Pin bumps

The `Pin bump` workflow (`pin-bump.yml`) is dispatched by the pin watcher on z4
when either branch moves, and runs by hand from the Actions tab. For the module
(`vocdoni/decidim-secure_elections` `main`) and then for Decidim (`vocdoni/decidim`
`develop`), when the branch head is not the pinned commit, it changes that
`revision:` in `Gemfile.lock`, runs `bundle lock` and opens the PR
`Pin <what> to <sha7>` from `bot/gem-bump` or `bot/decidim-bump`. When the lock
diff is that one line, no migration of the pinned repository is missing from
`db/migrate/`, and (for Decidim) its npm package manifests did not change, it
builds the image from the PR branch and merges on success. Otherwise the PR stays
open with the label `needs-review` and a comment with the reason.

### Finishing a needs-review bump

The bot copies the new pin's engine migrations into `db/migrate` itself (`ci/pinned-migrations.sh`);
CI fails on any PR whose pins bring a migration without its copy. Review the copies, then push
whatever else is missing to the bot branch. Run on a build host with Ruby 3.4.7 and Node 24.18
(not on a laptop):

```bash
# 1. move the lock to the branch head (or edit DECIDIM_REF / VOCDONI_REF first)
bundle lock --update decidim decidim-elections decidim-elections-vocdoni
# 2. copy any new migrations from the engines (if the bot did not)
bin/rails decidim:choose_target_plugins railties:install:migrations
bin/rails decidim_elections_vocdoni:install:migrations
# 3. refresh the npm lockfile against the new Decidim packages
cp -r "$(bundle info --path decidim)/packages" . && npm install && rm -rf packages
```

Commit `Gemfile.lock`, `db/migrate/` and `package-lock.json` in a PR to `main`.

## Deploying

Deploying to Railway is managed by vocdoni/vocdoni-infra: see
[railway/decidim-vocdoni](https://github.com/vocdoni/vocdoni-infra/tree/main/railway/decidim-vocdoni)
for deploying, rollback, variables, crons and the token.

Licensed under the AGPL-3.0, like Decidim (`LICENSE-AGPLv3.txt`).
