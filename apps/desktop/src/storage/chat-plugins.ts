import type { Database } from "bun:sqlite";
import { scanContent } from "../../pi/pi-hermes-skills/guard";
import { pluginLimit, pluginResourceLimit, pluginSizeLimit, pluginTextLimit, type PluginCommand, type PluginInfo, type PluginPackage } from "../contract/chat-plugins";

const changed = "プラグインの状態が変わりました。一覧を更新してください。";

export function validatePlugin(contents:PluginPackage) {
  const {resources} = contents;
  if (!resources.length || resources.length > pluginResourceLimit || Buffer.byteLength(JSON.stringify(contents)) > pluginSizeLimit) {
    throw new Error("プラグインの項目数またはサイズが上限を超えています。");
  }
  try {
    for (const {body,description,name} of resources) {
      if (!body.trim() || body.length > pluginTextLimit) throw new Error();
      scanContent(`${name}\n${description}\n${body}`);
    }
  } catch { throw new Error("安全に読み込めない手順が含まれているため、追加できません。"); }
}

export class ChatPlugins {
  constructor(private db:Database) {}

  count() {
    return this.db.query<{count:number}, []>("SELECT count(*) AS count FROM chat_plugins").get()!.count;
  }

  list(): PluginInfo[] {
    return this.db.query<Omit<PluginInfo,"enabled"> & {enabled:number}, []>(`SELECT plugin.id,plugin.name,plugin.source,plugin.version,plugin.enabled,
      sum(entry.kind='skill') AS skills,sum(entry.kind='prompt') AS prompts FROM chat_plugins plugin
      JOIN chat_plugin_entries entry ON entry.plugin=plugin.id GROUP BY plugin.id ORDER BY plugin.name`).all()
      .map(row => ({...row, enabled:!!row.enabled}));
  }

  install(source:string, contents:PluginPackage) {
    validatePlugin(contents);
    return this.db.transaction(() => {
      if (this.count() >= pluginLimit) throw new Error("プラグインは32件までです。");
      if (this.list().some(item => item.source === source || item.name === contents.name)) throw new Error("同じプラグインが追加されています。");
      const id = crypto.randomUUID();
      this.db.run<[string,string,string,string]>("INSERT INTO chat_plugins(id,name,source,version,enabled) VALUES(?,?,?,?,1)", [id, contents.name, source, contents.version]);
      for (const item of contents.resources) {
        this.db.run<[string,string,string,string,string,string]>("INSERT INTO chat_plugin_entries(id,plugin,kind,name,description,body) VALUES(?,?,?,?,?,?)",
          [crypto.randomUUID(), id, item.kind, item.name, item.description, item.body]);
      }
      return this.list();
    })();
  }

  change(id:string, action:"enable"|"disable"|"remove", expected:boolean) {
    if (typeof id !== "string" || typeof expected !== "boolean" || !["enable","disable","remove"].includes(action)) throw new Error(changed);
    const result = action === "remove" ? this.db.run<[string,number]>("DELETE FROM chat_plugins WHERE id=? AND enabled=?", [id, +expected])
      : this.db.run<[number,string,number]>("UPDATE chat_plugins SET enabled=? WHERE id=? AND enabled=?", [+(action === "enable"), id, +expected]);
    if (!result.changes) throw new Error(changed);
    return this.list();
  }

  commands(): PluginCommand[] {
    return this.db.query<PluginCommand, []>(`SELECT entry.id,plugin.name AS plugin,entry.kind,entry.name,entry.description
      FROM chat_plugin_entries entry JOIN chat_plugins plugin ON plugin.id=entry.plugin
      WHERE plugin.enabled=1 ORDER BY plugin.name,entry.kind,entry.name`).all();
  }

  text(id:string) {
    const current = this.db.query<{body:string}, [string]>(`SELECT body FROM chat_plugin_entries entry
      JOIN chat_plugins plugin ON plugin.id=entry.plugin WHERE plugin.enabled=1 AND entry.id=?`).get(id);
    if (!current) throw new Error(changed);
    return current.body;
  }
}
