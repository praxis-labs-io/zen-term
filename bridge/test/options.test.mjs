import assert from "node:assert/strict";
import { test } from "node:test";
import { readOptions, serverSocket } from "../options.mjs";

const where = (session, env = {}, folders = []) =>
  serverSocket(session, { env, home: "/home/me", uid: 1000, isFolder: (folder) => folders.includes(folder) });

test("the installed ZenTerm's server is the default session's, and another build's is its own", () => {
  assert.equal(where("app"), "/home/me/.local/state/zenterm-server/default/default.sock");
  assert.equal(where("dev-app"), "/home/me/.local/state/zenterm-server/dev-app/dev-app.sock");
  assert.equal(where("app", { XDG_STATE_HOME: "/state" }), "/state/zenterm-server/default/default.sock");
});

test("with a runtime folder the socket is there, also when a login left its variable out", () => {
  assert.equal(where("app", { XDG_RUNTIME_DIR: "/run/me", XDG_STATE_HOME: "/state" }), "/run/me/zenterm-server/default.sock");
  assert.equal(where("app", {}, ["/run/user/1000"]), "/run/user/1000/zenterm-server/default.sock");
});

test("a named socket wins, and an option the bridge does not have is refused", () => {
  assert.equal(readOptions(["--session", "app", "--socket", "/x.sock"]).socket, "/x.sock");
  assert.throws(() => readOptions(["--sesion", "app"]), /--sesion/);
});
