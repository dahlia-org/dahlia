import type { Database } from "bun:sqlite";
import { scanContent } from "../../pi/pi-hermes-skills/guard";
import { skills, type Skill, type SkillDraft, type SkillEntry, type SkillPolicy, type SkillVersion } from "../contract/agents";

export function readSkills(value:string,strict=false):Skill[] {
  try {
    const names:unknown=JSON.parse(value);
    if (Array.isArray(names) && names.length<=16 && new Set(names).size===names.length &&
        names.every(name=>typeof name==="string" && (Object.hasOwn(skills,name) ||
          name.length<=69 && /^user:[a-z0-9]+(?:-[a-z0-9]+)*$/.test(name)))) return names;
  } catch {}
  if (strict) throw new Error("Bot のスキル指定を確認してください。");
  return [];
}

function validate({name,description,instructions,revision}:SkillDraft) {
  if (typeof name!=="string" || !/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(name) || name.length>64 || Object.hasOwn(skills,name)) {
    throw new Error("組み込みと異なる名前を半角英小文字・数字・ハイフンで指定してください（64文字まで）。");
  }
  if (!Number.isSafeInteger(revision) || revision<0 || typeof description!=="string" || !description.trim() ||
      description.length>512 || /[\r\n]/.test(description) || typeof instructions!=="string" || !instructions.trim() || instructions.length>16000) {
    throw new Error("説明は1行512文字以内、手順は16,000文字以内で入力してください。");
  }
  scanContent(description+"\n"+instructions);
  return {name,description,instructions,revision};
}

export class SkillStore {
  constructor(private db:Database, private workspace:string) {}

  list() {
    return this.db.query<SkillEntry, [string]>(`SELECT name,description,max(revision) AS revision,archived,created,coalesce(uses,0) AS uses,
      pinned,locked FROM skill_versions LEFT JOIN skill_usage USING(workspace,name)
      LEFT JOIN skill_state USING(workspace,name) WHERE workspace=? GROUP BY name ORDER BY name`)
      .all(this.workspace).map(item=>({...item,archived:!!item.archived,pinned:!!item.pinned,locked:!!item.locked}));
  }

  setPolicy({name,revision,pinned,locked}:SkillPolicy & {name:string;revision:number}) {
    if (typeof pinned!=="boolean" || typeof locked!=="boolean" || this.version(name).revision!==revision) {
      throw new Error("スキルの設定を確認して開き直してください。");
    }
    this.db.run<[string,string,number,number,number]>(`INSERT INTO skill_state(workspace,name,pinned,locked,activity) VALUES(?,?,?,?,?)
      ON CONFLICT(workspace,name) DO UPDATE SET pinned=excluded.pinned,locked=excluded.locked,
      activity=excluded.activity`,[this.workspace,name,+pinned,+locked,Date.now()]);
  }

  private usedByAgent(name:string) {
    for (const row of this.db.query<{skills:string}, [string]>("SELECT skills FROM agents WHERE workspace=?").iterate(this.workspace)) {
      if (readSkills(row.skills,true).includes(`user:${name}`)) return true;
    }
    return false;
  }

  version(name:string,revision?:number) {
    const item=this.db.query<SkillVersion, [string,string,number|null]>(`SELECT name,description,revision,instructions,archived,created
      FROM skill_versions WHERE workspace=? AND name=? AND revision=coalesce(?,revision) ORDER BY revision DESC LIMIT 1`)
      .get(this.workspace,name,revision ?? null);
    if (!item) throw new Error("スキルが見つかりません。");
    return {...item,archived:!!item.archived};
  }

  proposal(input:SkillDraft) {
    return validate({...input,revision:0});
  }

  save(input:SkillDraft & {archived?:boolean}) {
    const {name,description,instructions,revision}=validate(input);
    const {archived=false}=input;
    if (typeof archived!=="boolean") throw new Error("保管状態が不正です。");
    this.db.transaction(()=>{
      const current=this.db.query<{revision:number}, [string,string]>("SELECT max(revision) AS revision FROM skill_versions WHERE workspace=? AND name=?").get(this.workspace,name);
      if ((current?.revision ?? 0)!==revision) throw new Error("同名のスキルがあります。最新版を開き直してください。");
      if (this.db.query<{"1":number}, [string,string,number]>("SELECT 1 FROM skill_state WHERE workspace=? AND name=? AND (locked OR (pinned AND ?))").get(this.workspace,name,+archived)) throw new Error("先にロックまたは固定を解除してください。");
      if (archived && (!revision || this.usedByAgent(name))) throw new Error("先に Bot のスキル指定を解除してください。");
      this.db.run<[string,string,number|null,string,string,number,number]>("INSERT INTO skill_versions VALUES (?,?,?,?,?,?,?)",[this.workspace,name,revision+1,description,instructions,Number(archived),Date.now()]);
    })();
  }

  instructions(names:Skill[]) {
    if (!Array.isArray(names) || names.length>16 || new Set(names).size!==names.length) throw new Error("スキルは重複なしで16個までです。");
    const body=names.map(name=>{
      if (typeof name==="string" && name.startsWith("user:")) {
        const item=this.version(name.slice(5));
        if (!item.archived) return validate(item).instructions;
      } else if (typeof name==="string" && Object.hasOwn(skills,name)) return skills[name as keyof typeof skills].instructions;
      throw new Error("利用できないスキルです。");
    }).join("\n\n");
    if (body.length>64000) throw new Error("スキルの手順が合計64,000文字を超えます。");
    return body;
  }

  recordUsage(names:Skill[]) {
    for (const name of names) if (name.startsWith("user:")) {
      this.db.run<[string,string]>(`INSERT INTO skill_usage VALUES (?,?,1)
        ON CONFLICT(workspace,name) DO UPDATE SET uses=uses+1`,[this.workspace,name.slice(5)]);
    }
  }
}
