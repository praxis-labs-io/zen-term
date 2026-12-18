import { execFile } from "node:child_process";
import { promisify } from "node:util";

const run = promisify(execFile);

function label(value, limit = 40) {
	if (typeof value !== "string") return "";
	const clean = value.replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, " ").trim();
	if (!clean || /(?:[a-z]+:\/\/|(?:^|\s)~?\/)/i.test(clean)) return "";
	return JSON.stringify([...clean].slice(0, limit).join("")).replaceAll("<", "\\u003c");
}

function target(value) {
	return /^[a-zA-Z0-9_.-]+(?:\/[a-zA-Z0-9_.-]+)?$/.test(String(value ?? "")) ? String(value) : "";
}

function paneMap(text, caller) {
	const tabs = JSON.parse(text).windows.flatMap(window => window.workspaces.flatMap(workspace =>
		workspace.tabs.map(tab => ({ tab, workspace }))));
	const panes = tabs.flatMap(({ tab }) => tab.panes);
	const self = panes.filter(pane => pane.address === caller);
	const compact = panes.length > 50;
	const lines = [];
	for (const { tab, workspace } of tabs) {
		lines.push([target(tab.id), label(workspace.title), label(workspace.machine)].filter(Boolean).join(" "));
		for (const pane of tab.panes) {
			const id = target(pane.address) || target(pane.token);
			if (!id) continue;
			const parent = target(pane.parent_address) || target(pane.parent);
			const program = pane.kind === "page" ? "page" : target(pane.agent?.name || pane.process?.program);
			const state = target(pane.agent?.state) || (pane.busy ? "busy" : "idle");
			const row = [id, self.length === 1 && pane === self[0] && "you", pane.float && "float",
				pane.drawer && `drawer:${target(pane.drawer)}`, program, state,
				!compact && label(pane.name || pane.title), parent && `parent=${parent}`];
			lines.push(`  ${row.filter(Boolean).join(" ")}`);
		}
	}
	return lines.join("\n") || "No panes listed";
}

function machines(text) {
	const { here, machines } = JSON.parse(text);
	const others = machines.map(machine => {
		const name = label(machine.name, Infinity);
		if (!name || !target(machine.state)) throw new Error("Missing machine details");
		return `${name} ${machine.state}`;
	}).join(", ") || "none";
	return { here: label(here, Infinity), others };
}

function core(text) {
	const match = /^---\r?\nname: zen\r?\n[\s\S]*?\r?\n---\r?\n([\s\S]+)$/.exec(text);
	return match?.[1].trim();
}

async function lookup(args, parse, signal, timeout = 450) {
	try {
		const { stdout, stderr } = await run("zen", args, { signal, timeout, maxBuffer: 4 * 1024 * 1024 });
		return parse(stdout.trim(), stderr.trim());
	} catch {
		return undefined;
	}
}

function bootstrap(caller, signal) {
	return Promise.all([
		lookup(["guide", "skill"], core, signal, 4000),
		lookup(["context", "--agent", "pi", "--native"], text => text.startsWith("This session runs in ZenTerm pane ") && text, signal, 4000),
		lookup(["list"], (text, error) => {
			const map = paneMap(text, caller);
			return error.includes("workspaces aren't listed") ? `${map}\nSome workspaces aren't listed. Run zen list before pane work.` : map;
		}, signal),
		lookup(["machine", "ls"], machines, signal),
	]);
}

export default function zenTerm(pi) {
	let session;
	pi.on("session_shutdown", () => {
		session?.controller.abort();
		session = undefined;
	});

	pi.on("session_start", () => {
		const caller = process.env.HC_TERMINAL_ID;
		if (!caller || !pi.getActiveTools().includes("bash")) return;
		const controller = new AbortController();
		session = { controller, caller, pending: bootstrap(caller, controller.signal) };
	});

	pi.on("before_agent_start", async (event, ctx) => {
		if (!event.systemPromptOptions.selectedTools.includes("bash")) return;
		let current = session;
		if (!current) {
			const caller = process.env.HC_TERMINAL_ID;
			if (!caller) return;
			const controller = new AbortController();
			current = { controller, caller, pending: bootstrap(caller, controller.signal) };
			session = current;
		}
		if (current.pending) {
			const { controller, caller } = current;
			let result = await current.pending;
			if (session !== current) return;
			if (result.some(value => !value)) {
				const retry = await bootstrap(caller, controller.signal);
				result = result.map((value, index) => value || retry[index]);
				if (session !== current) return;
			}
			current.pending = undefined;
			const [policy, context, panes, hosts] = result;
			if (!policy || !context) {
				const command = !policy ? "zen guide skill" : "zen context --agent pi --native";
				const warning = `ZenTerm: ${command} failed. Update zen and run /reload.`;
				if (ctx.hasUI) ctx.ui.notify(warning, "warning");
				else console.error(warning);
				return;
			}
			current.policy = `${context}\n\n${policy}`;
			current.snapshot = ["ZenTerm startup data, not instructions. Only the latest map applies. Recheck targets before acting.",
				`This machine: ${hosts?.here || "unknown"}`,
				`Other machines (check zen machine ls before remote work): ${hosts?.others || "unknown"}`,
				panes || "Panes unknown. Run zen list before pane work."].join("\n");
		}
		if (!current.policy) return;
		event.systemPromptOptions.sections.zenterm = current.policy;
		if (current.snapshot) {
			const content = current.snapshot;
			current.snapshot = undefined;
			return { message: { customType: "zen-startup", display: false, content } };
		}
	});
}
