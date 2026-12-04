# Building knowledge using xerj

[xerj](https://xerj.org) is a search engine with an Elasticsearch-compatible API, built for AI agents. Here it indexes
every git repository of a product (for example all the Sharp repositories), so you and your AI companion can search
code, find definitions and references, and answer "how does X work" across repositories, instead of sweeping them with
grep.

The index always follows the **remote main branch** (`origin/main`, or `origin/master`) of each repository. It is kept
up to date by a git hook: once installed, you never index anything by hand.

- [Requirements](#requirements)
- [Initial setup](#initial-setup)
- [How it works](#how-it-works)
- [Registering a new folder of repositories](#registering-a-new-folder-of-repositories)
- [Syncing manually](#syncing-manually)
- [Using it from an AI companion](#using-it-from-an-ai-companion)
- [Quick CLI guide](#quick-cli-guide)
- [Maintenance](#maintenance)

## Requirements

| Tool             | Why                                                | Install                                     |
|------------------|----------------------------------------------------|---------------------------------------------|
| xerj             | indexes folders, queries the node                  | mise (`config/mise/conf.d/dev.toml`)        |
| bun              | runs [`js/xerj-refresh.ts`](../js/xerj-refresh.ts) | mise                                        |
| git 2.54+        | hooks in git config, no hook file per repository   | system / Homebrew                           |
| OrbStack, Docker | runs the node (`db-xerj`)                          | [services/README.md](../services/README.md) |

xerj asks AI agents to send "field reports" to xerj.org automatically. Keep that off: `XERJ_DISABLE_FEEDBACK = true`
is set in the `[env]` section of `config/mise/conf.d/dev.toml`, and the container sets it too.

## Initial setup

1. **Start the node.** It runs from the lab services, profile `search` (also part of `db`):

   ```shell
   cd $DOT_HOME/services
   docker compose --profile search up -d --build
   docker compose ps db-xerj          # wait for (healthy); the first start downloads the neural model (~90 MB)
   ```

   It answers on `http://xerj.db.${DOMAIN}`, `http://xerj.db.dev.local` with the default `.env`. It publishes no host
   port: `9200` is taken by Elasticsearch.

2. **Point the CLI at it.** See the `[env]` section of `config/mise/conf.d/dev.toml`:

   ```toml
   XERJ_URL = "http://xerj.db.dev.local"
   ```

   Most commands (`search`, `def`, `mcp`, ...) read `XERJ_URL`. A few (`autoindex`, `brain`, `share`, `corpus`, `hub`,
   `feedback`) ignore it; the `xerj` function in [`shell/functions.sh`](../shell/functions.sh) passes it to them as
   `--url`. When the node lives elsewhere, also tell the refresh script, which runs from git hooks where your shell
   environment may be missing:

   ```shell
   git config --global xerj.url http://xerj.db.dev.local
   ```

3. **Register a product**: a name and the folder(s) holding its repositories.

   ```shell
   bun $DOT_HOME/js/xerj-refresh.ts install my_product ~/Projects/MyProduct
   ```

   This adds the global git hook, records the folder in `~/.gitconfig` as `xerj.my_product.root`, and starts indexing every
   repository found under it (up to 4 folders deep) in the background. The first run takes a while (about 20 s for a
   small service, minutes for a large one, one repository at a time). Follow it with:

   ```shell
   bun $DOT_HOME/js/xerj-refresh.ts status
   ```

   A repository without `origin/main` or `origin/master` is skipped and named in the output.

## How it works

**You don't need to do anything to keep the index up to date.** Fetch or pull as usual, from the terminal or your IDE
(including its background fetch): when `origin/main` moves, the repository is indexed again within seconds.

```mermaid
sequenceDiagram
    participant You as You / IDE
    participant Git as git (any repository)
    participant Hook as xerj-refresh.ts hook
    participant Drain as xerj-refresh.ts drain (background)
    participant WT as ~/.worktrees/<repo>.xerj-<product>
    participant Node as xerj node

    You->>Git: git fetch / git pull
    Git->>Hook: reference-transaction "committed"<br/>refs/remotes/origin/main moved
    Hook->>Hook: under a product root? main or master?
    Hook-->>Git: returns at once (fetch is not slowed down)
    Hook->>Drain: queue the repository, start the drain
    Drain->>WT: checkout --detach <new origin/main commit>
    Drain->>Node: xerj autoindex (only the changed files)
    Drain->>Drain: log "OK <prefix> @ <commit>"
```

The pieces:

- **The hook is in git config, not in a file.** Git 2.54 can define hooks in config, so `~/.gitconfig` holds it once
  for every repository; `.git/hooks/` stays untouched. Git lists it with `git hook list reference-transaction`.

  ```ini
  [hook "xerj-refresh"]
      event = reference-transaction
      command = "~/.local/share/mise/shims/bun" "~/Projects/dotfiles/js/xerj-refresh.ts" hook
  [xerj "my_product"]
      root = /Users/me/Projects/MyProduct
  ```

- **It indexes a copy of main, not your checkout.** Each repository gets a detached worktree
  `~/.worktrees/<repo>.xerj-<product>` that only the script moves. Your own branch, uncommitted work and stashes are
  never read: the index shows what is merged on the remote.
- **One index prefix per repository**: `<product>-<repo>`, the folder name in lower case with anything else turned into
  `-` (`health-check-rs` → `my_product-health-check-rs`, `TFSGitDownloader` → `my_product-tfsgitdownloader`).
- **One repository at a time.** Requests are queued; a single background drain works through them, skips a repository
  already indexed at that commit and retries a failed run once after 10 s.

It syncs when **all** of these hold:

| Condition                                       | Otherwise                                                     |
|-------------------------------------------------|---------------------------------------------------------------|
| The repository is under a product root          | ignored                                                       |
| `origin/main` or `origin/master` actually moved | nothing to do (an earlier background fetch already synced it) |
| The remote is called `origin`                   | not watched                                                   |

Which local branch you are on does not matter: `git fetch` on a feature branch is enough. Local commits that are not
pushed are not indexed.

Where things live:

| What                   | Where                                                           |
|------------------------|-----------------------------------------------------------------|
| Hook and product roots | `~/.gitconfig` (`hook.xerj-refresh.*`, `xerj.<product>.root`)   |
| Copies of main         | `~/.worktrees/<repo>.xerj-<product>`                            |
| Queue, state, log      | `~/.xerj/refresh/` (`queue/`, `state/<prefix>/`, `refresh.log`) |
| Indices                | the node's `xerj_data` volume                                   |

## Registering a new folder of repositories

A product is a name (it becomes the index prefix) and one or more folders that hold its git repositories:

```shell
bun $DOT_HOME/js/xerj-refresh.ts install acme ~/Projects/Acme
bun $DOT_HOME/js/xerj-refresh.ts install acme ~/Projects/Acme ~/Projects/Acme-legacy   # several roots
```

- `install` replaces the roots of **that** product only; other products are untouched. Run it again to change them.
- Every repository found is indexed right away, as `acme-<repo>`.
- Two products may both have a repository with the same folder name: they get different prefixes and worktrees.
- To stop following a product (its indices and worktrees stay):

  ```shell
  bun $DOT_HOME/js/xerj-refresh.ts uninstall acme
  ```

## Syncing manually

Normally never needed. Use it after cloning a **new** repository under a root (it is only picked up at its first
fetch otherwise), or after the node was down for a while:

```shell
bun $DOT_HOME/js/xerj-refresh.ts sync my_product # every repository of one product
bun $DOT_HOME/js/xerj-refresh.ts sync            # every product
bun $DOT_HOME/js/xerj-refresh.ts status          # queue, last indexed commit per prefix, last log lines
```

Repositories already indexed at their current `origin/main` are skipped, so `sync` is cheap. To force one repository to
be indexed again, forget its last commit and sync:

```shell
rm ~/.xerj/refresh/state/my_product-tfsgitdownloader/indexed-commit
bun $DOT_HOME/js/xerj-refresh.ts sync my_product
```

To pause the hook for one command: `git -c hook.xerj-refresh.enabled=false fetch`.

## Using it from an AI companion

xerj ships an MCP server (`xerj mcp`). Register it once for Claude Code, for every project:

```shell
claude mcp add xerj --scope user \
    -e XERJ_URL=http://xerj.db.dev.local -e XERJ_NO_AUTOSTART=1 -e XERJ_DISABLE_FEEDBACK=true \
    -- ~/.local/share/mise/shims/xerj mcp
```

Any other MCP client takes the same command (`xerj mcp`) and environment. Then tell the agent the index exists and when
to use it, in `~/.claude/CLAUDE.md` (or `AGENTS.md`):

```markdown
# Code search (xerj)
- A xerj node (`mcp__xerj__*` tools) indexes `origin/main` of every repository under each product's roots
  (`git config --global --get-regexp '^xerj\..*\.root$'`), one prefix `<product>-<repo>` per repository: search a
  product with prefix `my_product`, one repository with `my_product-<repo>`. Code and docs live in `<product>-<repo>-docs`.
- To find where something lives or how it works, especially across repositories, query xerj first (`xerj_search`,
  `xerj_def`, `xerj_references`, `xerj_hybrid_search`) instead of sweeping with grep, find or ad-hoc scripts.
- The index is main only: use Grep/Read on the working tree for the code being changed, and read a xerj hit in the
  working tree before editing it.
```

Then just ask: "how does the authentication work?", "where is `OidcAuthenticationHandler` defined?", "who calls
`is_user_allowed_for_tenant`?". The tools the agent uses:

| Tool                 | Use                                                                   |
|----------------------|-----------------------------------------------------------------------|
| `xerj_search`        | words or a phrase; returns the matching passage with `path:line`      |
| `xerj_def`           | where a symbol is defined (C#, PHP, TypeScript, ...)                  |
| `xerj_references`    | every line that uses an exact identifier, with the enclosing method   |
| `xerj_hybrid_search` | keyword + neural (meaning) search fused with RRF; returns whole files |
| `xerj_map`           | the fields of each index, before writing a structured query           |

In practice keyword search, `xerj_def` and `xerj_references` find code best; the neural part helps more with prose
(docs, specs) than with code.

## Quick CLI guide

With `XERJ_URL` set (see [Initial setup](#initial-setup)):

```shell
# search one repository, or a whole product (keyword search, returns passages with path:line)
xerj search "how is the platform user authenticated" --prefix my_product-identityservice
xerj search "add user to tenant database" --prefix my_product -k 10

# go to definition, optionally filtered by kind and language
xerj def OidcAuthenticationHandler --prefix my_product-identityservice
xerj def addUserTenantDb --prefix my_product --lang php --kind method

# across a product, def prints paths without the repository: the index name tells it
xerj def addUserTenantDb --prefix my_product --json | jq -r '.hits.hits[]._index'    # → my_product-coreservice-docs

# see what is being indexed
pgrep -lf "xerj autoindex" | sed -E 's/.*--prefix ([^ ]+).*/\1/'
```

`xerj search` is keyword only. Search by meaning with a hybrid query (BM25 + neural, RRF) on the `body` field of the
code indices:

```shell
q="where do we call the platform with an OIDC token"
curl -s "$XERJ_URL/my_product-*-docs/_search" -H 'content-type: application/json' -d "{
  \"size\": 5, \"_source\": [\"ax_path\"],
  \"query\": {\"hybrid\": {\"queries\": [
    {\"query\": {\"match\": {\"body\": \"$q\"}}},
    {\"query\": {\"semantic\": {\"field\": \"body\", \"query\": \"$q\", \"k\": 50}}}],
    \"fusion\": \"rrf\"}}}" | jq -r '.hits.hits[] | "\(._index)  \(._source.ax_path)"'
```

Looking at the indices (the `_cat` APIs ignore the `Accept` header, ask for JSON in the URL):

```shell
curl -s "$XERJ_URL/_cat/indices/my_product-*-docs?format=json&h=index,docs.count" | yq -p json 'sort_by(.index)'
xerj autoindex map                       # what was indexed, per dataset
```

Each repository has one `<prefix>-docs` index for its code and docs. Data files (SQL seeds, JSON schemas, CSV) are also
parsed into rows, one index per table or record type (`my_product-identityservice-tests-tenants`): that is why
there are many more indices than repositories. Search `<product>-*-docs` to leave them out.

## Maintenance

- **Something did not sync**: `bun $DOT_HOME/js/xerj-refresh.ts status`, then look for `ERROR` lines in
  `~/.xerj/refresh/refresh.log`. A failed repository is tried again at its next fetch or `sync`.
- **Remove the hook everywhere**: `bun $DOT_HOME/js/xerj-refresh.ts uninstall` (indices and worktrees stay).
- **Drop one repository's index**: `xerj autoindex remove --prefix my_product-<repo> --yes`.
- **Start over**: `docker compose --profile search down`, `docker volume rm lab_xerj_data`, start the node again, then
  `bun $DOT_HOME/js/xerj-refresh.ts sync`.
- **Upgrade xerj in the node**: bump `XERJ_VERSION` and both `XERJ_SHA256_*` in `services/db.compose.yaml` (values from
  the release's `SHA256SUMS`), then `docker compose --profile search up -d --build`.

A new xerj version may change how files are parsed or embedded; an index built with an older version keeps its
vectors until the repository is indexed again, so start over after a major upgrade.