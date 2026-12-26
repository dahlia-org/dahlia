import type { Database } from "bun:sqlite";
import { closeSync, lstatSync, openSync, readSync } from "node:fs";
import { backupChanged } from "../contract/backups";

type Table = readonly [string, string, string?];

function pageSize(table:string) {
  switch (table) {
    case "screenshots": case "shot_edits": return 2;
    case "meetings": case "document_versions": case "meeting_notes": return 32;
    default: return 512;
  }
}

function* copyTables(db:Database, workspace:string, tables:readonly Table[]) {
  for (const [table,columns,filter="meeting IN (SELECT id FROM snapshot.meetings)"] of tables) {
    db.run(`CREATE TABLE snapshot.${table} AS SELECT ${columns} FROM main.${table} LIMIT 0`);
    const limit=pageSize(table);
    const insert=`INSERT INTO snapshot.${table}(rowid,${columns}) SELECT rowid,${columns} FROM main.${table}`;
    // Reserve ?1 for workspace even when a child table is scoped by a snapshot subquery.
    let after:number|bigint|undefined;
    for (;;) {
      const result = after===undefined
        ? db.run<[string,number]>(`${insert} WHERE ${filter} ORDER BY rowid LIMIT ?2`,[workspace,limit])
        : db.run<[string,number,number|bigint]>(`${insert} WHERE ${filter} AND rowid>?3 ORDER BY rowid LIMIT ?2`,[workspace,limit,after]);
      yield;
      if (result.changes<limit) break;
      after=result.lastInsertRowid;
    }
  }
}

export async function copySnapshot(db:Database, workspace:string, tables:readonly Table[], path:string, check:()=>void) {
  const changes=db.query<{count:number}, []>("SELECT total_changes() AS count");
  db.run("ATTACH DATABASE ? AS snapshot",[path]);
  try {
    let deadline=0;
    for (const _page of copyTables(db,workspace,tables)) {
      if (performance.now()<deadline) continue;
      const before=changes.get()!.count;
      await Bun.sleep(0);
      check();
      if (changes.get()!.count!==before) throw new Error(backupChanged);
      deadline=performance.now()+4;
    }
  } finally { db.exec("DETACH DATABASE snapshot"); }
}

export async function backupDigest(path:string, check:()=>void) {
  const before=lstatSync(path);
  const file=openSync(path,"r");
  const hash=new Bun.CryptoHasher("sha256");
  const buffer=Buffer.alloc(1024*1024);
  try {
    let deadline=performance.now()+4;
    for (;;) {
      const size=readSync(file,buffer);
      if (!size) break;
      hash.update(buffer.subarray(0,size));
      if (performance.now()>=deadline) {
        await Bun.sleep(0);
        check();
        deadline=performance.now()+4;
      }
    }
    const after=lstatSync(path);
    if (before.ino!==after.ino || before.dev!==after.dev || before.ctimeMs!==after.ctimeMs || before.size!==after.size) {
      throw new Error(backupChanged);
    }
    return hash.digest("hex");
  } finally { closeSync(file); }
}
