#!/usr/bin/env -S bun run

import { Command, InvalidArgumentError, Option } from "@commander-js/extra-typings";

const Config = {
    name : "modem",
    description : "Query and restart a Huawei HG8145V5 modem",
    version : "0.1.0",
};

const OutputFormats = ["plain", "json"] as const;
type OutputFormat = typeof OutputFormats[number];

const PppMask = "255.255.255.255";
const ResetPage = "/html/ssmp/accoutcfg/ontmngt.asp";
const ResetAcceptedAfterMs = 5_000;
const PingTimeoutMs = 3_000;
const PollIntervalMs = 5_000;

interface WanInfo {
    name: string;
    status: string;
    ipAddress: string;
    subnetMask: string;
    gateway: string;
    dnsServers: string[];
}

interface ModemOptions {
    url: string;
    user: string;
    password: string;
}

class ModemSession {
    private cookie = "Cookie=body:Language:english:id=-1";

    constructor(private readonly baseUrl: string) {
    }

    async login(user: string, password: string) {
        const token = await this.postText("/asp/GetRandCount.asp");
        const response = await this.post("/login.cgi", {
            "UserName" : user,
            "PassWord" : Buffer.from(password, "utf-8").toString("base64"),
            "Language" : "english",
            "x.X_HW_Token" : token,
        });
        const sessionCookie = response.headers.getSetCookie()
            .map((cookie) => cookie.split(";")[0])
            .find((cookie) => cookie.startsWith("Cookie=sid="));
        if (!sessionCookie) throw new Error("Login failed: wrong user name or password, or the account is locked.");

        this.cookie = sessionCookie;
    }

    async logout() {
        const token = await this.postText("/html/ssmp/common/GetRandToken.asp");
        await this.post("/logout.cgi?RequestFile=html/logout.html", { "x.X_HW_Token" : token });
    }

    async getWans(): Promise<WanInfo[]> {
        const script = await this.postText("/html/bbsp/common/wan_list_cache_wan.asp");
        if (!script.includes("new Wan")) throw new Error("Unexpected WAN list response, the session may have expired.");

        return [...script.matchAll(/new (WanIP|WanPPP)\((.*?)\)/gs)]
            .map(([, type, args]) => this.toWanInfo(type, this.parseArguments(args)));
    }

    // The modem holds the reset request open until it has rebooted, so only wait long enough to see it rejected.
    async restart() {
        const page = await (await this.request("GET", ResetPage)).text();
        const token = page.match(/id="hwonttoken" value="([0-9a-fA-F]+)"/)?.[1];
        if (!token) throw new Error("Restart token not found, the account may not be allowed to restart the modem.");

        const path = "/html/ssmp/accoutcfg/set.cgi?x=InternetGatewayDevice.X_HW_DEBUG.SMP.DM.ResetBoard"
            + `&RequestFile=${ResetPage.slice(1)}`;
        const signal = AbortSignal.timeout(ResetAcceptedAfterMs);
        try {
            await this.post(path, { "x.X_HW_Token" : token }, signal);
        } catch (error) {
            if (!signal.aborted) throw error;
        }
    }

    private async postText(path: string, form: Record<string, string> = {}) {
        const response = await this.post(path, form);

        return (await response.text()).replace(/^﻿/, "").trim();
    }

    private post(path: string, form: Record<string, string>, signal?: AbortSignal) {
        return this.request("POST", path, new URLSearchParams(form), signal);
    }

    private async request(method: "GET" | "POST", path: string, body?: URLSearchParams, signal?: AbortSignal) {
        const response = await fetch(new URL(path, this.baseUrl), {
            method,
            headers : { "Cookie" : this.cookie },
            body,
            redirect : "manual",
            signal,
        });
        if (response.status >= 400) throw new Error(`${method} ${path} failed: HTTP ${response.status}`);

        return response;
    }

    // Field positions follow the WanIP/WanPPP constructors in /html/bbsp/common/wan_list_info.asp.
    private toWanInfo(type: string, fields: string[]): WanInfo {
        const isPpp = type === "WanPPP";
        const field = (ip: number, ppp: number) => fields[isPpp ? ppp : ip] ?? "";
        const connectionDevice = fields[0].match(/WANConnectionDevice\.(\d+)/)?.[1] ?? "?";
        const mode = fields[13].toUpperCase().includes("BRIDGED") ? "B" : "R";
        const serviceList = field(26, 27).toUpperCase();
        const vlanId = field(21, 23);

        return {
            name : `${connectionDevice}_${serviceList}_${mode}_VID_${vlanId}`,
            status : fields[12],
            ipAddress : field(15, 14),
            subnetMask : isPpp ? PppMask : fields[16],
            gateway : field(17, 15),
            dnsServers : field(20, 18).split(",").filter((dns) => dns !== ""),
        };
    }

