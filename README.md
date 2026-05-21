# git-mirror

One-way mirror of a git repository from a **source** to a **mirror**.

This is built for the case where two git hosts (e.g. an internal GitLab and an
external GitLab) cannot talk to each other directly because of firewall or
authentication restrictions, but a Linux box in the middle *can* pull from one
and push to the other. The box acts as a relay.

The sync is **exact and one-way** (source → mirror): every branch and tag is
copied, and branches/tags deleted on the source are also removed on the mirror.
There is no bidirectional sync.

## How it works

The script keeps a persistent **bare mirror clone** on the relay box:

1. **First run** clones the source with `git clone --mirror`, creating a bare
   repo whose refs mirror the source exactly.
2. **Every later run** does `git fetch --prune` into that same clone — the
   bare-mirror equivalent of `git pull`, picking up new commits, new branches,
   and pruning anything deleted upstream. The clone is reused, so large repos
   are never re-downloaded.
3. It then runs `git push --mirror` to make the destination match the cache
   exactly, including deletions.

## Requirements

- `git` and `bash` on the relay box.
- Working authentication to **both** URLs, configured out-of-band — SSH keys or
  a git credential helper. The script stores and injects **no secrets**; the
  mirror URL is passed straight to `git push` and never written to disk.

## Usage

```
./git-mirror.sh <source-url> <mirror-url> [cache-dir]
```

| Argument     | Required | Description                                                            |
|--------------|----------|------------------------------------------------------------------------|
| `source-url` | yes      | Git URL to pull from (e.g. internal GitLab).                           |
| `mirror-url` | yes      | Git URL to push to (e.g. external GitLab).                            |
| `cache-dir`  | no       | Path for the local bare mirror clone. Defaults to `<script-dir>/cache/<repo-name>.git`. |

### Example

```bash
./git-mirror.sh \
    https://internal.example.com/group/repo.git \
    https://external.example.com/group/repo.git
```

To mirror several repos, call the script once per repo. Each gets its own cache
directory (derived from the repo name, or set explicitly via `cache-dir`).

## Scheduling

Run it on whatever cadence you need via cron. Use **absolute paths** and an
**explicit `cache-dir`** so the same persistent clone is reused every run:

```cron
# Weekly, Sundays at 02:00
0 2 * * 0 /home/kihaji/projects/git_swap/git-mirror.sh \
    https://internal.example.com/group/repo.git \
    https://external.example.com/group/repo.git \
    /home/kihaji/projects/git_swap/cache/repo.git \
    >> /home/kihaji/projects/git_swap/git-mirror.log 2>&1
```

## Output and exit codes

- Progress is logged to stdout with timestamped step markers (clone / fetch /
  push, plus a ref count).
- On failure the script reports which step failed and exits non-zero. A
  successful run ends with `Mirror complete.`
- A run with no upstream changes is a clean no-op (`Everything up-to-date`).

## Notes

- The mirror clone fetches `+refs/*:refs/*`, so it also copies any extra refs
  the source advertises (e.g. GitLab `refs/merge-requests/*`). These are
  normally harmless; if the destination rejects them, the fetch/push refspecs
  can be narrowed to `refs/heads/*` and `refs/tags/*`.
- Designed for one invocation per repo at a time. If runs could ever overlap
  on the same cache dir, wrap the call in `flock` — not needed for infrequent
  schedules like weekly.
