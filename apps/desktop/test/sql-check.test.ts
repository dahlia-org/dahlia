import { expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { checkSql } from "../dev/check-sql";

function check(statement:string) {
  const dir=mkdtempSync(join(tmpdir(),"dahlia-sql-"));
  const file=join(dir,"sample.ts");
  try {
    writeFileSync(file,`import type { Database } from "bun:sqlite";
      declare const db: Database, filter: boolean;
      ${statement}`);
    return checkSql([file]);
  } finally { rmSync(dir,{recursive:true,force:true}); }
}

test("SQLite checks both branches, repeated slots, binding counts and projected columns", () => {
  expect(check('const sql=filter ? "SELECT title FROM meetings WHERE id=?1 OR workspace=?1" : "SELECT title FROM meetings WHERE id=?"; db.query<{title:string}, [string]>(sql)'))
    .toEqual({calls:1,variants:2});
  expect(()=>check('db.query<{title:string}, []>(filter ? "SELECT title FROM meetings" : "SELECT typo FROM meetings")')).toThrow("no such column");
  expect(()=>check('db.run<[string]>("DELETE FROM meetings WHERE id=? AND workspace=?",["m"])')).toThrow("parameters");
  expect(()=>check('db.prepare<{title:string}, []>("SELECT title AS name FROM meetings")')).toThrow("Missing result column title");
  expect(()=>check('db.query<{id:string}, []>("SELECT id,id FROM meetings")')).toThrow("Duplicate result columns");
});

test("SQL checks expand both operands of numeric additions",()=>{
  for (const sum of ["index+1","1+index"]) {
    expect(()=>check('const index=filter ? 0 : 1; db.query<{id:string},[string]>(`SELECT id FROM meetings WHERE id=?${'+sum+'}`)')).toThrow("parameters");
  }
  expect(()=>check('db.query<{id:string},[]>("SELECT id FROM " + "meetings")')).toThrow("numeric");
});

test("SQL checks reject reassigned SQL even through a const alias", () => {
  expect(()=>check(`
    let sql="SELECT id FROM meetings WHERE id=?";
    if (filter) sql+=" AND workspace=?";
    const statement=sql;
    db.query<{id:string}, [string]>(statement);
  `)).toThrow("const");
});

test("SQL checks reject mutable object properties in statements and fragments", () => {
  expect(()=>check(`
    const q={sql:"SELECT id FROM meetings"};
    q.sql="SELECT typo FROM meetings";
    db.query<{id:string}, []>(q.sql);
  `)).toThrow("q.sql");
  expect(()=>check(`
    const q={column:"id"};
    q.column="typo";
    const column=q.column;
    db.query<{id:string}, []>(\`SELECT \${column} FROM meetings\`);
  `)).toThrow("q.column");
});

test("SQL checks distinguish control statements from similarly named variables", () => {
  const setup=`
    db.exec("BEGIN");
    db.exec(\`CREATE TABLE \${filter ? "a" : "b"} (id TEXT)\`);
    db.exec("ROLLBACK");
    db.query<{id:string}, []>("SELECT id FROM meetings");
  `;
  expect(()=>check(setup+'const drop="SELECT typo FROM meetings"; db.query<{id:string}, []>(drop)')).toThrow("no such column");
  expect(check(setup+'const begin="SELECT id FROM projects"; db.query<{id:string}, []>(begin)'))
    .toEqual({calls:2,variants:2});
});

test("SQL checks include narrowed database interfaces and ignore unrelated query methods", () => {
  const setup=`
    db.query<{id:string}, []>("SELECT id FROM meetings");
    const reader:Pick<Database,"query">=db;
    interface Writer { run:Database["run"] }
    declare const writer:Database|Writer;
    const index={query(text:string){return text}};
    index.query("not SQL");
  `;
  expect(()=>check(setup+'reader.query<{id:string}, []>("SELECT id FROM missing_table")')).toThrow("no such table");
  expect(()=>check(setup+'writer.run<[string]>("DELETE FROM meetings WHERE id=? AND workspace=?",["m"])')).toThrow("parameters");
  expect(check(setup+'reader.query<{id:string}, []>("SELECT id FROM meetings")')).toEqual({calls:2,variants:2});
});

test("SQL checks cannot discard nullable fragments or statements after control SQL",()=>{
  const valid='db.query<{id:string}, []>("SELECT id FROM meetings");';
  expect(()=>check('const col=filter ? "id" : null; db.query<{id:string}, []>(`SELECT ${col} FROM meetings`)')).toThrow("nullable");
  expect(()=>check(valid+'db.exec("BEGIN; UPDATE missing SET x=1; COMMIT")')).toThrow("control");
  expect(()=>check(valid+'const update="UPDATE missing SET x=1"; db.exec(`BEGIN; ${update}; COMMIT`)')).toThrow("control");
  expect(()=>check(valid+'db.exec("PRAGMA foreign_keys=ON; DELETE FROM missing")')).toThrow("control");
});

test("ordinary storage queries cannot use backup or temporary chat tables",()=>{
  for (const table of ["meeting_projects","snapshot.meetings","chat_pending"]) {
    expect(()=>check(`db.query<{"1":number}, []>("SELECT 1 FROM ${table}")`)).toThrow("no such table");
  }
});

test("SQL variants cannot trade binding counts between branches",()=>{
  const setup=`type Params=[string]|[string,string];
    const sql=filter ? "SELECT id FROM meetings WHERE id=?" : "SELECT id FROM meetings WHERE id=? AND workspace=?";`;
  for (const method of ["query","prepare"]) {
    expect(()=>check(setup+`
      const statement=db.${method}<{id:string},Params>(sql);
      if (filter) statement.get("a","b"); else statement.get("a");
    `)).toThrow("fixed");
  }
  expect(()=>check(setup+'db.run<Params>(sql,filter ? ["a","b"] : ["a"])')).toThrow("fixed");
  expect(check(`
    if (filter) db.query<{id:string},[string]>("SELECT id FROM meetings WHERE id=?").get("a");
    else db.query<{id:string},[string,string]>("SELECT id FROM meetings WHERE id=? AND workspace=?").get("a","b");
  `)).toEqual({calls:2,variants:2});
});
