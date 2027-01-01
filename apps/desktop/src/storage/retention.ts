import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { lstatSync, readdirSync, unlinkSync } from "node:fs";
import { join } from "node:path";

type Plan = {recording:string; identity:string; pending:number; completed:number; position:number};
export type AudioSnapshot = Readonly<{identity:string; managed:boolean}>;
const pageSize = 20;

function identity(path:string, directory:boolean) {
  const stat = lstatSync(path,{bigint:true});
  if (!(directory ? stat.isDirectory() : stat.isFile())) throw new Error("録音ファイルを確認できません。");
  return `${stat.dev}:${stat.ino}:${stat.birthtimeNs}${directory ? "" : `:${stat.size}:${stat.mtimeNs}`}`;
}

function snapshot(root:string, recording:string) {
  if (!/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(recording)) throw new Error("不正な録音 ID です。");
  const parent = identity(root,true);
  const dir = join(root,recording);
  const folder = identity(dir,true);
  const files:Record<string,string> = {};
  let managed = true;
  for (const name of readdirSync(dir).sort()) {
    if (!/^(?:(?:mic|system)(?:-\d+)?\.(?:caf|start)|mic(?:-\d+)?\.echo|capture\.end|speech\.languages|echo\.enabled)$/.test(name)) {
      managed = false;
      continue;
    }
    files[name] = identity(join(dir,name),false);
  }
  return {state:{parent,folder,files},managed};
}

type AudioState = ReturnType<typeof snapshot>["state"];

export function readAudioIdentity(raw:string):AudioState {
  const saved:unknown = JSON.parse(raw);
  const files = (saved as {files?:unknown} | null)?.files;
  if (!saved || typeof saved!=="object" || typeof (saved as AudioState).parent!=="string" || typeof (saved as AudioState).folder!=="string" ||
    !files || typeof files!=="object" || Array.isArray(files) || Object.values(files).some(value=>typeof value!=="string")) {
    throw new Error("録音ファイルの記録が不正です。");
  }
  return saved as AudioState;
}

export class AudioRetention {
  private cursor?: Pick<Plan,"pending"|"completed"|"position">;

  constructor(private db:Database,private root:string) {}

  inspect(recording:string): AudioSnapshot {
    try {
      const {state,managed} = snapshot(this.root,recording);
      return {identity:JSON.stringify(state),managed};
    } catch {
      throw new Error("録音ファイルを確認できません。録音先を確認して再試行してください。");
    }
  }

  verify(recording:string, before:AudioSnapshot) {
    const after = this.inspect(recording);
    if (after.identity !== before.identity) throw new Error("文字起こし中に録音ファイルが変わりました。元の音声を確認して再試行してください。");
    return before.managed && after.managed ? before.identity : undefined;
  }

  retry(recording:string) {
    if (this.db.query<{"1":number}, [InputId<"recording">]>("SELECT 1 FROM audio_retention WHERE recording=? AND pending=1").get(recording)) {
      throw new Error("音声を削除中です。");
    }
    this.db.run<[InputId<"recording">]>("DELETE FROM audio_retention WHERE recording=?",[recording]);
  }

  completed(recording:string,time:number,verified:string) {
    this.db.run<[number,string,string]>(`INSERT OR REPLACE INTO audio_retention(recording,completed,identity)
      SELECT id,max(ended,?),? FROM recordings WHERE id=? AND status='finished' AND ended IS NOT NULL`,
      [time,verified,recording]);
  }

  expire(days:number,now:number) {
    const cursor = this.cursor;
    const expired = this.db.query<Plan, [number,number,number|null,number|null,number|null,number]>(`
      SELECT recording,identity,pending,completed,rowid position FROM audio_retention
      WHERE (pending=1 OR (?1 > 0 AND completed <= ?2))
        AND (?3 IS NULL OR (-pending,completed,rowid) > (-?3,?4,?5))
      ORDER BY pending DESC,completed,rowid LIMIT ?6`).all(days,now-days*86400000,
        cursor?.pending ?? null,cursor?.completed ?? null,cursor?.position ?? null,pageSize+1);
    const more = expired.length>pageSize;
    if (more) expired.pop();
    const last = expired.at(-1);
    this.cursor = more && last ? {pending:last.pending,completed:last.completed,position:last.position} : undefined;
    for (const plan of expired) {
      try { this.remove(plan); } catch { continue; }
    }
  }

  private remove({recording,identity:expected,pending}:Plan) {
    const {state:current,managed} = snapshot(this.root,recording);
    if (!managed) return;
    const saved = readAudioIdentity(expected);
    if (current.parent!==saved.parent || current.folder!==saved.folder) return;
    if (!pending && JSON.stringify(current)!==expected) return;
    const names = Object.keys(current.files);
    if (names.some(name=>current.files[name]!==saved.files[name])) return;
    this.db.run<[InputId<"recording">]>("UPDATE audio_retention SET pending=1 WHERE recording=?",[recording]);
    const dir = join(this.root,recording);
    for (const name of names) {
      const path = join(dir,name);
      if (identity(this.root,true)!==saved.parent || identity(dir,true)!==saved.folder || identity(path,false)!==saved.files[name]) return;
      unlinkSync(path);
    }
    const {state:after,managed:clean} = snapshot(this.root,recording);
    if (!clean || after.parent!==saved.parent || after.folder!==saved.folder || Object.keys(after.files).length) return;
    this.db.transaction(()=>{
      this.db.run<[InputId<"recording">]>("DELETE FROM audio_segments WHERE recording=?",[recording]);
      this.db.run<[InputId<"recording">]>("DELETE FROM audio_retention WHERE recording=?",[recording]);
    })();
  }
}
