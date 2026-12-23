import { constants, closeSync, fstatSync, mkdirSync, openSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { webKeys, type WebKey } from "../contract/web-access";

type Configuration = {search:boolean; keys:Partial<Record<WebKey,string>>};
const unavailable = "Web の設定を読み込めません。ファイルとアクセス権を確認してください。";

export function webSettingsStore(directory:string) {
  const path = join(directory,"web-search.json");

  function read():Configuration {
    let handle:number | undefined;
    try {
      handle = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
      const info = fstatSync(handle);
      if (!info.isFile() || info.size > 65_536 || info.mode & 0o077) throw new Error();
      const value = JSON.parse(readFileSync(handle, "utf8"));
      if (typeof value?.webSearch?.enabled !== "boolean" || Object.keys(value.webSearch).length !== 1 ||
          Object.keys(value).some(key => key !== "webSearch" && !webKeys.includes(key as WebKey))) throw new Error();
      const keys:Configuration["keys"] = {};
      for (const key of webKeys) {
        if (!Object.hasOwn(value,key)) continue;
        if (typeof value[key] !== "string" || !value[key].trim()) throw new Error();
        keys[key] = value[key];
      }
      return {search:value.webSearch.enabled,keys};
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") return {search:false,keys:{}};
      throw new Error(unavailable);
    } finally { if (handle !== undefined) closeSync(handle); }
  }

  function save({search,keys}:Configuration) {
    const temporary = `${path}.${crypto.randomUUID()}`;
    try {
      mkdirSync(directory,{mode:0o700,recursive:true});
      writeFileSync(temporary, JSON.stringify({webSearch:{enabled:search},...keys}), {mode:0o600,flag:"wx"});
      renameSync(temporary,path);
    } catch {
      rmSync(temporary,{force:true});
      throw new Error("Web の設定を保存できません。アクセス権を確認してください。");
    }
  }

  return {read,save};
}
