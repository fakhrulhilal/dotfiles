#!/usr/bin/env bun
// Keeps a xerj index of every repository's origin/main (or master) up to date.
//
//   bun js/xerj-refresh.ts install <product> <root>...   global git hook + index every repository under the roots
//   bun js/xerj-refresh.ts sync [product]                queue every repository of the product(s) again
//   bun js/xerj-refresh.ts status                        queue, last indexed commits and the log tail
//   bun js/xerj-refresh.ts uninstall [product]           forget a product, or remove the hook (indices stay)
//
// Each product's roots live in global git config as xerj.<product>.root.
// After a fetch moves refs/remotes/origin/{main,master}, git runs the `hook` command (reference-transaction event).
// It queues the repository and starts one background `drain`, which moves a detached worktree
// ~/.worktrees/<repo>.xerj-<product> to the new commit and runs `xerj autoindex` on it under the prefix
// <product>-<repo>.

import { spawn, spawnSync } from "node:child_process";
import {
    appendFileSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync,
} from "node:fs";
import { homedir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";

const HOOK_NAME = "xerj-refresh";
const DEFAULT_URL = "http://xerj.db.dev.local";
const TRACKED_BRANCHES = ["main", "master"];
const MAX_SCAN_DEPTH = 4;
const XERJ_SUCCESS_CODES = [0, 3];
const LOCK_GRACE_MS = 60_000;
const RETRY_DELAY_MS = 10_000;

const home = homedir();
const scriptPath = resolve(import.meta.path);
const bunPath = toolPath("bun");
const xerjPath = toolPath("xerj");
const workDir = join(home, ".xerj/refresh");
const queueDir = join(workDir, "queue");
const lockDir = join(workDir, "drain.lock");
const stateRoot = join(workDir, "state");
const logFile = join(workDir, "refresh.log");

function toolPath(name: string): string {
    const miseShim = join(home, ".local/share/mise/shims", name);
    return existsSync(miseShim) ? miseShim : (Bun.which(name) ?? name);
}

type RefreshRequest = { checkout: string; branch: string; product: string };
type ProductRoot = { product: string; root: string };

function git(args: string[], cwd?: string): { ok: boolean; out: string; err: string } {
    const result = spawnSync("git", args, { cwd, encoding: "utf8" });
    return { ok: result.status === 0, out: (result.stdout ?? "").trim(), err: (result.stderr ?? "").trim() };
}

function log(message: string) {
    mkdirSync(workDir, { recursive: true });
    appendFileSync(logFile, `${new Date().toISOString()} ${message}\n`);
}

function productRoots(): ProductRoot[] {
    const { out } = git(["config", "--global", "--get-regexp", "^xerj\\..+\\.root$"]);
    return out
        .split("\n")
        .filter(Boolean)
        .map((line) => {
            const [key, ...value] = line.split(" ");
            return { product: key.slice("xerj.".length, -".root".length), root: resolve(value.join(" ")) };
        });
}

function productOf(checkout: string): string | undefined {
    return productRoots()
        .filter(({ root }) => checkout === root || checkout.startsWith(root + "/"))
        .sort((a, b) => b.root.length - a.root.length)[0]?.product;
}

function toSlug(text: string): string {
    return text.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
}

function xerjUrl(): string {
    return process.env.XERJ_URL || git(["config", "--global", "--get", "xerj.url"]).out || DEFAULT_URL;
}

function prefixOf({ checkout, product }: RefreshRequest): string {
    return `${product}-${toSlug(basename(checkout))}`;
}

function mirrorPathOf({ checkout, product }: RefreshRequest): string {
    const safeName = basename(checkout).replace(/[\/\\:*?"<>|\s\x00-\x1f]/g, "_");
    return join(home, ".worktrees", `${safeName}.xerj-${product}`);
}

function mainCheckoutOf(cwd: string): string | undefined {
    const { ok, out } = git(["rev-parse", "--path-format=absolute", "--git-common-dir"], cwd);
    if (!ok || basename(out) !== ".git") return undefined;
    return dirname(out);
}

function enqueue(request: RefreshRequest) {
    mkdirSync(queueDir, { recursive: true });
    writeFileSync(join(queueDir, prefixOf(request)), JSON.stringify(request));
}

function startDrain() {
    spawn(bunPath, [scriptPath, "drain"], { detached: true, stdio: "ignore" }).unref();
}

async function readStdin(): Promise<string> {
    return process.stdin.isTTY ? "" : await Bun.stdin.text();
}

async function onReferenceTransaction(state: string | undefined) {
    if (state !== "committed") return;
    const branches = new Set(
        (await readStdin())
            .split("\n")
            .map((line) => line.split(" ")[2] ?? "")
            .map((ref) => ref.match(/^refs\/remotes\/origin\/(main|master)$/)?.[1])
            .filter((branch): branch is string => branch !== undefined),
    );
    if (branches.size === 0) return;

    const checkout = mainCheckoutOf(process.cwd());
    const product = checkout && productOf(checkout);
    if (!checkout || !product) return;

    const branch = branches.has("main") ? "main" : "master";
    enqueue({ checkout, branch, product });
    startDrain();
}

function acquireLock(): boolean {
    mkdirSync(workDir, { recursive: true });
    try {
        mkdirSync(lockDir);
    } catch {
        if (!isStaleLock()) return false;
        rmSync(lockDir, { recursive: true, force: true });
        try {
            mkdirSync(lockDir);
        } catch {
            return false;
        }
    }
    writeFileSync(join(lockDir, "pid"), String(process.pid));
    return true;
}

function isStaleLock(): boolean {
    const pidFile = join(lockDir, "pid");
    if (existsSync(pidFile)) return !isAlive(Number(readFileSync(pidFile, "utf8")));
    return existsSync(lockDir) && Date.now() - statSync(lockDir).mtimeMs > LOCK_GRACE_MS;
}

function isAlive(pid: number): boolean {
    try {
        process.kill(pid, 0);
        return true;
    } catch {
        return false;
    }
}

function queuedSlugs(): string[] {
    return existsSync(queueDir) ? readdirSync(queueDir) : [];
}

function takeFromQueue(slug: string): RefreshRequest | undefined {
    const file = join(queueDir, slug);
    try {
        const request = JSON.parse(readFileSync(file, "utf8")) as RefreshRequest;
        rmSync(file, { force: true });
        return request;
    } catch {
        rmSync(file, { force: true });
        return undefined;
    }
}

function drain() {
    while (queuedSlugs().length > 0) {
        if (!acquireLock()) return;
        try {
            for (let slug = queuedSlugs()[0]; slug; slug = queuedSlugs()[0]) {
                const request = takeFromQueue(slug);
                if (request) refresh(request);
            }
        } finally {
            rmSync(lockDir, { recursive: true, force: true });
        }
    }
}

function moveMirror(checkout: string, mirror: string, target: string): boolean {
    if (!existsSync(mirror)) {
        git(["worktree", "prune"], checkout);
        const added = git(["worktree", "add", "--detach", "--force", mirror, target], checkout);
        if (!added.ok) log(`ERROR ${checkout}: worktree add failed: ${added.err}`);
        return added.ok;
    }
    const moved = git(["checkout", "--detach", "--force", target], mirror);
    if (!moved.ok) log(`ERROR ${checkout}: checkout in ${mirror} failed: ${moved.err}`);
    return moved.ok;
}

function autoindex(mirror: string, prefix: string, stateDir: string) {
    const runOnce = () =>
        spawnSync(
            xerjPath,
            [
                "autoindex", mirror,
                "--url", xerjUrl(),
                "--prefix", prefix,
                "--state-dir", join(stateDir, "autoindex"),
                "--no-graph", "--drop-indexed", "--yes", "--max-minutes", "0", "--quiet",
            ],
            { cwd: mirror, encoding: "utf8", env: { ...process.env, XERJ_DISABLE_FEEDBACK: "true" } },
        );
    const first = runOnce();
    if (XERJ_SUCCESS_CODES.includes(first.status ?? -1)) return first;
    Bun.sleepSync(RETRY_DELAY_MS);
    return runOnce();
}

function refresh(request: RefreshRequest) {
    const { checkout, branch } = request;
    const prefix = prefixOf(request);
    const target = `refs/remotes/origin/${branch}`;
    const commit = git(["rev-parse", "--verify", target], checkout);
    if (!commit.ok) return log(`SKIP ${checkout}: ${target} not found`);

    const stateDir = join(stateRoot, prefix);
    const indexedFile = join(stateDir, "indexed-commit");
    if (existsSync(indexedFile) && readFileSync(indexedFile, "utf8").trim() === commit.out) return;

    const mirror = mirrorPathOf(request);
    if (!moveMirror(checkout, mirror, commit.out)) return;

    mkdirSync(stateDir, { recursive: true });
    const started = Date.now();
    const run = autoindex(mirror, prefix, stateDir);
    const seconds = Math.round((Date.now() - started) / 1000);
    if (!XERJ_SUCCESS_CODES.includes(run.status ?? -1)) {
        const output = (run.stderr || run.stdout).trim();
        return log(`ERROR ${prefix} @ ${commit.out.slice(0, 10)}: exit ${run.status} after ${seconds}s: ${output}`);
    }
    writeFileSync(indexedFile, commit.out);
    log(`OK ${prefix} @ ${commit.out.slice(0, 10)} (${branch}) in ${seconds}s`);
}

function defaultBranchOf(checkout: string): string | undefined {
    const head = git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], checkout).out.replace(/^origin\//, "");
    if (TRACKED_BRANCHES.includes(head)) return head;
    return TRACKED_BRANCHES.find(
        (branch) => git(["rev-parse", "--verify", "--quiet", `refs/remotes/origin/${branch}`], checkout).ok,
    );
}

function findRepositories(dir: string, depth = 0): string[] {
    if (existsSync(join(dir, ".git"))) return isLinkedWorktree(dir) ? [] : [dir];
    if (depth >= MAX_SCAN_DEPTH) return [];
    return readdirSync(dir, { withFileTypes: true })
        .filter((entry) => entry.isDirectory() && !entry.name.startsWith(".") && entry.name !== "node_modules")
        .flatMap((entry) => findRepositories(join(dir, entry.name), depth + 1));
}

function isLinkedWorktree(dir: string): boolean {
    return mainCheckoutOf(dir) !== dir;
}

function sync(onlyProduct?: string) {
    const roots = productRoots().filter(({ product }) => !onlyProduct || product === onlyProduct);
    if (roots.length === 0) throw new Error("No roots configured: run `install <product> <root>...` first.");
    let queued = 0;
    for (const { root } of roots) {
        for (const checkout of findRepositories(root)) {
            const product = productOf(checkout)!;
            const branch = defaultBranchOf(checkout);
            if (!branch) {
                console.log(`skip ${checkout}: no origin/main or origin/master`);
                continue;
            }
            enqueue({ checkout, branch, product });
            queued++;
        }
    }
    console.log(`queued ${queued} repositories; progress: bun ${scriptPath} status`);
    startDrain();
}

function install(productName: string | undefined, roots: string[]) {
    const product = toSlug(productName ?? "");
    if (!product || roots.length === 0) {
        throw new Error("Usage: install <product> <root>... (the product names the index prefix, e.g. sharp)");
    }
    for (const tool of [bunPath, xerjPath]) if (!existsSync(tool)) throw new Error(`Not found: ${tool}`);

    git(["config", "--global", "--unset-all", `xerj.${product}.root`]);
    for (const root of roots) git(["config", "--global", "--add", `xerj.${product}.root`, resolve(root)]);
    git(["config", "--global", `hook.${HOOK_NAME}.event`, "reference-transaction"]);
    git(["config", "--global", `hook.${HOOK_NAME}.command`, `"${bunPath}" "${scriptPath}" hook`]);
    const configured = productRoots().map(({ product, root }) => `${product}: ${root}`).join(", ");
    console.log(`hook installed in global git config; ${configured}; xerj: ${xerjUrl()}`);
    sync(product);
}

function uninstall(productName?: string) {
    if (productName) {
        git(["config", "--global", "--unset-all", `xerj.${toSlug(productName)}.root`]);
        console.log(`forgot ${productName}; its indices and worktrees are kept`);
        if (productRoots().length > 0) return;
    }
    git(["config", "--global", "--remove-section", `hook.${HOOK_NAME}`]);
    for (const { product } of productRoots()) git(["config", "--global", "--unset-all", `xerj.${product}.root`]);
    console.log("hook removed; indices and ~/.worktrees/*.xerj-* worktrees are kept");
}

function status() {
    const running = existsSync(join(lockDir, "pid")) && isAlive(Number(readFileSync(join(lockDir, "pid"), "utf8")));
    console.log(`drain: ${running ? "running" : "idle"}; queued: ${queuedSlugs().join(", ") || "none"}`);
    for (const prefix of existsSync(stateRoot) ? readdirSync(stateRoot) : []) {
        const file = join(stateRoot, prefix, "indexed-commit");
        console.log(`  ${prefix}: ${existsSync(file) ? readFileSync(file, "utf8").slice(0, 10) : "not indexed yet"}`);
    }
    if (existsSync(logFile)) console.log(readFileSync(logFile, "utf8").trim().split("\n").slice(-10).join("\n"));
}

const [command, ...args] = process.argv.slice(2);
switch (command) {
    case "hook":
        await onReferenceTransaction(args[0]);
        break;
    case "drain":
        drain();
        break;
    case "sync":
        sync(args[0]);
        break;
    case "install":
        install(args[0], args.slice(1));
        break;
    case "uninstall":
        uninstall(args[0]);
        break;
    case "status":
        status();
        break;
    default:
        console.error(
            "Usage: bun js/xerj-refresh.ts install <product> <root>... | sync [product] | status | uninstall [product]",
        );
        process.exit(2);
}