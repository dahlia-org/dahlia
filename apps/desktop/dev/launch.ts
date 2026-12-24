import { $ } from "bun";

const session = process.env.DAHLIA_DEV_SESSION!;
await $`electrobun build --env=dev`;
const [app] = new Bun.Glob("bundle/dev-macos-*/*.app").scanSync({cwd: session, absolute: true, onlyFiles: false});
if (!app) throw new Error("Missing development app");
// Electrobun writes version.json and build.json after postBuild.
await $`codesign --force --sign - ${app}/Contents/MacOS/bun`;
await $`codesign --force --sign - ${app}`;
await $`codesign --verify ${app}`;
// LaunchServices needs a file path even when the terminal output is a pipe.
const stdout = `${session}/stdout`;
const stderr = `${session}/stderr`;
await Promise.all([Bun.write(stdout, ""), Bun.write(stderr, "")]);
const output = Bun.spawn(["tail", "-q", "-f", stdout, stderr], {stdout: "inherit"});
try {
  await $`open -nW --stdout ${stdout} --stderr ${stderr} ${app}`;
} finally {
  output.kill();
  await output.exited;
}