    private parseArguments(args: string) {
        return [...args.matchAll(/"((?:[^"\\]|\\.)*)"/g)]
            .map(([, value]) => value.replace(/\\x([0-9a-fA-F]{2})/g, (_, hex) => String.fromCharCode(parseInt(hex, 16))));
    }
}

function printWan(wan: WanInfo, format: OutputFormat) {
    if (format === "json") {
        console.log(JSON.stringify(wan, null, 2));
        return;
    }

    console.log(`Name        : ${wan.name} (${wan.status})`);
    console.log(`IP Address  : ${wan.ipAddress}/${wan.subnetMask}`);
    console.log(`Gateway     : ${wan.gateway}`);
    console.log(`DNS Servers : ${wan.dnsServers.join(",")}`);
}

async function showWan(wanName: string, format: OutputFormat, options: ModemOptions) {
    const session = new ModemSession(options.url);
    await session.login(options.user, options.password);
    try {
        const wans = await session.getWans();
        const wan = wans.find((item) => item.name.toLowerCase().includes(wanName.toLowerCase()));
        if (!wan) {
            console.error(`WAN '${wanName}' not found. Available: ${wans.map((item) => item.name).join(", ")}`);
            return 1;
        }

        printWan(wan, format);

        return 0;
    } finally {
        await session.logout();
    }
}

async function isReachable(url: string) {
    try {
        const response = await fetch(url, { signal : AbortSignal.timeout(PingTimeoutMs) });
        await response.body?.cancel();

        return response.ok;
    } catch {
        return false;
    }
}

async function waitUntil(url: string, reachable: boolean, deadline: number) {
    while (Date.now() < deadline) {
        if (await isReachable(url) === reachable) return true;

        await Bun.sleep(PollIntervalMs);
    }

    return false;
}

async function restartModem(wait: boolean, timeoutSeconds: number, options: ModemOptions) {
    const session = new ModemSession(options.url);
    await session.login(options.user, options.password);
    try {
        await session.restart();
    } catch (error) {
        await session.logout();
        throw error;
    }

    console.log("Restart requested.");
    if (!wait) return 0;

    const started = Date.now();
    const deadline = started + (timeoutSeconds * 1000);
    if (!await waitUntil(options.url, false, deadline)) {
        console.error(`Modem still reachable after ${timeoutSeconds}s, it may not have restarted.`);
        return 1;
    }

    console.log("Modem went down, waiting for it to come back...");
    if (!await waitUntil(options.url, true, deadline)) {
        console.error(`Modem not reachable after ${timeoutSeconds}s.`);
        return 1;
    }

    console.log(`Modem is reachable again after ${Math.round((Date.now() - started) / 1000)}s.`);

    return 0;
}

function parseSeconds(value: string) {
    const seconds = Number(value);
    if (!Number.isInteger(seconds) || seconds <= 0) throw new InvalidArgumentError("Must be a positive whole number.");

    return seconds;
}

function connectionOptions(): ModemOptions {
    const { url, user, password } = program.opts();

    return {
        url,
        user : requireValue(user, "user name (--user or MODEM_USER)"),
        password : requireValue(password, "password (--password or MODEM_PASSWORD)"),
    };
}

async function run(command: () => Promise<number>) {
    try {
        process.exitCode = await command();
    } catch (error) {
        console.error(error instanceof Error ? error.message : error);
        process.exitCode = 1;
    }
}

function requireValue(value: string | undefined, name: string) {
    if (!value) throw new Error(`Missing ${name}.`);

    return value;
}

const program = new Command()
    .name(Config.name)
    .version(Config.version)
    .description(Config.description)
    .option("--url <url>", "Modem URL, falls back to MODEM_URL.", process.env.MODEM_URL ?? "http://192.168.100.1")
    .option("-u, --user <name>", "User name, falls back to MODEM_USER.", process.env.MODEM_USER)
    .option("-p, --password <password>", "Password, falls back to MODEM_PASSWORD.", process.env.MODEM_PASSWORD);

program.command("wan")
    .description("Show IP address, gateway and DNS servers of a WAN connection")
    .argument("[name]", "WAN name as shown in WAN Information.", process.env.MODEM_WAN ?? "INTERNET_R_VID")
    .addOption(new Option("-f, --format <format>", "Output format.").choices(OutputFormats).default("plain"))
    .action((name, { format }) => run(() => showWan(name, format, connectionOptions())));

program.command("restart")
    .description("Restart the modem and wait until it is reachable again")
    .option("--no-wait", "Return right after the restart is requested.")
    .option("-t, --timeout <seconds>", "How long to wait for the modem to come back.", parseSeconds, 300)
    .action(({ wait, timeout }) => run(() => restartModem(wait, timeout, connectionOptions())));

await program.parseAsync(Bun.argv);
