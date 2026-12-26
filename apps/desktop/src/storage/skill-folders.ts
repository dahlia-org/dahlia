import type { Database } from "bun:sqlite";

export function validFolder(name:string) {
  return !!name && name!=="." && name!==".." && !/[\/\\\p{Cc}]/u.test(name) && Buffer.byteLength(name)<=255;
}

// Reserve equivalent spellings even before either folder exists on disk.
const key=(name:string)=>name.normalize("NFD").toLowerCase().normalize("NFD");

export function bindSkillFolders(db:Database,entries:{agent:string;name:string}[]) {
  const taken=new Set(db.query<{name:string}, []>("SELECT name FROM agent_skill_folders").all().map(row=>key(row.name)));
  // A generated fallback must never claim a later entry's existing folder.
  const reserved=new Set(entries.filter(row=>validFolder(row.name)).map(row=>key(row.name)));
  for (const {agent,name} of entries) {
    let folder=name;
    if (!validFolder(folder) || taken.has(key(folder))) {
      folder="agent-"+agent;
      while (!validFolder(folder) || taken.has(key(folder)) || reserved.has(key(folder))) folder="agent-"+crypto.randomUUID();
    }
    db.run<[string,string]>("INSERT INTO agent_skill_folders(agent,name) VALUES (?,?)",[agent,folder]);
    taken.add(key(folder));
  }
}
