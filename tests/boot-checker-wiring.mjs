#!/usr/bin/env node
import { spawnSync } from "node:child_process";
import {
  mkdtempSync,
  mkdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const CHECKER =
  process.env.CHECKER ?? join(HERE, "..", "scripts", "check-profile.ts");
const SCRATCH = mkdtempSync(
  join(process.env.TMPDIR ?? tmpdir(), "boot-wiring-"),
);

let failures = 0;
function ok(cond, label, detail = "") {
  if (cond) {
    console.log(`ok: ${label}`);
    return;
  }
  failures += 1;
  console.error(`FAIL: ${label}${detail === "" ? "" : `\n${detail}`}`);
}

function writeFile(path, content) {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, content);
}

// The checker may only use the launcher's public profile-boot entrypoint and
// the public launch-environment snapshot package.  This mock install exposes
// exactly those two modules and records their calls.
const install = join(SCRATCH, "install");
writeFile(
  join(install, "apps/cli/package.json"),
  JSON.stringify({
    name: "@deepseek-ai/dsh",
    exports: { "./profile-boot": "./lib/profile-boot.js" },
  }),
);
writeFile(
  join(install, "apps/cli/node_modules/@deepseek-ai/dsh-app-boot/package.json"),
  JSON.stringify({
    name: "@deepseek-ai/dsh-app-boot",
    exports: { ".": "./lib/index.js" },
  }),
);
writeFile(
  join(install, "apps/cli/node_modules/@deepseek-ai/dsh-app-boot/lib/index.js"),
  `import { appendFileSync } from "node:fs";
const log = (record) => appendFileSync(process.env.MOCK_LOG, JSON.stringify(record) + "\\n");
export function loadLayeredEnv(bin) {
  log({ call: "loadLayeredEnv", bin });
  return { get: () => undefined, getFrom: () => undefined };
}
`,
);
writeFile(
  join(install, "apps/cli/lib/profile-boot.js"),
  `import { appendFileSync } from "node:fs";
const log = (record) => appendFileSync(process.env.MOCK_LOG, JSON.stringify(record) + "\\n");
export async function runProfile(options) {
  log({ call: "runProfile", profile: options.profile, args: options.args, patchFiles: options.patchFiles, hasGet: typeof options.environment?.get === "function", home: process.env.DSH_HOME });
  if (process.env.MOCK_MODE === "profile-fails") throw new Error("mock profile boot failed");
  if (process.env.MOCK_MODE === "exit-nonzero") process.exitCode = 7;
  return {
    shutdown: {
      async shutdown(code) {
        log({ call: "shutdown", code });
        if (process.env.MOCK_MODE === "shutdown-fails") throw new Error("mock shutdown failed");
      },
    },
  };
}
`,
);

function makeHome() {
  const home = join(SCRATCH, `home-${Math.random().toString(16).slice(2)}`);
  mkdirSync(home, { recursive: true });
  return home;
}

function runChecker(args, mode = "ok") {
  const log = join(
    SCRATCH,
    `calls-${Math.random().toString(16).slice(2)}.jsonl`,
  );
  writeFileSync(log, "");
  const result = spawnSync(process.execPath, [CHECKER, ...args], {
    encoding: "utf8",
    timeout: 30_000,
    env: { ...process.env, MOCK_LOG: log, MOCK_MODE: mode },
  });
  let calls = [];
  try {
    calls = readFileSync(log, "utf8")
      .split("\n")
      .filter(Boolean)
      .map((line) => JSON.parse(line));
  } catch {
    /* start-up failures may happen before the first log line */
  }
  return { ...result, calls };
}

try {
  {
    const home = makeHome();
    const result = runChecker([install, "web", home, "--port", "0"]);
    const order = result.calls.map((call) => call.call);
    ok(result.status === 0, "happy path exits 0", result.stderr);
    ok(result.stdout.includes("CHECK-OK"), "happy path prints CHECK-OK");
    ok(
      JSON.stringify(order) ===
        JSON.stringify(["loadLayeredEnv", "runProfile", "shutdown"]),
      "happy path uses only public entrypoints",
      `got ${order.join(" -> ")}`,
    );
    const run = result.calls.find((call) => call.call === "runProfile");
    ok(run?.profile === "web", "profile name is forwarded");
    ok(
      JSON.stringify(run?.args) === JSON.stringify(["--port", "0"]),
      "app args are forwarded",
    );
    ok(
      JSON.stringify(run?.patchFiles) === "[]",
      "checker carries no patch overlays",
    );
    ok(run?.home === home, "DSH_HOME is set before the launcher runs");
    ok(
      run?.hasGet === true,
      "launcher receives the layered environment snapshot",
    );
    const loaded = result.calls.find((call) => call.call === "loadLayeredEnv");
    ok(loaded?.bin === "dsh", "layered environment is loaded for dsh");
    const shutdown = result.calls.find((call) => call.call === "shutdown");
    ok(shutdown?.code === 0, "shutdown is requested with code 0");
  }

  {
    const result = runChecker([install, "web", makeHome()], "exit-nonzero");
    ok(
      result.status === 7,
      "app-requested nonzero exit is preserved",
      result.stderr,
    );
    ok(
      !result.stdout.includes("CHECK-OK"),
      "app-requested nonzero exit does not print CHECK-OK",
    );
    ok(
      result.stderr.includes("app requested exit 7"),
      "app-requested exit is reported",
    );
  }

  {
    const result = runChecker([install, "web", makeHome()], "profile-fails");
    ok(result.status === 1, "profile boot failure exits 1", result.stderr);
    ok(
      !result.stdout.includes("CHECK-OK"),
      "profile boot failure does not print CHECK-OK",
    );
    ok(
      result.stderr.includes("mock profile boot failed"),
      "profile boot error is reported",
    );
  }

  {
    const result = runChecker([install, "web", makeHome()], "shutdown-fails");
    ok(result.status === 1, "shutdown failure exits 1", result.stderr);
    ok(
      !result.stdout.includes("CHECK-OK"),
      "shutdown failure does not print CHECK-OK",
    );
    ok(
      result.stderr.includes("mock shutdown failed"),
      "shutdown error is reported",
    );
  }

  {
    const result = runChecker([install, "web"]);
    ok(result.status === 2, "missing arguments exit 2");
    ok(result.stderr.includes("usage: check-profile.mjs"), "usage is printed");
  }
} finally {
  rmSync(SCRATCH, { recursive: true, force: true });
}

if (failures > 0) {
  console.error(`\nboot-checker-wiring: ${failures} failure(s)`);
  process.exit(1);
}
console.log("\nboot-checker-wiring: public entrypoint wiring passed");
