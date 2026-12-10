import { execFile } from "node:child_process";
import { promisify } from "node:util";

const run = promisify(execFile);
const timeout = 4000;

export default function zenTerm(pi) {
	let context;

	pi.on("session_start", async () => {
		context = undefined;
		if (!process.env.HC_TERMINAL_ID) return;
		try {
			const { stdout } = await run("zen", ["context", "--agent", "pi"], { timeout });
			context = stdout.trim() || undefined;
		} catch {}
	});

	pi.on("before_agent_start", (event) => {
		if (context) event.systemPromptOptions.sections.zenterm = context;
	});
}
