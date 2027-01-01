import { UNSEEN } from "./model.mjs";

/**
 * `seen(terminal)`: takes the mark of an unseen turn off an agent that is done, once a person has its screen open.
 */
export function createSeen({ call, agents }) {
  return async function seen(terminal) {
    const isDone = agents().some(({ address, state }) => address === terminal && state === "done");
    if (isDone) await call("terminal.label", { terminal, labels: { [UNSEEN]: "" } });
  };
}
