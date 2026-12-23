import { npmRegistry, piVariableLimit, piVariableName, piVariableValue, type PiLaunchChange, type PiLaunchRequests, type PiLaunchSettings, type PiVariable } from "../contract/pi-launch";
import type { Handlers } from "../contract/request";
import type { piSecrets } from "../platform/pi-secrets";
import type { piLaunchStore } from "../storage/pi-launch";

type Secrets = ReturnType<typeof piSecrets>;
type Store = ReturnType<typeof piLaunchStore>;
const conflict = "Pi の実行設定が変更されました。開き直して再試行してください。";
const readFailure = "キーチェーンから環境変数を読み込めません。アクセス権を確認するか、値を再設定してください。";

function editVariables(rows: PiVariable[], change: Exclude<PiLaunchChange, {action: "registry"}>) {
  const previous = rows.find(row => row.id === change.id);
  if (change.id !== undefined && !previous) throw new Error(conflict);
  if (change.action === "remove" && previous) {
    return {variables: rows.filter(row => row !== previous), previous, next: undefined};
  }
  if (change.action !== "set" || typeof change.secret !== "boolean") throw new Error(conflict);
  const name = piVariableName(change.name);
  const value = piVariableValue(change.value);
  if (!previous && rows.length >= piVariableLimit) throw new Error("環境変数は32件までです。");
  if (rows.some(row => row !== previous && row.name === name)) throw new Error("同じ名前の環境変数がすでにあります。");
  const id = previous?.id ?? crypto.randomUUID();
  const row: PiVariable = change.secret ? {id, name, secret: true} : {id, name, secret: false, value};
  const variables = previous ? rows.map(item => item === previous ? row : item) : [...rows, row];
  return {variables, previous, next: change.secret ? {id, value} : undefined};
}

async function saveVariable(store: Store, secrets: Secrets, current: PiLaunchSettings, change: Exclude<PiLaunchChange, {action: "registry"}>) {
  const {variables, previous, next} = editVariables(current.variables, change);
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
      if (change.action === "registry") {
        const updated = {...current, registry: npmRegistry(change.registry), revision: crypto.randomUUID()};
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
        catch { throw new Error(readFailure); }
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
  return {handlers, environment, summary, registry: () => store.read().registry};
}
