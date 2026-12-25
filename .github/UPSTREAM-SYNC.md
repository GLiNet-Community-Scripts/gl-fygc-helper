# Upstream sync (fork maintenance)

This fork refreshes itself from the upstream repository
[`RemoteToHome-io/gl-fygc-helper`](https://github.com/RemoteToHome-io/gl-fygc-helper).

## How it works

`.github/workflows/upstream-sync.yml`:

- **Schedule:** nightly at 03:17 UTC (21:17/22:17 US Central, depending on DST),
  plus `workflow_dispatch` for manual runs.
- **Compare:** fetches `upstream/main`; if its tip is already an ancestor of
  `main`, the run ends with "nothing to do".
- **Sync:** otherwise merges `upstream/main` into the `upstream-sync` branch
  (a merge, not a reset, so fork-only files under `.github/` are kept), writes
  `.github/upstream-sync-state` (upstream sha, repo, UTC timestamp), pushes the
  branch, opens or reuses the `upstream-sync` PR, and merges it with a merge
  commit. Merge attempts retry for up to ~90 s while GitHub computes
  mergeability.
- **Conflicts:** if upstream conflicts with fork-only changes the run fails with
  an explicit error; resolve the PR by hand.

## Testing on demand

Run the workflow with `probe = true` (`Actions → upstream-sync → Run workflow`).
The probe path runs the same merge → state file → PR → merge sequence even when
upstream is not ahead, so the pipeline can be verified without waiting for an
upstream release. It only touches `.github/upstream-sync-state`.

## Files owned by the fork

- `.github/workflows/upstream-sync.yml`
- `.github/dependabot.yml` (weekly github-actions bumps)
- `.github/UPSTREAM-SYNC.md` (this file)
- `.github/upstream-sync-state` (written by the sync run)

Everything else tracks upstream as-is.
