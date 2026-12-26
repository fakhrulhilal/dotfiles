#!/usr/bin/env -S bun run
// Prints a usage spec (https://usage.jdx.dev) derived from a CLI's --help, for tools without a completion generator.
//   help-to-usage.ts <command> [depth]
// Depth 1 reads only `<command> --help`; each extra level also runs `<command> <subcommand> --help`.
import { tmpdir } from "node:os";

type Flag = { names: string[]; value: boolean; help: string; choices: string[] };
type Command = { help: string; aliases: string[]; flags: Flag[]; commands: Map<string, Command> };

const HELP_TIMEOUT_MS = 10_000;
const VALUE = String.raw`<[^>]+>(?:\.\.\.)?|\[[^\]]+\](?:\.\.\.)?|[A-Z#][A-Z0-9_#-]*(?=[\s,]|$)|[a-z]\w*(?=\s{2,}|$)`;
const FLAG_NAME = new RegExp(String.raw`^(--?[A-Za-z0-9][\w-]*)(\[=[^\]]*\]|=\S+| (?:${VALUE}))?`);
// flaggy (lazygit) lines the names up in columns: `-p    --path      Path of git repo`
const FLAG_SEPARATOR = /^(?:(?:, *| or | ?\| ?| )(?=-)| {2,}(?=--[a-z][\w-]* {2,}))/;
const WORD = /^[a-z][\w+-]*$/;

const newCommand = (help = ""): Command => ({ help, aliases: [], flags: [], commands: new Map() });
const isLongWithOneDash = (name: string) => /^-[^-]./.test(name);
const indentOf = (line: string) => line.length - line.trimStart().length;

function parseFlag(line: string, following: string[]): Flag | null {
    let rest = line.trim();
    let names: string[] = [];
    let value = false;
    for (let match = FLAG_NAME.exec(rest); match; match = FLAG_NAME.exec(rest)) {
        names.push(match[1]);
        value ||= match[2] !== undefined;
        rest = rest.slice(match[0].length);
        const separator = FLAG_SEPARATOR.exec(rest);
        // `--port <n>, --no-browser` are two options, `-p <n>, --port <n>` is one
        if (!separator || (value && match[1].startsWith("--"))) break;
        rest = rest.slice(separator[0].length);
    }
    if (names.length === 0) return null;

    // Go's flag package and DuckDB print -long, and accept --long too; next to a real --long, usage can't express it
    names = names.some((name) => name.startsWith("--"))
        ? names.filter((name) => !isLongWithOneDash(name))
        : names.map((name) => isLongWithOneDash(name) ? `-${name}` : name);

    const indent = indentOf(line);
    const block: string[] = [];
    for (const next of following) {
        if (next.trim() && (indentOf(next) <= indent || /^\s*--?[A-Za-z0-9]/.test(next))) break;
        block.push(next.trim());
    }
    const help = rest.replace(/^[\s:,]+/, "") || block.find(Boolean) || "";
    const quoted = parseQuotedChoices(help);
    if (quoted.length > 0) return { names, value: true, help, choices: quoted };

    return { names, value, help, choices: value ? parseChoices([rest, ...block]) : [] };
}

function parseQuotedChoices(help: string): string[] {
    const list = /valid options: ((?:'[\w-]+'(?: \([^)]*\))?(?:, )?)+)/i.exec(help)?.[1] ?? "";
    return [...list.matchAll(/'([\w-]+)'/g)].map((match) => match[1]);
}

function parseChoices(block: string[]): string[] {
    const inline = /\[possible values: ([^\]]+)\]/.exec(block.join(" "));
    if (inline) return inline[1].split(",").map((choice) => choice.trim());

    const start = block.findIndex((line) => /^possible values:$/i.test(line));
    if (start < 0) return [];

    return block.slice(start + 1).flatMap((line) => /^- ([\w.-]+)/.exec(line)?.[1] ?? []);
}

