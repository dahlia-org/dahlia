import { $ } from "bun";
import { join } from "node:path";

export function updateConfiguration(channel?: string, feed?: string, key?: string) {
  if (channel !== "stable" && channel !== "canary") return;
  if (!feed && !key) return;
  const url = feed && new URL(feed);
  if (!url || url.protocol !== "https:" || url.username || url.password || !key || !/^[A-Za-z0-9+/]{43}=$/.test(key)) {
    throw new Error("An HTTPS Electrobun appcast and its Sparkle public key are required together.");
  }
  return {SUFeedURL: url.href, SUPublicEDKey: key, SUEnableAutomaticChecks: false, SUAutomaticallyUpdate: false,
    SUAllowsAutomaticUpdates: false, SURequireSignedFeed: true, SUVerifyUpdateBeforeExtraction: true};
}

export async function bundleUpdates(contents: string) {
  const config = updateConfiguration(process.env.ELECTROBUN_BUILD_ENV, process.env.DAHLIA_DESKTOP_APPCAST, process.env.DAHLIA_DESKTOP_PUBLIC_KEY);
  if (!config) return;
  const packageDir = join(import.meta.dir, "../desktop-updates");
  await $`swift build --package-path ${packageDir} -c release --product DahliaUpdates`;
  const products = (await $`swift build --package-path ${packageDir} -c release --show-bin-path`.text()).trim();
  const frameworks = join(contents,"Frameworks");
  await $`mkdir -p ${frameworks}`;
  await $`ditto ${join(products,"Sparkle.framework")} ${join(frameworks,"Sparkle.framework")}`;
  await $`cp ${join(products,"libDahliaUpdates.dylib")} ${frameworks}/`;
  await $`cp ${packageDir}/.build/artifacts/sparkle/Sparkle/LICENSE ${contents}/Resources/Sparkle-LICENSE.txt`;
  for (const [key, value] of Object.entries(config)) {
    await $`plutil -replace ${key} ${typeof value === "boolean" ? "-bool" : "-string"} ${String(value)} ${contents}/Info.plist`;
  }
}
