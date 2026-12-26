import { binaryPath, type Harness, npmRegistry, piVariableLimit, piVariableName, piVariableValue, type PiLaunchChange, type PiLaunchRequests, type PiLaunchSettings, type PiVariable } from "../contract/pi-launch";
import { externalPi } from "../platform/external-pi";
import { RuntimeUnavailable } from "../contract/provider";
import type { Handlers } from "../contract/request";
import type { piSecrets } from "../platform/pi-secrets";
import type { piLaunchStore } from "../storage/pi-launch";

type Secrets = ReturnType<typeof piSecrets>;
type Store = ReturnType<typeof piLaunchStore>;
const conflict = "実行設定が変更されました。開き直して再試行してください。";
const readFailure = "キーチェーンから環境変数を読み込めません。アクセス権を確認するか、値を再設定してください。";

function editVariables(harness:Harness,rows: PiVariable[], change: Exclude<PiLaunchChange, {action: "registry"|"binary"|"managed"}>) {
  const previous = rows.find(row => row.id === change.id);
  if (change.id !== undefined && !previous) throw new Error(conflict);
  if (change.action === "remove" && previous) {
    return {variables: rows.filter(row => row !== previous), previous, next: undefined};
  }
  if (change.action !== "set" || typeof change.secret !== "boolean") throw new Error(conflict);
  const name = piVariableName(change.name,harness);
  const value = piVariableValue(change.value);
  if (!previous && rows.length >= piVariableLimit) throw new Error("環境変数は32件までです。");
  if (rows.some(row => row !== previous && row.name === name)) throw new Error("同じ名前の環境変数がすでにあります。");
  const id = previous?.id ?? crypto.randomUUID();
  const row: PiVariable = change.secret ? {id, name, secret: true} : {id, name, secret: false, value};
  const variables = previous ? rows.map(item => item === previous ? row : item) : [...rows, row];
  return {variables, previous, next: change.secret ? {id, value} : undefined};
}

async function saveVariable(store: Store, secrets: Secrets, current: PiLaunchSettings, change: Exclude<PiLaunchChange, {action: "registry"|"binary"|"managed"}>) {
  const {variables, previous, next} = editVariables(store.harness,current.variables, change);
  const updated = {...current, revision: crypto.randomUUID(), variables};
  const key = next?.id ?? (previous?.secret ? previous.id : undefined);
  if (!key) {
    store.save(updated, current.revision);
    return updated;
  }
  let original: string | null = null;
  try {
    if (previous?.secret) original = await secrets.get(key);
    if (next) await secrets.set(key, next.value);
    else if (original !== null && !await secrets.remove(key)) throw new Error();
  } catch { throw new Error("キーチェーンを更新できません。アクセス権を確認して再試行してください。"); }
  try { store.save(updated, current.revision); }
  catch (reason) {
    try {
      if (original !== null) await secrets.set(key, original);
      else if (next && !await secrets.remove(key)) throw new Error();
    } catch { throw new Error("キーチェーンの変更を元に戻せません。環境変数を再設定してください。"); }
    throw reason;
  }
  return updated;
}

export function piLaunch(store: Store, secrets: Secrets) {
  let changing = false;
  const handlers: Handlers<PiLaunchRequests> = {
    piLaunchSettings: () => store.read(),
    async changePiLaunch({revision, change}) {
      const current = store.read();
      if (changing || current.revision !== revision || !change) throw new Error(conflict);
      if (change.action==="managed") {
        if (store.harness!=="Pi" || typeof change.managed!=="boolean") throw new Error(conflict);
        const updated={...current,managed:change.managed,revision:crypto.randomUUID()};
        store.save(updated,revision);
        return updated;
      }
      if (change.action === "registry" || change.action === "binary") {
        if (change.action==="registry" && store.harness!=="Pi") throw new Error(conflict);
        const patch=change.action==="binary" ? {binary:binaryPath(change.binary),resolvedBinary:undefined} : {registry:npmRegistry(change.registry)};
        if (patch.binary && store.harness==="Pi") await externalPi(patch.binary);
        if (patch.binary && !Bun.which(patch.binary)) throw new Error("実行ファイルを確認してください。");
        const updated = {...current,...patch,revision: crypto.randomUUID()};
        store.save(updated, revision);
        return updated;
      }
      changing = true;
      try { return await saveVariable(store, secrets, current, change); }
      finally { changing = false; }
    },
  };
  async function environment() {
    if (changing) throw new Error(conflict);
    const {revision, variables} = store.read();
    const result: Record<string, string> = Object.create(null);
    for (const row of variables) {
      if (!row.secret) result[row.name] = row.value;
      else {
        try { result[row.name] = piVariableValue(await secrets.get(row.id) ?? ""); }
        catch { throw new RuntimeUnavailable(readFailure); }
      }
    }
    if (changing || revision !== store.read().revision) throw new Error(conflict);
    return result;
  }
  function summary() {
    try {
      const {registry, variables} = store.read();
      return {customRegistry: !!registry, variableCount: variables.length};
    } catch { return undefined; }
  }
  function resolveBinary(binary:string,revision:string) {
    const current=store.read();
    if (current.revision!==revision || changing) throw new Error(conflict);
    const resolvedBinary=current.binary===binary ? undefined : binaryPath(binary);
    if (current.resolvedBinary!==resolvedBinary) store.save({...current,resolvedBinary,revision:crypto.randomUUID()},revision);
  }
  return {handlers, environment, summary, resolveBinary, read:store.read, registry: () => store.read().registry};
}
