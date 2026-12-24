import { $ } from "bun";

const session = process.env.DAHLIA_DEV_SESSION!;
await $`electrobun build --env=dev`;
const [app] = new Bun.Glob("bundle/dev-macos-*/*.app").scanSync({cwd: session, absolute: true, onlyFiles: false});
if (!app) throw new Error("Missing development app");
// Electrobun writes version.json and build.json after postBuild.
await $`codesign --force --sign - ${app}/Contents/MacOS/bun`;
// Match the Swift dev signing identity when available so rebuilds retain TCC grants.
const defaultIdentity = "Developer ID Application: Kazuki Matsuda (XCHHYPN52N)";
const identities = await $`security find-identity -v -p codesigning`.quiet().nothrow();
const selected = process.env.CODESIGN_IDENTITY || defaultIdentity;
const matches = identities.text().split("\n").filter(line => line.includes(`"${selected}"`));
if (matches.length > 1) {
  throw new Error("同名の署名証明書が複数あります。security find-identity -v -p codesigning で対象の SHA-1 フィンガープリントを確認し、CODESIGN_IDENTITY に指定してください。");
}
const identity = process.env.CODESIGN_IDENTITY || (matches.length ? defaultIdentity : "-");
if (identity === "-") console.warn("[dev] アドホック署名では再ビルド後にアクセス権の再許可が必要になる場合があります。CODESIGN_IDENTITY で署名証明書を指定できます。");
await $`codesign --force --timestamp=none --sign ${identity} ${app}`;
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