function addCommand(root: Command, path: string[], help: string, aliases: string[] = []): Command {
    let current = root;
    for (const name of path) {
        const next = current.commands.get(name) ?? newCommand();
        current.commands.set(name, next);
        current = next;
    }
    current.help ||= help;
    current.aliases.push(...aliases.filter((alias) => !current.aliases.includes(alias)));

    return current;
}

function parseCommandLine(root: Command, name: string, line: string): Command | null {
    const [head, ...description] = line.trim().split(/\s{2,}| - /);
    const [names, ...aliases] = head.split(/, *|\|/);
    const words = names.replace(`${name} `, "").split(" ");
    const end = words.findIndex((word) => !WORD.test(word));
    const path = end < 0 ? words : words.slice(0, end);
    if (path.length === 0) return null;

    const plainAliases = aliases.map((alias) => alias.split(" ")[0]).filter((alias) => WORD.test(alias));
    return addCommand(root, path, description.join(" "), plainAliases);
}

function parseSynopsisCommands(root: Command, name: string, lines: string[]) {
    for (const line of lines) {
        const [head, ...description] = line.trim().split(/\s{2,}/);
        const [binary, ...words] = head.split(" ");
        if (binary !== name || indentOf(line) === 0) continue;

        const end = words.findIndex((word) => !word.split("|").every((part) => WORD.test(part)));
        const path = end < 0 ? words : words.slice(0, end);
        const last = path.pop();
        if (last) last.split("|").forEach((action) => addCommand(root, [...path, action], description.join(" ")));
    }
    // a single one is a side mode (`node inspect`) of a tool that mainly takes files, which commands would hide
    if (root.commands.size === 1) root.commands.clear();
}

