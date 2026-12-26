import { closeSync, constants, existsSync, fstatSync, openSync, readFileSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { managedPiVersion, binaryPath, type Harness, npmRegistry, piVariableLimit, piVariableName, piVariableValue, type PiLaunchSettings, type PiVariable } from "../contract/pi-launch";

const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;

function decode(settings: PiLaunchSettings & {piPath?:string},harness:Harness): PiLaunchSettings {
  const {revision, registry, variables} = settings;
  if (typeof revision !== "string" || !uuid.test(revision) || !Array.isArray(variables) || variables.length > piVariableLimit) throw new Error();
  const ids = new Set<string>();
  const names = new Set<string>();
  const rows = variables.map((row): PiVariable => {
    const {id, name, secret} = row;
    if (typeof id !== "string" || !uuid.test(id) || ids.has(id) || typeof secret !== "boolean" ||
        name !== piVariableName(name,harness) || names.has(name)) throw new Error();
    ids.add(id);
    names.add(name);
    return secret ? {id, name, secret} : {id, name, secret, value: piVariableValue(row.value)};
  });
  // Older Pi records stored a Bun executable in binary. Never run it as Pi.
  const binary=harness==="Pi" ? settings.piPath : settings.binary;
  if (settings.managed!==undefined && (harness!=="Pi" || typeof settings.managed!=="boolean")) throw new Error();
  return {...(binary!==undefined && {binary:binaryPath(binary)}),...(settings.managed!==undefined && {managed:settings.managed}),
    ...(settings.resolvedBinary && {resolvedBinary:binaryPath(settings.resolvedBinary)}),
    revision, registry: npmRegistry(registry), variables: rows};
}

export function piLaunchStore(root: string,harness:Harness="Pi") {
  const file = join(root, harness.toLowerCase()+"-launch.json");
  function read(): PiLaunchSettings {
    const settings=load();
    // Keep existing installations selected when upgrading from before the source switch.
    if (harness==="Pi" && settings.managed===undefined && existsSync(join(root,"runtime","pi",managedPiVersion,"worker.mjs"))) settings.managed=true;
    return settings;
  }
  function load(): PiLaunchSettings {
    try {
      const descriptor = openSync(file, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
      try {
        const info = fstatSync(descriptor);
        if (!info.isFile() || info.nlink !== 1 || (info.mode & 0o077) || info.size > 1024 * 1024) throw new Error();
        return decode(JSON.parse(readFileSync(descriptor, "utf8")),harness);
      } finally { closeSync(descriptor); }
    } catch (reason) {
      if ((reason as NodeJS.ErrnoException).code === "ENOENT") return {revision: "", registry: "", variables: []};
      throw new Error("実行設定を読み込めませんでした。");
    }
  }
  function save(settings: PiLaunchSettings, expected: string) {
    const temporary = `${file}.${crypto.randomUUID()}`;
    try {
      const encode=({binary,...rest}:PiLaunchSettings)=>({...rest,piPath:binary});
      const checked=decode(harness==="Pi" ? encode(settings) : settings,harness);
      writeFileSync(temporary, JSON.stringify(harness==="Pi" ? encode(checked) : checked), {mode: 0o600, flag: "wx", flush: true});
      if (read().revision !== expected) throw new Error();
      renameSync(temporary, file);
    } catch {
      try { unlinkSync(temporary); } catch {}
      throw new Error("実行設定を保存できませんでした。開き直して再試行してください。");
    }
  }
  return {read, save,harness};
}
