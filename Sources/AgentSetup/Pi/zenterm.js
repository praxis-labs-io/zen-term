import { execFile } from "node:child_process";
import { promisify } from "node:util";

const run = promisify(execFile);
const timeout = 2000;

function safeName(name) {
	return name.replaceAll("`", "'").replaceAll("\n", " ").replaceAll("\r", " ");
}

export default function zenTerm(pi) {
	let context;

	pi.on("session_start", async () => {
		context = undefined;
		const socket = process.env.ZEN_CONTROL_SOCK;
		if (!socket) return;

		const pane = process.env.ZEN_PANE;
		const paneNumber = pane && /^\d+$/.test(pane) ? Number(pane) : undefined;
		const paneRequest = paneNumber === undefined
			? Promise.resolve(undefined)
			: run("zen", ["--socket", socket, "pane", "get", String(paneNumber)], { timeout });
		const [helloResult, paneResult] = await Promise.allSettled([
			run("zen", ["--socket", socket, "hello"], { timeout }),
			paneRequest,
		]);
		if (helloResult.status === "rejected") return;

		const where = paneNumber === undefined ? "a ZenTerm pane" : `ZenTerm pane ${paneNumber} (\`$ZEN_PANE\`)`;
		let helper = "";

		if (paneResult.status === "fulfilled" && paneResult.value !== undefined) {
			try {
				const info = JSON.parse(paneResult.value.stdout);
				const parent = Number.isInteger(info.parent)
					? String(info.parent)
					: typeof info.parent_address === "string" && /^[0-9A-Za-z/._-]+$/.test(info.parent_address)
						? info.parent_address
						: undefined;
				if (parent !== undefined) {
					const who = info.name ? `\`${safeName(info.name)}\`` : `pane ${paneNumber}`;
					helper = `\nYou are helper ${who}, started by pane ${parent}. When done or stuck, report with \`zen pane send --pane ${parent} --enter "<result>"\`, then stop. Put a question about your task to pane ${parent} the same way, not a user question tool, then end your turn: the answer arrives as your next message. A send that prints \`{"queued":true}\` arrives on its own once the user sends or clears their text; don't send it again.`;
				}
			} catch {}
		}

		context = `This session runs in ${where}, the user's terminal. The \`zen\` CLI controls it.${helper}\n\nYour first action after the user's first prompt: load the \`zen\` skill, then run \`zen list --pretty\` to see what is already running before you start anything.`;
	});

	pi.on("before_agent_start", (event) => {
		if (context) event.systemPromptOptions.sections.zenterm = context;
	});
}