function parseHelp(name: string, text: string): Command {
    const root = newCommand();
    const lines = text
        .replace(/\x1b\[[\d;]*[A-Za-z]/g, "")
        .replace(/\t/g, "    ")
        .split(/\r?\n/)
        .map((line) => line.trimEnd());
    const headingOf = (line: string) =>
        /^ ?([A-Z][^:]*):?$/.exec(line)?.[1] ?? /^ ?([A-Z][^:]*):(?: |$)/.exec(line)?.[1];
    const namesCommands = (heading: string) => /\b(sub)?commands\b/i.test(heading);
    // without a commands heading, a tool may still list them under headings of its own or none at all
    const hasHeading = lines.some((line) => namesCommands(headingOf(line) ?? "") && line.endsWith(":"));
    const isGrouped = !hasHeading && (/<command>/i.test(text) || !/^\s*usage\b/im.test(text));

    let inCommands = isGrouped;
    let commandIndent = -1;
    let flagIndent = -1;
    let lastCommand: Command | null = null;
    lines.forEach((line, index) => {
        if (!line) return;

        const heading = headingOf(line);
        if (heading !== undefined) {
            const isOther = /usage|options|flags|arguments|examples|environment|configuration/i.test(heading);
            inCommands = namesCommands(heading) || (isGrouped && !isOther);
            commandIndent = flagIndent = -1;
            lastCommand = null;
            return;
        }

        const indent = indentOf(line);
        if (/^\s*-/.test(line)) {
            if (flagIndent < 0) flagIndent = indent;
            // clap pads a long-only flag by 4 to line it up with `-x, --long`, flaggy by 6 in a column of its own
            if (indent > flagIndent + (/^\s*--[a-z][\w-]* {2,}/.test(line) ? 6 : 4)) return;

            const flag = parseFlag(line, lines.slice(index + 1));
            const owner = inCommands && lastCommand && indent > commandIndent ? lastCommand : root;
            if (flag) owner.flags.push(flag);
            return;
        }

        const isFlagText = flagIndent >= 0 && indent > flagIndent && indent !== commandIndent;
        if (!inCommands || indent === 0 || isFlagText) return;

        if (commandIndent < 0) commandIndent = indent;
        if (indent !== commandIndent) return;

        lastCommand = parseCommandLine(root, name, line);
        const next = lines[index + 1] ?? "";
        if (lastCommand && indentOf(next) > indent) lastCommand.help ||= next.trim();
    });
    root.commands.delete("help");

    return root;
}

async function readHelp(command: string[]): Promise<string> {
    const text = await capture([...command, "--help"]);
    // go answers `go build --help` with: Run 'go help build' for details.
    const topic = /^Run '(\S+ help [\w -]+)' for (?:usage|details)/m.exec(text)?.[1].split(" ");

    return topic?.[0] === command[0] ? capture(topic) : text;
}

async function capture(command: string[]): Promise<string> {
    try {
        const process = Bun.spawn(command, {
            cwd: tmpdir(),
            env: { ...Bun.env, NO_COLOR: "1", COLUMNS: "200", PAGER: "cat" },
            stdin: "ignore",
            stdout: "pipe",
            stderr: "pipe",
            timeout: HELP_TIMEOUT_MS,
            killSignal: "SIGKILL",
        });
        const [output, error] = await Promise.all([
            new Response(process.stdout).text(),
            new Response(process.stderr).text(),
        ]);
        return output.trim() ? output : error;
    } catch {
        return "";
    }
}

async function describe(command: string[], depth: number, parentText = ""): Promise<Command> {
    const text = await readHelp(command);
    // a tool that ignores the subcommand repeats its own help
    const root = text === parentText ? newCommand() : parseHelp(command[0], text);
    if (command.length === 1 && root.commands.size === 0) parseSynopsisCommands(root, command[0], text.split("\n"));
    if (depth > 1) await expand(root, command, depth - 1, text);

    return root;
}

async function expand(parent: Command, command: string[], depth: number, parentText: string) {
    await Promise.all([...parent.commands].map(async ([name, child]) => {
        if (child.commands.size > 0) return expand(child, [...command, name], depth, parentText);

        const detail = await describe([...command, name], depth, parentText);
        child.flags.push(...detail.flags);
        child.commands = detail.commands;
    }));
}

const quote = (text: string) => JSON.stringify(text.replace(/[\x00-\x1f\x7f]/g, " ").trim());

function render(command: Command, indent: string): string[] {
    const lines: string[] = [];
    const seen = new Set<string>();
    for (const { names, value, help, choices } of command.flags) {
        const fresh = names.filter((name) => !seen.has(name));
        if (fresh.length === 0) continue;

        fresh.forEach((name) => seen.add(name));
        const flag = `${indent}flag ${quote(fresh.join(" ") + (value ? " <value>" : ""))} help=${quote(help)}`;
        if (choices.length === 0) {
            lines.push(flag);
            continue;
        }
        lines.push(`${flag} {`, `${indent}    choices ${choices.map(quote).join(" ")}`, `${indent}}`);
    }
    for (const [name, child] of command.commands) {
        lines.push(`${indent}cmd ${quote(name)} help=${quote(child.help)} {`);
        if (child.aliases.length > 0) lines.push(`${indent}    alias ${child.aliases.map(quote).join(" ")}`);
        lines.push(...render(child, `${indent}    `), `${indent}}`);
    }
    // accept anything, so completion keeps going after a file name or the value of an undocumented option
    if (command.commands.size === 0) lines.push(`${indent}arg "[args]" var=#true`);

    return lines;
}

const [name, depth = "1"] = Bun.argv.slice(2);
if (!name) {
    console.error("Usage: help-to-usage.ts <command> [depth]");
    process.exit(2);
}

const root = await describe([name], Number(depth));
if (root.flags.length === 0 && root.commands.size === 0) {
    console.error(`No options or commands found in ${name} --help`);
    process.exit(1);
}

console.log([`name ${quote(name)}`, `bin ${quote(name)}`, ...render(root, "")].join("\n"));
