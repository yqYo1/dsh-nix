#!/usr/bin/env node
// @ts-nocheck
import { createRequire } from "node:module";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const [install, name, home, ...args] = process.argv.slice(2);
if (!install || !name || !home) {
  console.error(
    "usage: check-profile.mjs <dsh-install> <profile-name> <dsh-home> [args...]",
  );
  process.exit(2);
}
process.env.DSH_HOME = home;

// Use the launcher's public entrypoint.  The previous implementation imported
// app-boot's private boot/createRuntimeResolution exports and reproduced
// runProfile's setup; that made the checker diverge whenever the launcher
// changed.  The checker only needs the real profile composition to settle,
// then dispose the tree afterwards.  App arguments are forwarded.
const requireFromInstall = createRequire(
  join(install, "apps/cli/package.json"),
);
const entry = requireFromInstall.resolve("@deepseek-ai/dsh/profile-boot");
const appBoot = requireFromInstall.resolve("@deepseek-ai/dsh-app-boot");
const { loadLayeredEnv } = await import(pathToFileURL(appBoot).href);
const { runProfile } = await import(pathToFileURL(entry).href);
// Keep the same process/project-env/user-env layering as the launcher.  The
// previous hand-built process-only snapshot silently ignored .env files.
const environment = loadLayeredEnv("dsh");

let app;
try {
  app = await runProfile({
    profile: name,
    patchFiles: [],
    args,
    environment,
  });
} catch (error) {
  console.error(error);
  process.exit(1);
}
try {
  await app.shutdown.shutdown(0);
} catch (error) {
  console.error(error);
  process.exit(1);
}
// runProfile forwards a plugin's appExit through the same shutdown controller.
// Preserve a non-zero request instead of masking it with our own clean exit.
if (typeof process.exitCode === "number" && process.exitCode !== 0) {
  console.error(
    `dsh: profile check failed: app requested exit ${process.exitCode}`,
  );
  process.exit(process.exitCode);
}
console.log("CHECK-OK");
process.exit(0);
